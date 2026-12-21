import SwiftUI
import QuartzCore
import UIKit
import Observation

/// Orbit colours for the five energies. Index order matches `Element.allCases`.
enum OrbPalette {
    static var rgb: [SIMD3<Float>] { Element.allCases.map { SIMD3(Float($0.rgb.x), Float($0.rgb.y), Float($0.rgb.z)) } }
    static var flat: [Float] { rgb.flatMap { [$0.x, $0.y, $0.z] } }
    /// Before you have colour: greys and beiges, one per energy.
    static let greys: [SIMD3<Double>] = [[0.66, 0.63, 0.59], [0.55, 0.55, 0.56], [0.74, 0.70, 0.64], [0.82, 0.80, 0.74], [0.60, 0.59, 0.62]]
    /// The palette mixed from grey (0) to full colour (1).
    static func mixed(_ k: Double) -> [Float] {
        Element.allCases.enumerated().flatMap { i, e -> [Float] in
            let g = greys[i], c = g + (e.rgb - g) * k
            return [Float(c.x), Float(c.y), Float(c.z)]
        }
    }
    static let ground = Color(red: 0.843, green: 0.843, blue: 0.835)
    static let ink = Color(red: 0.039, green: 0.039, blue: 0.047)
    static let ink2 = Color(red: 0.11, green: 0.11, blue: 0.12)
    static let paper = Color(red: 0.96, green: 0.96, blue: 0.953)
    static let muted = Color(red: 0.43, green: 0.43, blue: 0.45)
    static let hair = Color.black.opacity(0.09)
}

extension Element {
    var index: Int { Element.allCases.firstIndex(of: self) ?? 0 }
}

enum OrbitTab: Int, CaseIterable, Identifiable {
    case friends, home, inbox, profile
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .friends: return "Friends"
        case .home: return "Home"
        case .inbox: return "Inbox"
        case .profile: return "Profile"
        }
    }
    var symbol: String {
        switch self {
        case .friends: return "person.2"
        case .home: return "house"
        case .inbox: return "bubble.left"
        case .profile: return "person.crop.circle"
        }
    }
}

struct OrbMessage: Identifiable, Hashable {
    var id = UUID()
    /// nil = you
    var from: UUID?
    var text: String
}

struct OrbThread: Identifiable, Hashable {
    var id = UUID()
    var title: String
    var members: [UUID]
    var time: String
    var unread: Bool
    var msgs: [OrbMessage]
    /// Everyone else has read your last message (read receipts).
    var seen = false
}

enum OrbitSheet: Equatable { case person(UUID), read }

/// Drives the frame clock (CADisplayLink) for the field.
final class FrameTicker: NSObject {
    private var link: CADisplayLink?
    var onFrame: ((CFTimeInterval) -> Void)?
    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }
    func stop() { link?.invalidate(); link = nil }
    @objc private func tick(_ l: CADisplayLink) { onFrame?(l.targetTimestamp) }
}

/// Everything Orbit needs: one persistent field, the tab state, the inbox.
/// Tabs never navigate; they only move orbs and swap the thin layer of UI on top.
@Observable
final class Orbit {
    // MARK: UI state (observed)
    var tab: OrbitTab = UserDefaults.standard.string(forKey: "orbitTab").flatMap(Int.init).flatMap(OrbitTab.init(rawValue:)) ?? .home // launch arg `-orbitTab 0..3`
    var sheet: OrbitSheet?
    var threadID: UUID?
    var threads: [OrbThread] = []
    /// Notes to yourself: always the first row of the Inbox, your own orb as its avatar.
    var notes = OrbThread(title: "You", members: [], time: "", unread: false, msgs: [OrbMessage(from: nil, text: "Pick up film from the lab")])
    var homeField: [UUID] = []
    var homeQueue: [UUID] = []
    var toast: String?
    var frame = 0
    /// Keyboard height in points, so the composer can ride above it.
    var keyboard: CGFloat = 0
    /// Profile: the details sheet (photo, age, location...).
    var showDetails = false
    /// Add friends sheet, opened from the + on any tab.
    var addingFriends = false
    /// Open the details sheet straight into the photo picker (tapping your orb on Profile).
    @ObservationIgnored var pickPhoto = false
    @ObservationIgnored var profileScroll: CGFloat = 0
    @ObservationIgnored private var profilePin = 0.0
    /// Profile, once your orb has landed: the page draws it inside the scroll view (a real page),
    /// and the field stops drawing it. The field orb waits underneath, invisible, to fly out from there.
    @ObservationIgnored private(set) var profileSolo = false
    /// Onboarding: your orb is made in the field, before any tab exists.
    var attuning = false
    /// The onboarding story while it runs.
    @ObservationIgnored var story: Story?
    /// 0 = greys, 1 = full colour (onboarding withholds colour until you've said who you are).
    @ObservationIgnored var colMix = 1.0
    /// Fixed stacking of the colour layers while drawing by hand.
    @ObservationIgnored var layerOverride: [Int]?
    /// Friends: which ring each friend sits on (true = close circle).
    @ObservationIgnored var closeCircle: Set<UUID> = []

    // MARK: Field (not observed; `frame` ticks instead)
    @ObservationIgnored let engine: OrbEngine
    @ObservationIgnored private(set) var me: Soul
    /// Everyone you can see: friends, requests, people near you and the people in your conversations.
    var others: [Soul] { Session.shared.offline ? store.others : Social.shared.all.map(\.asSoul) }
    var online: Bool { !Session.shared.offline }
    /// After the story, if you have no @username yet.
    var needsUsername = false
    @ObservationIgnored private var passed: Set<UUID> = []
    @ObservationIgnored let store: Store
    @ObservationIgnored var size: CGSize = .zero
    @ObservationIgnored var insets = EdgeInsets()
    @ObservationIgnored var displayScale: CGFloat = 3
    @ObservationIgnored var reduceMotion = false
    @ObservationIgnored var U: Double = 390
    @ObservationIgnored var zoom = 1.0
    @ObservationIgnored var targetZoom = 1.0
    @ObservationIgnored var camX = 0.0
    @ObservationIgnored var camY = 0.0
    @ObservationIgnored var targetCamX = 0.0
    @ObservationIgnored var targetCamY = 0.0
    @ObservationIgnored var time = 0.0
    @ObservationIgnored var avatarFrames: [String: CGRect] = [:]
    @ObservationIgnored var cardHeight: CGFloat = 0
    @ObservationIgnored private let ticker = FrameTicker()
    @ObservationIgnored private var last: CFTimeInterval?
    @ObservationIgnored private var resCache: [String: Resonance] = [:]
    @ObservationIgnored private var likeFn: OrbEngine.Likeness = { _, _ in (0, [0, 0, 0, 0, 0]) }

    // MARK: Tab orb (bar-local points)
    @ObservationIgnored var barWidth: CGFloat = 0
    @ObservationIgnored var tabX: Double = 0
    @ObservationIgnored var tabV: Double = 0
    @ObservationIgnored var tabMorph: Double = 1
    @ObservationIgnored var tabTrail: Double = 0
    @ObservationIgnored private var tabPlaced = false

    static let maxHome = 4
    static let maxOrbs = 16
    /// How many orbs one frame of the field can draw (the age ring and ball pit need many).
    static let capacity = 110
    static let rings = [0.5, 0.84]

    init(store: Store) {
        self.store = store
        self.me = store.me ?? Soul(name: "You")
        var cache: [String: Resonance] = [:]
        let like: OrbEngine.Likeness = { a, b in
            let key = a.id.uuidString < b.id.uuidString ? a.id.uuidString + b.id.uuidString : b.id.uuidString + a.id.uuidString
            let r: Resonance
            let dev = OUILink.shared.devFriend?.id // the test friend can be re-tuned at any time, so never cache them
            if a.id != dev, b.id != dev, let c = cache[key] { r = c } else { r = Resonance.between(a, b); if a.id != dev && b.id != dev { cache[key] = r } }
            let ea = a.elements, eb = b.elements
            let shared = Element.allCases.map { min(ea[$0] ?? 0, eb[$0] ?? 0) }
            return (Orbit.sim(r.score), shared)
        }
        engine = OrbEngine(like: like)
        likeFn = like
        engine.add(me, r: Orbit.radius(of: me, isMe: true), anchor: true)
        if Session.shared.offline {
            homeQueue = nearby.map(\.id)
            homeField = Array(homeQueue.prefix(2))
            homeQueue.removeAll { homeField.contains($0) }
            threads = Orbit.seedThreads(friends: friends)
        } else {
            notes.msgs = []
            if store.attuned && Session.shared.username == nil { needsUsername = true }
            closeCircle = Set((UserDefaults.standard.stringArray(forKey: "closeCircle") ?? []).compactMap(UUID.init))
        }
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let end = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let h = max(0, (self.size.height > 0 ? self.size.height : end.maxY) - end.minY)
            withAnimation(.easeOut(duration: 0.25)) { self.keyboard = h }
        }
        if Session.shared.offline {
            let fr = friends
            closeCircle = Set(fr.enumerated().filter { [1, 4, 7, 10].contains($0.offset) }.map { $0.element.id })
        }
        // real people: the server keeps Social fresh, and the field follows
        Social.shared.onChange = { [weak self] in self?.socialChanged() }
        Toasts.show = { [weak self] m in self?.show(m) }
        Social.shared.start()
        engine.onTouch = { [weak self] p in
            guard let self else { return }
            let other = p.a.anchor ? p.b.soul : p.a.soul
            Resonator.shared.play(.meeting(self.resonance(self.me, other).meeting))
        }
        // your OUI: reconnect quietly if you've paired one, and let it speak up through toasts
        OUILink.shared.onEvent = { [weak self] msg in self?.show(msg) }
        OUILink.shared.onDevSignal = { [weak self] in self?.devSignalChanged() }
        OUILink.shared.onDevEdited = { [weak self] in
            guard let self, let d = self.devSoul else { return }
            if self.engine.get(d.id) != nil { self.engine.replace(d.id, with: d) }
            self.apply()
        }
        OUILink.shared.wake()
    }

    // MARK: People

    /// Your friends from the server (the screenshot demo fills in made-up ones).
    var friends: [Soul] {
        var out: [Soul]
        if Session.shared.offline {
            out = store.bonded.compactMap { store.soul($0.soulID) }
            for s in others where out.count < 12 && !out.contains(where: { $0.id == s.id }) { out.append(s) }
        } else {
            out = Social.shared.friends.map(\.asSoul)
        }
        if let d = devSoul { out.insert(d, at: 0) } // the test friend's OUI (developer setting)
        return Array(out.prefix(Orbit.maxOrbs - 2))
    }
    /// People near you who aren't friends yet.
    var nearby: [Soul] {
        let f = Set(friends.map(\.id))
        if Session.shared.offline { return Array(others.filter { !f.contains($0.id) }.prefix(6)) }
        return Array(Social.shared.nearby.filter { !f.contains($0.id) && !passed.contains($0.id) }.map(\.asSoul).prefix(Orbit.maxHome))
    }
    /// What the server says someone is to you: "friends", "incoming", "outgoing" or nil.
    func relation(_ id: UUID) -> String? { Social.shared.person(id)?.relation }
    /// How near someone is ("right here", "close"...), when they're on Home.
    func nearness(_ id: UUID) -> String? { Social.shared.nearby.first { $0.id == id }?.near }

    /// The server changed something: move the orbs and refresh the inbox.
    private func socialChanged() {
        guard online else { return }
        let mine = Session.shared.userID
        threads = Social.shared.threads.map { t in
            let msgs = (Social.shared.messages[t.id] ?? []).map { OrbMessage(id: $0.id, from: $0.sender == mine ? nil : $0.sender, text: $0.body) }
            let lastMine = Social.shared.messages[t.id]?.last { $0.sender == mine }?.at ?? (t.last?.sender == mine ? t.last?.at : nil)
            let seen = lastMine.map { at in t.members.allSatisfy { m in (t.readBy[m.id.uuidString] ?? nil).map { $0 >= at } ?? false } } ?? false
            let title = t.title ?? t.members.map(\.name).joined(separator: ", ")
            var th = OrbThread(title: title, members: t.members.map(\.id), time: Orbit.ago(t.last?.at ?? t.updatedAt), unread: t.unread && t.id != threadID,
                               msgs: msgs.isEmpty ? (t.last.map { [OrbMessage(from: $0.sender == mine ? nil : $0.sender, text: $0.body)] } ?? []) : msgs)
            th.id = t.id
            th.seen = seen
            return th
        }
        homeField = nearby.map(\.id)
        if let b = Social.shared.bump {
            Social.shared.bump = nil
            show("\(b.name)'s OUI is right beside yours")
            if !attuning && story == nil { select(.home); open(.person(b.id)) }
        }
        if !attuning && story == nil && sheet == nil { apply() }
        openPendingMessage()
    }

    private func openPendingMessage() {
        guard online, size != .zero, !attuning, story == nil,
              let id = Social.shared.pendingThread, threads.contains(where: { $0.id == id }) else { return }
        Social.shared.pendingThread = nil
        select(.inbox)
        openThread(id)
    }
    static func ago(_ d: Date) -> String {
        let s = Date().timeIntervalSince(d)
        if s < 60 { return "now" }
        if s < 3600 { return "\(Int(s / 60))m" }
        if s < 86400 { return "\(Int(s / 3600))h" }
        let f = DateFormatter(); f.dateFormat = s < 6 * 86400 ? "EEE" : "MMM d"
        return f.string(from: d)
    }
    func saveCircles() { UserDefaults.standard.set(closeCircle.map(\.uuidString), forKey: "closeCircle") }
    func soul(_ id: UUID) -> Soul? { id == me.id ? me : id == devSoul?.id ? devSoul : others.first { $0.id == id } }
    /// The test friend from Settings > Developer, if there is one.
    var devSoul: Soul? { OUILink.shared.devFriend?.soul }
    /// Where the test friend sits on Friends: the stronger your OUI hears theirs, the closer they come.
    private func devRing() -> (R: Double, live: Bool) {
        let l = OUILink.shared
        guard let rssi = l.devRSSI, let seen = l.devSeen, Date().timeIntervalSince(seen) < 8 else { return (Orbit.rings[1] * 1.08, false) }
        let k = min(1, max(0, Double(rssi + 92) / 50)) // -92 dBm across the room .. -42 dBm side by side
        return (Orbit.rings[1] * 1.05 - (Orbit.rings[1] * 1.05 - 0.24) * k, true)
    }
    /// Called whenever the test friend's signal changes.
    func devSignalChanged() {
        guard tab == .friends, story == nil, !attuning else { return }
        guard let d = devSoul, let o = engine.get(d.id), var ob = o.orbit else { apply(); return }
        ob.R = devRing().R
        o.orbit = ob
    }
    @ObservationIgnored private var devCheckAt = 0.0

    func isFriend(_ id: UUID) -> Bool { friends.contains { $0.id == id } }

    func resonance(_ a: Soul, _ b: Soul) -> Resonance {
        let key = a.id.uuidString < b.id.uuidString ? a.id.uuidString + b.id.uuidString : b.id.uuidString + a.id.uuidString
        if let r = resCache[key] { return r }
        let r = Resonance.between(a, b); resCache[key] = r; return r
    }
    /// Resonance score mapped onto the 0…1 range the physics was tuned for.
    static func sim(_ score: Double) -> Double { min(1, max(0, (score - 0.2) / 0.45)) }
    static func radius(of s: Soul, isMe: Bool = false) -> Double {
        isMe ? 0.145 : 0.084 + Double(min(s.interests.count, 8)) * 0.004
    }
    func pct(_ s: Soul) -> Int { Int((resonance(me, s).score * 100).rounded()) }
    func distance(_ s: Soul) -> String { online ? (nearness(s.id) ?? "nearby") : "\(40 + Int(hashSeed(s.name)) % 280) m" }
    func dominant(_ s: Soul) -> Element { s.aura.first?.0 ?? .tide }

    // MARK: Lifecycle

    func start() {
        ticker.onFrame = { [weak self] ts in self?.tick(ts) }
        ticker.start()
    }
    func stop() { ticker.stop() }

    func setScreen(size: CGSize, insets: EdgeInsets, scale: CGFloat) {
        let changed = size != self.size
        self.size = size; self.insets = insets; displayScale = scale
        U = Double(min(size.width, size.height * 0.7))
        if changed { apply(); openPendingMessage() }
        if changed && !screenshotHooksRan { screenshotHooksRan = true; runScreenshotHooks() }
    }
    @ObservationIgnored private var screenshotHooksRan = false
    /// CI screenshots: `-openCard 1` opens a friend's card, `-openSettings 1` opens Settings, `-openThread 1` opens a conversation.
    private func runScreenshotHooks() {
        let d = UserDefaults.standard
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self else { return }
            if d.string(forKey: "openCard") == "1", let f = self.friends.dropFirst().first { self.open(.person(f.id)) }
            if d.string(forKey: "openSettings") == "1" { self.pickPhoto = false; self.showDetails = true }
            if d.string(forKey: "openThread") == "1", let t = self.threads.first(where: { $0.members.count > 1 }) ?? self.threads.first { self.openThread(t.id) }
        }
    }

    /// Your soul changed (Essence editor): swap it under the orb without a jump.
    func refreshMe() {
        guard let m = store.me else { return }
        me = m
        resCache = [:]
        engine.replace(m.id, with: m)
        apply()
    }

    private func tick(_ ts: CFTimeInterval) {
        let dt = min(0.05, ts - (last ?? ts - 1.0 / 60))
        last = ts
        time += reduceMotion ? dt * 0.3 : dt
        let kz = 1 - exp(-dt * (story != nil ? 1.6 : 3.2))
        zoom += (targetZoom - zoom) * kz
        camX += (targetCamX - camX) * kz; camY += (targetCamY - camY) * kz
        engine.wander = reduceMotion ? 0.003 : 0.012
        story?.tick(dt)
        engine.step(dt)
        updateProfileSolo()
        // the test friend drifts back out when its signal goes quiet
        if devSoul != nil, tab == .friends, engine.t - devCheckAt > 1 { devCheckAt = engine.t; devSignalChanged() }
        stepTabOrb(dt)
        stepCompass()
        frame &+= 1
    }

    // MARK: Camera

    func toScreen(_ x: Double, _ y: Double) -> CGPoint {
        let w = Double(size.width), h = Double(size.height)
        return CGPoint(x: w / 2 + (x - camX) * U * zoom, y: h / 2 + (y - camY) * U * zoom)
    }
    func toWorld(_ p: CGPoint, zoom z: Double? = nil) -> SIMD2<Double> {
        let z = z ?? zoom
        let px = Double(p.x) - Double(size.width) / 2, py = Double(p.y) - Double(size.height) / 2
        return SIMD2<Double>(px / (U * z) + camX, py / (U * z) + camY)
    }
    var barTop: CGFloat { size.height - insets.bottom - 10 - 62 }
    var headerBottom: CGFloat {
        switch tab {
        case .home: return insets.top + 12
        case .friends: return insets.top + 76
        default: return insets.top + 76
        }
    }

    private func setFieldRegion(_ z: Double) {
        let top = headerBottom + 30, bottom = barTop - 40
        let tl = toWorld(CGPoint(x: 0, y: top), zoom: z), br = toWorld(CGPoint(x: size.width, y: bottom), zoom: z)
        engine.rect = (l: tl.x + 0.02 / z, t: tl.y, r: br.x - 0.02 / z, b: br.y)
        var cyPx = (top + bottom) / 2
        if sheet != nil, cardHeight > 0 {
            let sheetTop = barTop - 10 - cardHeight
            cyPx = (top + min(bottom, sheetTop - 20)) / 2
        }
        engine.cx = 0
        engine.cy = toWorld(CGPoint(x: 0, y: cyPx), zoom: z).y
    }

    // MARK: Scenes

    // MARK: Compass (Home)

    @ObservationIgnored private(set) var compassIDs: [UUID] = []
    /// Friends with a location, nearest first (at most 10).
    private func compass() -> [(Soul, Social.Whereabouts)] {
        guard online else { return [] }
        return friends.compactMap { f in Social.shared.whereabouts[f.id].map { (f, $0) } }.sorted { $0.1.m < $1.1.m }.prefix(10).map { $0 }
    }
    /// Up the screen is the way you're facing.
    private func compassAngle(_ w: Social.Whereabouts) -> Double {
        (w.bearing - (Social.shared.heading ?? 0)) * .pi / 180 - .pi / 2
    }
    /// 10 m sits just outside your orb, 5 km near the edge of the screen (an oval, since the phone is tall). The label carries the real number.
    private func compassSpot(_ w: Social.Whereabouts, angle: Double? = nil) -> SIMD2<Double> {
        let t = max(0, min(1, log10(max(10, Double(w.m)) / 10) / log10(500)))
        let a = angle ?? compassAngle(w)
        return SIMD2(engine.cx + cos(a) * (0.24 + 0.1 * t), engine.cy + sin(a) * (0.3 + 0.22 * t))
    }
    @ObservationIgnored private var compassA: [UUID: Double] = [:]
    func compassLabel(_ id: UUID) -> String? {
        guard tab == .home, compassIDs.contains(id), let w = Social.shared.whereabouts[id] else { return nil }
        return w.m < 1000 ? "\(w.m) m" : String(format: "%.1f km", Double(w.m) / 1000)
    }
    /// Every frame on Home: swing each friend round as the phone turns.
    private func stepCompass() {
        guard tab == .home, !attuning, story == nil, !compassIDs.isEmpty else { return }
        for id in compassIDs {
            guard let o = engine.get(id), let w = Social.shared.whereabouts[id] else { continue }
            let want = compassAngle(w)
            var a = compassA[id] ?? want, d = want - a
            d = atan2(sin(d), cos(d)); a += d * 0.12
            compassA[id] = a
            let p = compassSpot(w, angle: a)
            o.home = (p.x, p.y, 9)
        }
    }

    private struct Target { let soul: Soul; let r: Double; var pin: SIMD2<Double>? = nil; var at: SIMD2<Double>? = nil; var orbit: (a: Double, R: Double, dir: Double)? = nil }

    private func scene(_ targets: [Target]) {
        let want = Set(targets.map(\.soul.id))
        for o in engine.orbs where !o.anchor && !want.contains(o.id) { engine.remove(o.id) }
        for t in targets {
            let o = engine.add(t.soul, r: t.r, at: t.at)
            o.tr = t.r; o.pin = t.pin; o.orbit = t.orbit; o.toward = nil; o.home = nil
        }
    }

    func select(_ t: OrbitTab) {
        guard size != .zero else { tab = t; return }
        if t == tab && t == .inbox && threadID != nil { threadID = nil }
        if t != tab { Resonator.shared.play(.snap) }
        if t != .profile { profileSolo = false }
        sheet = nil
        if t != .inbox { threadID = nil; Social.shared.opened(nil) }
        tab = t
        Social.shared.setHomeOpen(t == .home && online)
        apply()
    }

    /// Put the field into the arrangement for the current tab.
    func apply() {
        guard size != .zero, let you = engine.get(me.id) else { return }
        if attuning || story != nil { return }
        you.forceBand = nil; you.pin = nil; you.manual = nil; you.grab = nil; you.grabK = 16; you.tr = Orbit.radius(of: me, isMe: true)
        engine.gather = 0.05; targetCamX = 0; targetCamY = 0
        switch tab {
        case .home:
            targetZoom = 1; setFieldRegion(1)
            // friends sit around you in the real direction they are, turning as you turn; strangers drift in the middle
            let near = compass()
            compassIDs = near.map(\.0.id)
            var ts = near.map { f, w in Target(soul: f, r: Orbit.radius(of: f) * 0.6, at: compassSpot(w)) }
            ts += homeField.filter { !compassIDs.contains($0) }.compactMap { soul($0) }.map { Target(soul: $0, r: Orbit.radius(of: $0)) }
            scene(ts)
        case .friends:
            let z = min(0.56, Double(size.width) / U * 0.5)
            targetZoom = z; setFieldRegion(z)
            // two circles you choose: close (2 to 6) inside, everyone else outside. Neighbours on a ring click most.
            let devID = devSoul?.id
            let all = friends.filter { $0.id != devID }
            let inner = ringOrder(all.filter { closeCircle.contains($0.id) }), outer = ringOrder(all.filter { !closeCircle.contains($0.id) })
            var ts: [Target] = []
            // the test friend's OUI: on its own path, drawn in as the two boards come together
            if let d = devSoul { ts.append(Target(soul: d, r: Orbit.radius(of: d), orbit: (a: Double.pi * 0.25, R: devRing().R, dir: 0.6))) }
            for (f, a, R) in organicRing(inner, R: Orbit.rings[0], start: -Double.pi / 2) { ts.append(Target(soul: f, r: Orbit.radius(of: f), orbit: (a: a, R: R, dir: 1.0))) }
            for (f, a, R) in organicRing(outer, R: Orbit.rings[1], start: -Double.pi / 2 + Double.pi / Double(max(1, outer.count))) { ts.append(Target(soul: f, r: Orbit.radius(of: f), orbit: (a: a, R: R, dir: -1.0))) }
            scene(ts)
            // what you share leans toward you
            for o in engine.orbs where !o.anchor && o.alive {
                let shared = resonanceShared(o.soul)
                let mx = shared.max() ?? 0
                var tw = [Double](repeating: 0, count: 5)
                for (v, k) in shared.enumerated().map({ ($1, $0) }).sorted(by: { $0.0 > $1.0 }).prefix(2) where v > 0.05 {
                    tw[k] = min(1, 0.45 + 0.5 * v / max(mx, 1e-6))
                }
                o.toward = tw
            }
        case .inbox:
            targetZoom = 1
            pinInbox()
        case .profile:
            pinProfile(you)
        }
    }
    /// A ring that feels grown, not drawn: friends who click sit closer together along it, so loose little
    /// groups form with wider gaps between them, and each sits a touch nearer or further depending on how
    /// much they share with you (plus a small fixed wobble of their own).
    private func organicRing(_ list: [Soul], R: Double, start: Double) -> [(Soul, Double, Double)] {
        let n = list.count
        guard n > 1 else { return list.map { ($0, start, R) } }
        var gaps: [Double] = []
        for i in 0..<n {
            let s = likeFn(list[i], list[(i + 1) % n]).0 // 0 = nothing in common, 1 = alike
            gaps.append(0.55 + 0.9 * (1 - s))
        }
        let total = gaps.reduce(0, +)
        var out: [(Soul, Double, Double)] = [], a = start
        for (i, f) in list.enumerated() {
            let withYou = likeFn(me, f).0
            let wobble = sin(Double(f.id.uuid.0) * 0.61 + Double(f.id.uuid.1)) * 0.025
            out.append((f, a, R * (1 + 0.06 * (0.5 - withYou) + wobble)))
            a += gaps[i] / total * 2 * .pi
        }
        return out
    }

    /// Your orb alone, enlarged at the top with every band fanned upward.
    private func pinProfile(_ you: Orb) {
        targetZoom = 1
        scene([])
        let rPx = Double(profileOrbRadius)
        let cyPx = orbTop + rPx
        you.tr = rPx / U
        profilePin = toWorld(CGPoint(x: 0, y: cyPx), zoom: 1).y
        you.pin = SIMD2(0, profilePin - Double(profileScroll) / U)
        you.forceBand = SIMD2(0, -1)
    }
    /// Profile scrolled: the page carries the orb; the hidden field orb follows exactly, so leaving Profile flies from where you see it.
    func setProfileScroll(_ y: CGFloat) {
        profileScroll = max(0, y)
        guard tab == .profile, story == nil, let you = engine.get(me.id), you.pin != nil else { return }
        you.pin = SIMD2(0, profilePin - Double(profileScroll) / U)
        if profileSolo, let p = you.pin { you.x = p.x; you.y = p.y; you.vx = 0; you.vy = 0 }
    }
    /// Hand your orb from the field to the page once it has settled on Profile.
    private func updateProfileSolo() {
        guard tab == .profile, story == nil, !attuning, size != .zero, let you = engine.get(me.id), let p = you.pin else {
            profileSolo = false; return
        }
        if !profileSolo, hypot(you.x - p.x, you.y - p.y) * U < 0.8, abs(you.r - you.tr) * U < 0.8, hypot(you.vx, you.vy) * U < 4 {
            profileSolo = true
        }
        if profileSolo { you.x = p.x; you.y = p.y; you.vx = 0; you.vy = 0 }
    }
    /// Your orb as the field would draw it, centred at `c` in a view's own points (Profile page, your card).
    func youSnap(center c: CGPoint) -> (orbs: [Float], offs: [Float], depth: [Float]) {
        let order = engine.layerOrder()
        var depth = [Float](repeating: 0, count: 5)
        for (rank, k) in order.enumerated() { depth[k] = Float(rank) }
        guard let o = engine.get(me.id) else { return ([Float(c.x), Float(c.y), 0, 0], [Float](repeating: 0, count: 15), depth) }
        let s = U
        var offs = [Float](repeating: 0, count: 15)
        var cum = 0.0
        for k in order where o.has(k) {
            cum += o.rev[k] * o.amount(k) * 0.12 * o.r
            offs[k * 3] = Float(o.bd[k].x * cum * s); offs[k * 3 + 1] = Float(o.bd[k].y * cum * s); offs[k * 3 + 2] = 1
        }
        return ([Float(c.x), Float(c.y), Float(o.r * s), 0], offs, depth)
    }
    /// Onboarding finished: your orb shrinks down into the middle of Friends.
    func finishAttune() {
        story = nil
        if online && Session.shared.username == nil { needsUsername = true }
        Social.shared.setHomeOpen(false)
        colMix = 1; layerOverride = nil
        if let you = engine.get(me.id) { you.manual = nil; you.grab = nil; you.grabK = 16 }
        engine.like = likeFn
        store.attuned = true
        attuning = false
        tab = .friends
        defer { openPendingMessage() }
        Resonator.shared.play(.mend)
        refreshMe()
        apply()
    }
    /// Start the onboarding story from the beginning (first launch, or Start over).
    func startStory() {
        attuning = true
        sheet = nil; threadID = nil
        let st = Story(orbit: self)
        story = st
        st.start()
    }
    /// For the story: replace your soul and keep the orb where it is.
    func setMe(_ s: Soul) {
        store.me = s
        me = s
        resCache = [:]
        engine.replace(s.id, with: s)
    }
    var you: Orb? { engine.get(me.id) }
    private func ringOrder(_ group: [Soul]) -> [Soul] {
        guard !group.isEmpty else { return [] }
        var left = group.sorted { resonance(me, $0).score > resonance(me, $1).score }
        var out = [left.removeFirst()]
        while !left.isEmpty {
            let last = out[out.count - 1]
            left.sort { resonance(last, $0).score > resonance(last, $1).score }
            out.append(left.removeFirst())
        }
        return out
    }
    private func resonanceShared(_ s: Soul) -> [Double] {
        let ea = me.elements, eb = s.elements
        return Element.allCases.map { min(ea[$0] ?? 0, eb[$0] ?? 0) }
    }
    /// Top of your enlarged orb on Profile and during onboarding: clear of the header's title and subtitle,
    /// leaving room for the bands that fan out above it.
    var orbTop: CGFloat { insets.top + 110 }
    /// Radius of your enlarged orb on Profile, in points.
    var profileOrbRadius: CGFloat { CGFloat(min(86, Orbit.radius(of: me, isMe: true) * 1.35 * U)) }
    var profilePanelTop: CGFloat {
        let rPx = min(86, Orbit.radius(of: me, isMe: true) * 1.35 * U)
        return orbTop + rPx * 2 + 26
    }

    /// Inbox: each thread's people sit as an overlapping cluster in the row's avatar slot.
    func pinInbox() {
        guard tab == .inbox, let you = engine.get(me.id) else { return }
        var targets: [Target] = []
        func place(_ p: CGPoint, _ r: Double) { you.tr = r / U; you.pin = toWorld(p, zoom: 1) }
        if let id = threadID, let t = thread(id) {
            // in a conversation you sit in the cluster with everyone in it
            if let f = avatarFrames["header"] {
                let L = Orbit.cluster(min(4, t.members.count + 1))
                place(CGPoint(x: f.midX + L.pts[0].x, y: f.midY + L.pts[0].y), L.r)
                for (i, id) in t.members.prefix(3).enumerated() {
                    guard let s = soul(id) else { continue }
                    let o = L.pts[i + 1]
                    targets.append(Target(soul: s, r: L.r / U, pin: toWorld(CGPoint(x: f.midX + o.x, y: f.midY + o.y), zoom: 1)))
                }
            }
        } else {
            if let f = avatarFrames[notes.id.uuidString] { place(CGPoint(x: f.midX, y: f.midY), 26) }
            for t in threads.prefix(5) {
                guard let f = avatarFrames[t.id.uuidString] else { continue }
                let L = Orbit.cluster(t.members.count)
                for (i, id) in t.members.prefix(4).enumerated() {
                    guard !targets.contains(where: { $0.soul.id == id }), let s = soul(id) else { continue }
                    let o = L.pts[i]
                    targets.append(Target(soul: s, r: L.r / U, pin: toWorld(CGPoint(x: f.midX + o.x, y: f.midY + o.y), zoom: 1)))
                }
            }
        }
        scene(targets)
    }
    func thread(_ id: UUID) -> OrbThread? { id == notes.id ? notes : threads.first { $0.id == id } }
    /// Hold two orbs on a card: a group thread with both of them, and a warm opener.
    func introduce(_ a: UUID, _ b: UUID) {
        guard let sa = soul(a), let sb = soul(b) else { return }
        if online {
            let common = resonance(sa, sb).sharedInterests.compactMap { Catalog.facet($0)?.name.lowercased() }.first
            let hello = "\(sa.name), meet \(sb.name). \(sb.name), meet \(sa.name)." + (common.map { " You both love \($0)." } ?? "")
            sheet = nil
            Task { @MainActor in
                guard let t = await Social.shared.startThread(with: [a, b], title: "\(sa.name) + \(sb.name)") else { return }
                await Social.shared.send(hello, to: t)
                self.show("Introduced \(sa.name) and \(sb.name)")
                self.select(.inbox)
                self.openThread(t)
            }
            return
        }
        let t: OrbThread
        if let i = threads.firstIndex(where: { Set($0.members) == Set([a, b]) }) {
            t = threads.remove(at: i)
        } else {
            let common = resonance(sa, sb).sharedInterests.compactMap { Catalog.facet($0)?.name.lowercased() }.first
            let hello = "\(sa.name), meet \(sb.name). \(sb.name), meet \(sa.name)." + (common.map { " You both love \($0)." } ?? "")
            t = OrbThread(title: "\(sa.name) + \(sb.name)", members: [a, b], time: "now", unread: false, msgs: [OrbMessage(from: nil, text: hello)])
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
                guard let self, let i = self.threads.firstIndex(where: { $0.id == t.id }) else { return }
                self.threads[i].msgs.append(OrbMessage(from: b, text: "Hey \(sa.name), nice to meet you"))
                self.threads[i].unread = self.threadID != t.id
            }
        }
        threads.insert(t, at: 0)
        threads = Array(threads.prefix(5))
        sheet = nil
        show("Introduced \(sa.name) and \(sb.name)")
        select(.inbox)
        openThread(t.id)
    }
    static func cluster(_ n: Int) -> (r: Double, pts: [CGPoint]) {
        switch n {
        case 1: return (26, [.zero])
        case 2: return (19, [CGPoint(x: -10, y: -6), CGPoint(x: 10, y: 6)])
        case 3: return (16, [CGPoint(x: -11, y: 7), CGPoint(x: 11, y: 7), CGPoint(x: 0, y: -11)])
        default: return (14, [CGPoint(x: -11, y: -10), CGPoint(x: 11, y: -10), CGPoint(x: -11, y: 10), CGPoint(x: 11, y: 10)])
        }
    }

    // MARK: Interactions

    func tapOrb(_ o: Orb) {
        if attuning || story != nil { return }
        if o.anchor {
            switch tab {
            case .home, .friends: if sheet == .person(o.id) { closeSheet() } else { open(.person(o.id)) }
            case .inbox: select(.profile)
            case .profile: pickPhoto = true; showDetails = true
            }
            return
        }
        switch tab {
        case .home, .friends:
            if sheet == .person(o.id) { closeSheet() } else { open(.person(o.id)) }
        case .inbox:
            if let t = threads.first(where: { $0.members.contains(o.id) }) { openThread(t.id) }
        case .profile: pickPhoto = true; showDetails = true
        }
    }
    func open(_ s: OrbitSheet) { sheet = s; Resonator.shared.play(.tick) }
    func closeSheet() { sheet = nil; cardHeight = 0; refreshRegion() }
    func refreshRegion() { if tab == .home || tab == .friends { setFieldRegion(targetZoom) } }

    /// Home: pull a nearby soul in from its corner glow.
    func pullIn(_ id: UUID, from point: CGPoint) {
        guard homeField.count < Orbit.maxHome else { show("Pass on someone first to make room"); return }
        guard let s = soul(id) else { return }
        homeQueue.removeAll { $0 == id }
        homeField.append(id)
        let o = engine.add(s, r: Orbit.radius(of: s), at: toWorld(point))
        o.pin = nil
        open(.person(id))
    }
    func pass(_ id: UUID) {
        if online { passed.insert(id); homeField.removeAll { $0 == id }; engine.remove(id); closeSheet(); return }
        homeField.removeAll { $0 == id }
        homeQueue.append(id)
        engine.remove(id)
        if let s = soul(id) { store.record(s, choice: .released, resonance: resonance(me, s)) }
        closeSheet()
    }
    func sayHi(_ id: UUID) {
        guard let s = soul(id) else { return }
        if online {
            // a stranger becomes a friend request (or a friendship, if they already asked you)
            let r = resonance(me, s)
            Resonator.shared.play(.meeting(r.meeting))
            closeSheet()
            let incoming = relation(id) == "incoming"
            Task { @MainActor in
                if incoming { await Social.shared.accept(id); self.show("You and \(s.name) are friends") }
                else if let p = await Social.shared.request(id) { self.show(p.isFriend ? "You and \(s.name) are friends" : "Asked \(s.name) to be friends") }
            }
            return
        }
        let r = resonance(me, s)
        store.record(s, choice: .bonded, resonance: r)
        _ = startThread(with: id)
        Resonator.shared.play(.meeting(r.meeting))
        closeSheet()
        show("Sent to \(s.name). It's in your inbox.")
    }
    func message(_ id: UUID) {
        if online {
            closeSheet()
            Task { @MainActor in
                guard let t = await Social.shared.startThread(with: [id]) else { return }
                self.select(.inbox)
                self.openThread(t)
            }
            return
        }
        let t = startThread(with: id)
        select(.inbox)
        openThread(t.id)
    }
    @discardableResult
    func startThread(with id: UUID) -> OrbThread {
        if let i = threads.firstIndex(where: { $0.members == [id] }) {
            let t = threads.remove(at: i); threads.insert(t, at: 0); return t
        }
        let s = soul(id)
        let shared = s.map { resonance(me, $0).sharedInterests.compactMap { Catalog.facet($0)?.name } } ?? []
        let hello = shared.first.map { "Hey, saw we both love \($0.lowercased())." } ?? "Hey, we just crossed paths."
        let t = OrbThread(title: s?.name ?? "New", members: [id], time: "now", unread: false, msgs: [OrbMessage(from: nil, text: hello)])
        threads.insert(t, at: 0)
        threads = Array(threads.prefix(5))
        return t
    }
    func openThread(_ id: UUID) {
        threadID = id
        if online && id != notes.id { Social.shared.opened(id) }
        if let i = threads.firstIndex(where: { $0.id == id }) { threads[i].unread = false }
        Resonator.shared.play(.tick)
        pinInbox()
    }
    func closeThread() { threadID = nil; Social.shared.opened(nil); pinInbox() }
    func send(_ text: String) {
        let v = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty, let id = threadID else { return }
        if id == notes.id { notes.msgs.append(OrbMessage(from: nil, text: v)); Resonator.shared.play(.tick); return }
        if online { Resonator.shared.play(.tick); Task { @MainActor in await Social.shared.send(v, to: id) }; return }
        guard let i = threads.firstIndex(where: { $0.id == id }) else { return }
        var t = threads.remove(at: i)
        t.msgs.append(OrbMessage(from: nil, text: v)); t.time = "now"
        threads.insert(t, at: 0)
        Resonator.shared.play(.tick)
    }
    func show(_ msg: String) {
        toast = msg
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.toast == msg { self?.toast = nil }
        }
    }
    var hasUnread: Bool { threads.contains { $0.unread } }

    // MARK: Tab orb

    func tabCenter(_ t: OrbitTab) -> Double {
        let inner = Double(barWidth) - 8
        return 4 + inner / 4 * (Double(t.rawValue) + 0.5)
    }
    private func stepTabOrb(_ dt: Double) {
        guard barWidth > 0 else { return }
        let target = tabCenter(tab)
        if !tabPlaced { tabX = target; tabPlaced = true }
        let h = dt / 4
        for _ in 0..<4 {
            tabV += ((target - tabX) * 120 - tabV * 15) * h
            tabX += tabV * h
        }
        let moving = abs(tabV) > 25 || abs(target - tabX) > 2
        tabMorph += ((moving ? 0 : 1) - tabMorph) * (1 - exp(-dt * (moving ? 14 : 7)))
        tabTrail += (orbSmooth(30, 500, abs(tabV)) - tabTrail) * (1 - exp(-dt * (abs(tabV) > 30 ? 10 : 2.5)))
    }

    // MARK: Shader packing

    struct FieldUniforms { var n: Int; var nc: Int; var orbs: [Float]; var offs: [Float]; var depth: [Float]; var nb: Int; var beads: [Float]; var pal: [Float] }

    func fieldUniforms() -> FieldUniforms {
        let order = layerOverride ?? engine.layerOrder()
        var depth = [Float](repeating: 0, count: 5)
        for (rank, c) in order.enumerated() { depth[c] = Float(rank) }
        let s = U * zoom
        func coloured(_ o: Orb) -> Bool { if let m = o.manual { return m.contains { $0.w > 0.01 } }; return o.prof.contains { $0 > 0 } }
        let hidden: UUID? = profileSolo ? me.id : nil
        let live = engine.orbs.filter { $0.id != hidden }
        var list = live.filter(coloured)
        let nc = list.count
        list += live.filter { !coloured($0) }
        // goo: anything moving drags a soft tail of its own black behind it
        var ghosts: [(Double, Double, Double)] = []
        for o in live where o.r > 0.01 {
            let sp = hypot(o.vx, o.vy)
            guard sp > 0.06 else { continue }
            let k = min(0.6, sp * 0.55)
            ghosts.append((o.x - o.vx / sp * o.r * k, o.y - o.vy / sp * o.r * k, o.r * (0.86 - 0.25 * k)))
        }
        let N = min(Orbit.capacity, list.count + ghosts.count)
        var orbs = [Float](repeating: 0, count: max(1, N) * 4)
        var offs = [Float](repeating: 0, count: max(1, N) * 15)
        for (i, o) in list.prefix(N).enumerated() {
            let p = toScreen(o.x, o.y)
            orbs[i * 4] = Float(p.x); orbs[i * 4 + 1] = Float(p.y); orbs[i * 4 + 2] = Float(o.r * s)
            guard i < nc else { continue }
            if let m = o.manual {
                for c in 0..<5 where m[c].w > 0.01 {
                    let k = (i * 5 + c) * 3
                    offs[k] = Float(m[c].x * m[c].w * o.r * s); offs[k + 1] = Float(m[c].y * m[c].w * o.r * s); offs[k + 2] = Float(max(0.6, m[c].z))
                }
                continue
            }
            var cum = 0.0
            for c in order where o.has(c) {
                cum += o.rev[c] * o.amount(c) * 0.12 * o.r
                let k = (i * 5 + c) * 3
                offs[k] = Float(o.bd[c].x * cum * s); offs[k + 1] = Float(o.bd[c].y * cum * s); offs[k + 2] = 1
            }
        }
        var i = min(list.count, N)
        for g in ghosts where i < N {
            let p = toScreen(g.0, g.1)
            orbs[i * 4] = Float(p.x); orbs[i * 4 + 1] = Float(p.y); orbs[i * 4 + 2] = Float(g.2 * s)
            i += 1
        }
        let bs = story != nil ? [] : engine.beads(palette: OrbPalette.rgb)
        var beads = [Float](repeating: 0, count: 8 * 9)
        for (k, b) in bs.enumerated() {
            let p = toScreen(b.x, b.y)
            let v: [Float] = [Float(p.x), Float(p.y), Float(b.intensity), Float(b.seed), Float(b.tx), Float(b.ty), b.color.x, b.color.y, b.color.z]
            for j in 0..<9 { beads[k * 9 + j] = v[j] }
        }
        return FieldUniforms(n: N, nc: min(nc, N), orbs: orbs, offs: offs, depth: depth, nb: bs.count, beads: beads, pal: OrbPalette.mixed(colMix))
    }

    /// Trail offsets for the tab orb: your energies smear out behind it as it slides.
    func tabUniforms() -> (offs: [Float], depth: [Float]) {
        let prof = Element.allCases.map { me.elements[$0] ?? 0 }
        let order = (0..<5).sorted { prof[$0] > prof[$1] }
        var offs = [Float](repeating: 0, count: 10), depth = [Float](repeating: 0, count: 5)
        let dir = tabV >= 0 ? -1.0 : 1.0
        var cum = 0.0
        for (rank, c) in order.enumerated() {
            depth[c] = Float(rank)
            guard prof[c] > 0.04 else { continue }
            cum += tabTrail * min(1, prof[c] * 2.5) * 5
            offs[c * 2] = Float(dir * cum)
        }
        return (offs, depth)
    }
    var tabStretch: Double { 1 + min(0.35, abs(tabV) / 2200) }

    // MARK: Demo inbox

    private static func seedThreads(friends f: [Soul]) -> [OrbThread] {
        guard f.count >= 11 else { return [] }
        func top(_ s: Soul) -> String { (s.activeInterests.max { $0.1 < $1.1 }?.0.name ?? "a walk").lowercased() }
        return [
            OrbThread(title: f[0].name, members: [f[0].id], time: "2m", unread: true, msgs: [
                OrbMessage(from: nil, text: "Are you around this week?"),
                OrbMessage(from: f[0].id, text: "Yes. \(top(f[0]).capitalized) on Thursday?")]),
            OrbThread(title: "Saturday crew", members: [f[1].id, f[2].id, f[3].id, f[4].id], time: "18m", unread: true, msgs: [
                OrbMessage(from: f[1].id, text: "Who is in for Saturday?"),
                OrbMessage(from: nil, text: "Me, if it ends somewhere with coffee"),
                OrbMessage(from: f[3].id, text: "Usual spot, 10am")]),
            OrbThread(title: f[5].name, members: [f[5].id], time: "1h", unread: false, msgs: [
                OrbMessage(from: f[5].id, text: "Found something for your \(top(f[5])) habit, want the link?")]),
            OrbThread(title: "Long dinners", members: [f[6].id, f[7].id], time: "3h", unread: false, msgs: [
                OrbMessage(from: f[6].id, text: "Thursday at mine again?"),
                OrbMessage(from: f[7].id, text: "Bringing dessert this time")]),
            OrbThread(title: "Old friends", members: [f[8].id, f[9].id, f[10].id], time: "Tue", unread: false, msgs: [
                OrbMessage(from: f[8].id, text: "Catching up Sunday?"),
                OrbMessage(from: f[10].id, text: "Sunday works, food after")]),
        ]
    }
}
