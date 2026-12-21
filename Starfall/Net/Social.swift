import Foundation
import Observation
import CoreLocation
import UIKit
import Contacts
import CryptoKit
import UIKit
import UserNotifications

/// Everyone else: friends and requests, who's near, and your conversations. Kept fresh from the server.
@Observable
final class Social: NSObject {
    static let shared = Social()

    /// Kept on the phone too, so friends are there at launch and through a bad connection.
    var friends: [Person] = Social.cachedFriends() { didSet { Social.cache(friends) } }
    private static func cachedFriends() -> [Person] {
        UserDefaults.standard.data(forKey: "friends.cache").flatMap { try? JSONDecoder().decode([Person].self, from: $0) } ?? []
    }
    private static func cache(_ f: [Person]) {
        if let d = try? JSONEncoder().encode(f) { UserDefaults.standard.set(d, forKey: "friends.cache") }
    }
    var incoming: [Person] = []
    var outgoing: [Person] = []
    /// People near you right now: OUIs first, then (if you allow it) the phone's rough location.
    var nearby: [Person] = []
    // Keep a cold-launch tap until the signed-in inbox has loaded.
    var pendingThread: UUID?
    var threads: [ThreadDTO] = []
    var messages: [UUID: [MessageDTO]] = [:]
    /// An invite link opened before you were signed in.
    var pendingInvite: String?
    /// Somebody's OUI is right beside yours and you're not friends yet (Home offers to add them).
    var bump: Person?

    /// Called after anything changes, so the field can move orbs.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var openThread: UUID?
    @ObservationIgnored private var homeOpen = false
    @ObservationIgnored private var bumped: Set<UUID> = []
    @ObservationIgnored private lazy var location: CLLocationManager = {
        let m = CLLocationManager()
        m.delegate = self
        m.desiredAccuracy = kCLLocationAccuracyBest
        m.distanceFilter = 5
        m.headingFilter = 2
        m.pausesLocationUpdatesAutomatically = false
        return m
    }()
    @ObservationIgnored private var lastFix: CLLocation?
    @ObservationIgnored private var lastSent: (at: Date, fix: CLLocation?) = (.distantPast, nil)
    @ObservationIgnored private var foreground = true

    /// Each friend who has shared a location in the last day: how far, and which way (degrees clockwise from north).
    struct Whereabouts: Decodable, Hashable { let id: UUID; var m: Int; var bearing: Double; let ago: Int; var viaOUI: Bool? }
    var whereabouts: [UUID: Whereabouts] = [:]
    /// Where each friend was last placed (worked out from the distance and direction the server sent, and where you were
    /// when it answered), so the compass keeps pointing true while you walk between answers.
    @ObservationIgnored private var spots: [UUID: (spot: CLLocationCoordinate2D, ago: Int)] = [:]
    /// Which way the phone is pointing, degrees clockwise from true north (motion chip + magnetometer, see Compass).
    var heading: Double? { Compass.shared.heading }

    var all: [Person] {
        var seen = Set<UUID>(), out: [Person] = []
        for p in friends + incoming + outgoing + nearby + threads.flatMap(\.members) where !seen.contains(p.id) { seen.insert(p.id); out.append(p) }
        return out
    }
    func person(_ id: UUID) -> Person? { all.first { $0.id == id } }

    // MARK: Running

    func start() {
        guard Session.shared.signedIn, !Session.shared.offline, loop == nil else { return }
        registerPush()
        loop = Task { [weak self] in
            var n = 0
            while !Task.isCancelled {
                guard let self else { return }
                if n % 6 == 0 { await self.refreshFriends() }
                await self.refreshThreads()
                if let t = self.openThread { await self.refreshMessages(t) }
                if self.homeOpen || n % 3 == 0 { await self.refreshNearby() }
                n += 1
                try? await Task.sleep(for: .seconds(self.openThread != nil ? 3 : 5))
            }
        }
        if let code = pendingInvite { pendingInvite = nil; Task { await redeem(code) } }
        foreground = UIApplication.shared.applicationState != .background
        startLocation()
    }
    func stop() {
        loop?.cancel(); loop = nil
        pendingThread = nil; openThread = nil
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        friends = []; incoming = []; outgoing = []; nearby = []; threads = []; messages = [:]
        changed()
    }
    /// Right now, not at the next tick (back in the app, a push arrived).
    func refreshAll() {
        Task { await refreshFriends(); await refreshThreads(); await refreshNearby() }
    }
    private func changed() { DispatchQueue.main.async { self.onChange?() } }

    // MARK: Friends

    private struct FriendsDTO: Decodable { let friends: [Person]; let incoming: [Person]; let outgoing: [Person] }
    @MainActor func refreshFriends() async {
        guard let f = try? await API.call("GET", "friends", as: FriendsDTO.self) else { return }
        let before = Set(friends.map(\.id))
        // a friend whose profile comes back blank (mid-onboarding on their phone, an older build) keeps
        // the last name and colours we saw, instead of turning into a nameless black orb
        let old = Dictionary(friends.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        friends = f.friends.map { p in
            guard let o = old[p.id] else { return p }
            var p = p
            if p.soul == nil || (p.soul?.interests.isEmpty == true && o.soul?.interests.isEmpty == false) { p.soul = o.soul }
            if p.name.trimmingCharacters(in: .whitespaces).isEmpty { p.name = o.name }
            return p
        }
        incoming = f.incoming; outgoing = f.outgoing
        if Set(friends.map(\.id)) != before { changed() }
        sendFriendsToOUI()
    }
    @MainActor @discardableResult
    func request(_ id: UUID) async -> Person? {
        do {
            let p = try await API.call("POST", "friends/\(id)/request", as: Person.self)
            await refreshFriends(); update(p)
            return p
        } catch { Toasts.say(error); return nil }
    }
    @MainActor func accept(_ id: UUID) async {
        do { let p = try await API.call("POST", "friends/\(id)/accept", as: Person.self); await refreshFriends(); update(p) }
        catch { Toasts.say(error) }
    }
    @MainActor func remove(_ id: UUID) async {
        do { try await API.call("DELETE", "friends/\(id)"); await refreshFriends(); changed() }
        catch { Toasts.say(error) }
    }
    private func update(_ p: Person) {
        if let i = nearby.firstIndex(where: { $0.id == p.id }) { nearby[i].relation = p.relation }
        changed()
    }

    // MARK: Finding people

    private struct People: Decodable { let people: [Person] }
    func search(_ q: String) async -> [Person] {
        let enc = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? q
        return (try? await API.call("GET", "users/search?q=\(enc)", as: People.self))?.people ?? []
    }
    /// Contacts who are on Starfall. Only hashes of numbers leave the phone.
    func contactsOnStarfall() async -> [Person]? {
        let store = CNContactStore()
        guard (try? await store.requestAccess(for: .contacts)) == true else { return nil }
        let hashes: [String] = await Task.detached {
            var out = Set<String>()
            let req = CNContactFetchRequest(keysToFetch: [CNContactPhoneNumbersKey as CNKeyDescriptor])
            try? store.enumerateContacts(with: req) { c, _ in
                for n in c.phoneNumbers { if let e = Social.e164(n.value.stringValue) { out.insert(Social.sha(e)) } }
            }
            return Array(out)
        }.value
        guard !hashes.isEmpty else { return [] }
        var found: [Person] = []
        for chunk in stride(from: 0, to: hashes.count, by: 1500) {
            let part = Array(hashes[chunk..<min(hashes.count, chunk + 1500)])
            if let r = try? await API.call("POST", "contacts", ["hashes": part], as: People.self) { found += r.people }
        }
        return found
    }
    static func sha(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined() }
    /// "+1 (416) 555-0100", "416-555-0100" and "14165550100" all become "+14165550100" (North America assumed without a +).
    static func e164(_ raw: String) -> String? {
        let plus = raw.trimmingCharacters(in: .whitespaces).hasPrefix("+")
        let digits = raw.filter(\.isNumber)
        if plus { return digits.count >= 8 ? "+" + digits : nil }
        if digits.count == 10 { return "+1" + digits }
        if digits.count == 11 && digits.hasPrefix("1") { return "+" + digits }
        return nil
    }

    // MARK: Invites

    struct Invite: Decodable { let code: String; let url: URL }
    func invite() async -> Invite? { try? await API.call("POST", "invites", as: Invite.self) }
    @MainActor func redeem(_ code: String) async {
        guard Session.shared.signedIn else { pendingInvite = code; return }
        do {
            let p = try await API.call("POST", "invites/\(code)/redeem", as: Person.self)
            await refreshFriends()
            Toasts.say("You and \(p.name) are friends")
        } catch { Toasts.say(error) }
    }

    // MARK: Nearby

    /// Location is always on for now (friends' compass); Home only changes how often we look around.
    func setHomeOpen(_ open: Bool) {
        homeOpen = open
        // Home open: the most precise fixes the phone can give, so a friend 10 m away sits in the right place
        location.desiredAccuracy = open ? kCLLocationAccuracyBestForNavigation : kCLLocationAccuracyBest
        location.distanceFilter = open ? 1 : 5
        if open { Task { await refreshNearby() } }
    }
    private func startLocation() {
        switch location.authorizationStatus {
        case .notDetermined: location.requestAlwaysAuthorization()
        case .authorizedWhenInUse:
            location.requestAlwaysAuthorization() // iOS asks to upgrade to Always once, later
            follow()
        case .authorizedAlways: follow()
        default: break
        }
    }
    /// Open: precise and live, with the compass. Closed: only big moves (about 500 m), which wake the app to tell friends.
    private func follow() {
        if foreground {
            location.stopMonitoringSignificantLocationChanges()
            location.startUpdatingLocation()
            if CLLocationManager.headingAvailable() { location.startUpdatingHeading() }
            location.headingOrientation = .portrait
            Compass.shared.start()
        } else {
            location.stopUpdatingLocation()
            location.stopUpdatingHeading()
            Compass.shared.stop()
            if location.authorizationStatus == .authorizedAlways { location.startMonitoringSignificantLocationChanges() }
        }
    }
    func setForeground(_ on: Bool) {
        foreground = on
        OUILink.shared.listen(on)
        guard Session.shared.signedIn, !Session.shared.offline else { return }
        if on { registerPush(ask: false) }
        let s = location.authorizationStatus
        if s == .authorizedAlways || s == .authorizedWhenInUse { follow() }
    }
    @MainActor func refreshNearby() async {
        struct Seen: Encodable { let token: String; let rssi: Int }
        struct Up: Encodable { let lat: Double?; let lng: Double?; let fixTime: Double?; let ouis: [Seen] }
        let ouis = OUILink.shared.nearbyNow.map { Seen(token: $0.id, rssi: $0.rssi) }
        let fix = lastFix.flatMap { Date().timeIntervalSince($0.timestamp) < 600 ? $0 : nil }
        struct Presence: Decodable { let people: [Person]; let friends: [Whereabouts]? }
        lastSent = (Date(), fix)
        guard let r = try? await API.call("POST", "presence", Up(lat: fix?.coordinate.latitude, lng: fix?.coordinate.longitude, fixTime: fix?.timestamp.timeIntervalSince1970, ouis: ouis), as: Presence.self) else { return }
        let origin = fix ?? lastFix
        var sp: [UUID: (spot: CLLocationCoordinate2D, ago: Int)] = [:]
        for f in r.friends ?? [] {
            if let o = origin { sp[f.id] = (Social.destination(o.coordinate, bearing: f.bearing, meters: Double(f.m)), f.ago) }
        }
        spots = sp
        let ids = Set(whereabouts.keys)
        if origin != nil { liveWhereabouts() } else { whereabouts = Dictionary((r.friends ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        if Set(whereabouts.keys) != ids { changed() }
        let before = nearby.map(\.id)
        nearby = r.people
        // OUIs side by side: offer to add them, once
        if bump == nil, let p = r.people.first(where: { $0.via == "oui" && $0.near == "right here" && $0.relation == nil && !bumped.contains($0.id) }) {
            bumped.insert(p.id); bump = p
            Resonator.shared.play(.spark)
        }
        if nearby.map(\.id) != before { changed() }
    }

    /// Distance and direction to each friend from where you are right now. Up close, a friend's OUI heard over
    /// Bluetooth gives the distance (it's steadier than GPS inside about 30 m); the direction always comes from the map.
    @MainActor func liveWhereabouts() {
        guard let me = lastFix else { var w: [UUID: Whereabouts] = [:]; liveOUIOnly(&w); if !w.isEmpty || !whereabouts.isEmpty { whereabouts = whereabouts.merging(w) { _, b in b } }; return }
        var w: [UUID: Whereabouts] = [:]
        for (id, s) in spots {
            let there = CLLocation(latitude: s.spot.latitude, longitude: s.spot.longitude)
            var m = Int(me.distance(from: there).rounded())
            var oui = false
            if let tok = friends.first(where: { $0.id == id })?.oui, let r = OUILink.shared.range(tok), r.meters < 30 {
                m = Int(r.meters.rounded()); oui = true
            }
            w[id] = Whereabouts(id: id, m: max(1, m), bearing: Social.bearing(me.coordinate, s.spot), ago: s.ago, viaOUI: oui)
        }
        liveOUIOnly(&w)
        let keysChanged = Set(w.keys) != Set(whereabouts.keys)
        if w != whereabouts { whereabouts = w }
        if keysChanged { changed() }
    }
    /// A board with no phone location behind it (Settings > Developer > Test friend OUI): distance from its signal,
    /// direction from turning on the spot (your body shades the signal, so it's strongest facing them).
    @MainActor private func liveOUIOnly(_ w: inout [UUID: Whereabouts]) {
        let l = OUILink.shared
        guard let f = l.devFriend, let r = l.range(f.tokenHex) else { return }
        let dir = l.bearing(f.tokenHex)?.deg ?? heading ?? 0
        w[f.id] = Whereabouts(id: f.id, m: max(1, Int(r.meters.rounded())), bearing: dir, ago: 0, viaOUI: true)
    }
    static func destination(_ c: CLLocationCoordinate2D, bearing: Double, meters: Double) -> CLLocationCoordinate2D {
        let R = 6_371_000.0, d = meters / R, b = bearing * .pi / 180
        let la1 = c.latitude * .pi / 180, lo1 = c.longitude * .pi / 180
        let la2 = asin(sin(la1) * cos(d) + cos(la1) * sin(d) * cos(b))
        let lo2 = lo1 + atan2(sin(b) * sin(d) * cos(la1), cos(d) - sin(la1) * sin(la2))
        return CLLocationCoordinate2D(latitude: la2 * 180 / .pi, longitude: lo2 * 180 / .pi)
    }
    static func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let t = Double.pi / 180, y = sin((b.longitude - a.longitude) * t) * cos(b.latitude * t)
        let x = cos(a.latitude * t) * sin(b.latitude * t) - sin(a.latitude * t) * cos(b.latitude * t) * cos((b.longitude - a.longitude) * t)
        return (atan2(y, x) / t + 360).truncatingRemainder(dividingBy: 360)
    }
    /// Tell your OUI which nearby boards belong to friends.
    @MainActor func sendFriendsToOUI() {
        OUILink.shared.setFriends(friends.compactMap(\.oui) + [OUILink.shared.devFriend?.tokenHex].compactMap { $0 })
    }

    // MARK: Conversations

    private struct Threads: Decodable { let threads: [ThreadDTO] }
    @MainActor func refreshThreads() async {
        guard let r = try? await API.call("GET", "threads", as: Threads.self) else { return }
        if let id = pendingThread, !r.threads.contains(where: { $0.id == id }) { pendingThread = nil }
        if r.threads != threads || pendingThread != nil { threads = r.threads; changed() }
        UIApplication.shared.applicationIconBadgeNumber = threads.filter(\.unread).count
    }
    private struct Msgs: Decodable { let messages: [MessageDTO] }
    @MainActor func refreshMessages(_ id: UUID) async {
        let after = messages[id]?.last.map { ISO8601DateFormatter().string(from: $0.at.addingTimeInterval(-1)) }
        let path = "threads/\(id)/messages" + (after.map { "?after=\($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")" } ?? "")
        guard let r = try? await API.call("GET", path, as: Msgs.self) else { return }
        var list = messages[id] ?? []
        let have = Set(list.map(\.id))
        let new = r.messages.filter { !have.contains($0.id) }
        guard !new.isEmpty || messages[id] == nil else { return }
        list += new
        messages[id] = list
        if new.contains(where: { $0.sender != Session.shared.userID }) { Resonator.shared.play(.tick) }
        try? await API.call("POST", "threads/\(id)/read")
        changed()
    }
    func opened(_ id: UUID?) {
        openThread = id
        if let id { Task { await refreshMessages(id); await refreshThreads() } }
    }
    private struct Made: Decodable { let id: UUID }
    @MainActor func startThread(with ids: [UUID], title: String? = nil) async -> UUID? {
        struct Up: Encodable { let members: [UUID]; let title: String? }
        do {
            let t = try await API.call("POST", "threads", Up(members: ids, title: title), as: Made.self)
            await refreshThreads()
            return t.id
        } catch { Toasts.say(error); return nil }
    }
    @MainActor func send(_ text: String, to id: UUID) async {
        struct Up: Encodable { let body: String }
        // show it straight away; the server's copy replaces it
        let temp = MessageDTO(id: UUID(), sender: Session.shared.userID ?? UUID(), body: text, at: Date())
        messages[id, default: []].append(temp)
        changed()
        do {
            let m = try await API.call("POST", "threads/\(id)/messages", Up(body: text), as: MessageDTO.self)
            if let i = messages[id]?.firstIndex(where: { $0.id == temp.id }) { messages[id]?[i] = m }
            await refreshThreads()
        } catch {
            messages[id]?.removeAll { $0.id == temp.id }
            changed()
            Toasts.say(error)
        }
    }

    // MARK: OUI and push

    /// Your OUI says who you are with this token; the server lets other OUIs' owners look you up by it.
    func ouiPaired(_ token: Data?) {
        Task { try? await API.call("PUT", "me/oui", ["token": token.map { $0.map { String(format: "%02x", $0) }.joined() }]) }
    }
    static func allowsPush(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
    }

    func registerPush(ask: Bool = true) {
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            var status = await center.notificationSettings().authorizationStatus
            if ask && status == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
                status = await center.notificationSettings().authorizationStatus
            }
            guard Session.shared.signedIn, !Session.shared.offline else { return }
            if Self.allowsPush(status) {
                UIApplication.shared.registerForRemoteNotifications()
            } else if status == .denied {
                UIApplication.shared.unregisterForRemoteNotifications()
            }
        }
    }
    func pushToken(_ data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        Task { try? await API.call("PUT", "me/push", ["token": hex, "env": env]) }
    }
}

extension Social: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways, Session.shared.signedIn { follow() }
    }
    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let l = locs.last, l.horizontalAccuracy >= 0 else { return }
        lastFix = l
        Task { @MainActor in self.liveWhereabouts() }
        // tell the server when you've moved a little (every few seconds at most), or on any background wake
        let since = Date().timeIntervalSince(lastSent.at)
        let moved = lastSent.fix.map { l.distance(from: $0) } ?? .infinity
        if !foreground {
            Task { @MainActor in
                let id = UIApplication.shared.beginBackgroundTask()
                await self.refreshNearby()
                UIApplication.shared.endBackgroundTask(id)
            }
        } else if (moved > 8 && since > 4) || since > 30 {
            Task { await refreshNearby() }
        }
    }
    func locationManager(_ m: CLLocationManager, didUpdateHeading h: CLHeading) {
        Compass.shared.fallback = h
    }
}

/// Toasts from anywhere (network errors, invites) reach the field through here.
enum Toasts {
    static var show: ((String) -> Void)?
    static func say(_ s: String) { DispatchQueue.main.async { show?(s) } }
    static func say(_ e: Error) { say((e as? LocalizedError)?.errorDescription ?? "Couldn't reach Starfall") }
}
