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

    var friends: [Person] = []
    var incoming: [Person] = []
    var outgoing: [Person] = []
    /// People near you right now: OUIs first, then (if you allow it) the phone's rough location.
    var nearby: [Person] = []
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
    struct Whereabouts: Decodable, Hashable { let id: UUID; let m: Int; let bearing: Double; let ago: Int }
    var whereabouts: [UUID: Whereabouts] = [:]
    /// Which way the phone is facing, degrees clockwise from north. Read every frame by Home's compass.
    @ObservationIgnored var heading: Double?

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
                if n % 3 == 0 { await self.refreshNearby() }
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
        friends = f.friends; incoming = f.incoming; outgoing = f.outgoing
        if Set(friends.map(\.id)) != before { changed() }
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
        } else {
            location.stopUpdatingLocation()
            location.stopUpdatingHeading()
            if location.authorizationStatus == .authorizedAlways { location.startMonitoringSignificantLocationChanges() }
        }
    }
    func setForeground(_ on: Bool) {
        foreground = on
        guard Session.shared.signedIn, !Session.shared.offline else { return }
        let s = location.authorizationStatus
        if s == .authorizedAlways || s == .authorizedWhenInUse { follow() }
    }
    @MainActor func refreshNearby() async {
        struct Seen: Encodable { let token: String; let rssi: Int }
        struct Up: Encodable { let lat: Double?; let lng: Double?; let ouis: [Seen] }
        let ouis = OUILink.shared.nearbyNow.map { Seen(token: $0.id, rssi: $0.rssi) }
        let fix = lastFix.flatMap { Date().timeIntervalSince($0.timestamp) < 600 ? $0 : nil }
        struct Presence: Decodable { let people: [Person]; let friends: [Whereabouts]? }
        lastSent = (Date(), fix)
        guard let r = try? await API.call("POST", "presence", Up(lat: fix?.coordinate.latitude, lng: fix?.coordinate.longitude, ouis: ouis), as: Presence.self) else { return }
        let w = Dictionary((r.friends ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if w != whereabouts { whereabouts = w; changed() }
        let before = nearby.map(\.id)
        nearby = r.people
        // OUIs side by side: offer to add them, once
        if bump == nil, let p = r.people.first(where: { $0.via == "oui" && $0.near == "right here" && $0.relation == nil && !bumped.contains($0.id) }) {
            bumped.insert(p.id); bump = p
            Resonator.shared.play(.spark)
        }
        if nearby.map(\.id) != before { changed() }
    }

    // MARK: Conversations

    private struct Threads: Decodable { let threads: [ThreadDTO] }
    @MainActor func refreshThreads() async {
        guard let r = try? await API.call("GET", "threads", as: Threads.self) else { return }
        if r.threads != threads { threads = r.threads; changed() }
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
    func registerPush() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            if ok { DispatchQueue.main.async { UIApplication.shared.registerForRemoteNotifications() } }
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
        guard h.headingAccuracy >= 0 else { return }
        heading = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
    }
}

/// Toasts from anywhere (network errors, invites) reach the field through here.
enum Toasts {
    static var show: ((String) -> Void)?
    static func say(_ s: String) { DispatchQueue.main.async { show?(s) } }
    static func say(_ e: Error) { say((e as? LocalizedError)?.errorDescription ?? "Couldn't reach Starfall") }
}
