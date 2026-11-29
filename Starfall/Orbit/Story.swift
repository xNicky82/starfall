import SwiftUI
import Contacts

/// Onboarding, told as a story inside the field. Ported from the Orbit studio prototype.
/// Your orb → spell your name with letter orbs → throw a year in per orb → sex → what you're up to →
/// colour arrives → one colour explained → the five sides of you → contacts. Then Friends.
final class Story {
    unowned let orbit: Orbit
    private var engine: OrbEngine { orbit.engine }
    private var task: Task<Void, Never>?

    enum Stage { case orb, name, nameOut, age, ageOut, choice, choiceOut, colours, know, knowOut, contacts, done }
    private(set) var stage: Stage = .orb
    private(set) var index = 0

    // MARK: What the layer draws (read every frame)
    private(set) var caption: String?
    private(set) var captionOn = false
    private(set) var captionAbove = false
    private(set) var arrowOn = false
    private(set) var arrowProgress = 0.0
    private(set) var numberOn = false
    private(set) var promptOn = false
    private(set) var choiceViews: [ChoiceView] = []
    private(set) var choicesOn = false
    private(set) var knob: CGPoint?
    private(set) var pills: [Pill] = []
    private(set) var contactsOn = false
    struct ChoiceView: Identifiable { let id: Int; let label: String; let symbol: String?; let sex: String?; var at: CGPoint = .zero; var r: CGFloat = 0 }
    struct Pill: Identifiable { let id: Int; let name: String; let kids: [String]; let child: Bool; let parent: String?; let born: Double; let slot: Int; var at: CGPoint = .zero; var shown: CGPoint?; var fading = false; var gone = false; var goneAt = 0.0 }

    // MARK: Story state
    private var me: Soul
    private var man: [(a: Double, len: Double, z: Double, ta: Double, tlen: Double, tz: Double)] = []
    private var dance: (amp: Double, speed: Double, wob: Double)?
    private var wiggle = 0.0
    private var colTween: (from: Double, to: Double, t0: Double, dur: Double)?
    private var cyF = 0.44
    private var clock = 0.0
    private var lastAct = 0.0

    // name
    private let letters: [Character] = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ ")
    private var ringLetters: [Orb] = []
    private var row: [Orb] = []
    private var lastName = 0.0
    // age
    private var br = 0.05
    private var bank: [Orb] = []
    private var ring: [Orb] = []
    private var lastAdd = 0.0
    private var spawnT = 0.0
    private var drain = false
    private var ageConfirmed = false
    // choices
    private var choiceOrbs: [Orb] = []
    private var picked: String?
    // know
    private var amt = [Double](repeating: 0.5, count: 5)
    private var counts = [Int](repeating: 0, count: 5)
    private var isSet = [Bool](repeating: false, count: 5)
    private var open = 0
    private var active: Int?
    private var told = false
    private var intsAxis: Int?
    private var queue: [(String, [String])] = []
    private var taken = Set<String>()
    private var lastDrill = 0.0
    private var allSet = 0.0
    private var pillSeq = 0
    // contacts
    private var friendsOrbs: [Orb] = []
    private var contact: Bool?
    // gesture
    private struct Grab { var o: Orb?; var start: CGPoint; var moved = false; var off: SIMD2<Double>; var p0: SIMD2<Double>; var arm: Int?; var amt0 = 0.0 }
    private var g: Grab?

    init(orbit: Orbit) {
        self.orbit = orbit
        self.me = orbit.me
        man = (0..<5).map { c in let a = Story.sector(c); return (a: a, len: 0.0, z: 1.0, ta: a, tlen: 0.0, tz: 1.0) }
    }

    // MARK: Geometry helpers
    private var W: Double { Double(orbit.size.width) }
    private var H: Double { Double(orbit.size.height) }
    private var U: Double { orbit.U }
    private var you: Orb? { orbit.you }
    private var center: SIMD2<Double> { SIMD2(engine.cx, engine.cy) }
    private func screen(_ o: Orb) -> CGPoint { orbit.toScreen(o.x, o.y) }
    private func world(_ p: CGPoint) -> SIMD2<Double> { orbit.toWorld(p) }
    private func rpx(_ o: Orb) -> Double { o.r * U * orbit.zoom }
    private var heroR: Double { min(72, Orbit.radius(of: me, isMe: true) * 1.25 * U) / U }
    private static func starAngle(_ j: Int) -> Double { -3 * .pi / 4 + Double(j) * 2 * .pi / 5 }
    private static func sector(_ c: Int) -> Double { starAngle(Catalog.axes.firstIndex { $0.element.index == c } ?? 0) }
    private func armLen(_ v: Double) -> Double { 0.18 + 0.72 * v }
    private func armZ(_ n: Int) -> Double { 1 + 0.06 * Double(min(n, 6)) }

    // MARK: Haptics
    private func thump(_ intensity: Float) {
        Resonator.shared.play(VibrationScore(name: "thump", beats: [Beat(t: 0, intensity: min(1, intensity), sharpness: 0.35)]))
    }
    private func tick() { Resonator.shared.tick() }

    // MARK: Run
    func start() {
        var s = Soul(name: "")
        s.axes = Dictionary(uniqueKeysWithValues: Element.allCases.map { ($0.rawValue, 0.5) })
        if let old = orbit.store.me { s.id = old.id }
        me = s
        orbit.setMe(s)
        orbit.colMix = 0
        orbit.layerOverride = [0, 1, 2, 3, 4]
        orbit.targetZoom = 1; orbit.targetCamX = 0; orbit.targetCamY = 0
        orbit.engine.like = { _, _ in (0.84, [0, 0, 0, 0, 0]) }
        for o in engine.orbs where !o.anchor { engine.remove(o.id) }
        if let y = you { y.pin = nil; y.forceBand = nil; y.grabK = 16; y.tr = 0.12 }
        engine.gather = 0
        task?.cancel()
        task = Task { @MainActor [weak self] in await self?.run() }
    }
    func cancel() { task?.cancel() }

    @MainActor private func run() async {
        // Screenshot hook: `-storyStage N` starts the story at scene N with sensible answers filled in.
        let from = UserDefaults.standard.string(forKey: "storyStage").flatMap(Int.init) ?? 0
        if from > 1 { me.name = "Nick"; me.fullName = "Nick" }
        if from > 2 { var b = me.basics ?? Basics(); b.age = 25; me.basics = b }
        if from > 3 { me.basics?.sex = "Man" }
        if from > 4 { me.basics?.status = .working; you?.tr = heroR }
        if from > 5 { orbit.colMix = 1 }
        if from > 5 { for (j, ax) in Catalog.axes.enumerated() { arm(ax.element.index, Story.starAngle(j), armLen(0.5)) } }
        do {
            if from <= 0 { index = 0; try await sOrb() }
            if from <= 1 { index = 1; try await sName() }
            if from <= 2 { index = 2; try await sAge() }
            if from <= 3 {
            index = 3
            let sexes: [(value: String, label: String, symbol: String?, sex: String?)] = [("Man", "Male", nil, "male"), ("Woman", "Female", nil, "female")]
            let sex = try await choose(sexes, [(-0.19, 0), (0.19, 0)], r: 0.1, caption: nil)
            var b = me.basics ?? Basics(); b.sex = sex; me.basics = b
            }
            if from <= 4 {
            index = 4
            let st = try await choose(Basics.Status.allCases.map { (value: $0.rawValue, label: $0.title, symbol: Optional($0.symbol), sex: String?.none) },
                                      [(-0.16, -0.17), (0.16, -0.17), (-0.16, 0.19), (0.16, 0.19)], r: 0.085, caption: "What are you up to?")
            me.basics?.status = Basics.Status(rawValue: st)
            }
            if from <= 5 { index = 5; try await sColours() }
            if from <= 6 { index = 6; try await sKnow() }
            index = 7; try await sContacts()
            finish()
        } catch {}
    }

    private func sleep(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
    private func until(_ f: () -> Bool) async throws { while !f() { try await Task.sleep(nanoseconds: 16_000_000) } }
    private func cap(_ text: String?, above: Bool = false) async throws {
        if let text, captionOn, caption == text { return }
        if captionOn { captionOn = false; try await sleep(0.38) }
        guard let text else { return }
        caption = text; captionAbove = above; captionOn = true
    }

    private func finish() {
        stage = .done
        clearOrbs()
        var s = me
        s.name = s.name.isEmpty ? "You" : s.name
        orbit.setMe(s)
        orbit.finishAttune()
    }
    private func clearOrbs() {
        for o in engine.orbs where !o.anchor { engine.remove(o.id) }
        ringLetters = []; row = []; bank = []; ring = []; choiceOrbs = []; friendsOrbs = []
    }

    // MARK: Hand-drawn colours
    private func arm(_ c: Int, _ a: Double?, _ len: Double, _ z: Double = 1) {
        if let a { man[c].ta = a }
        man[c].tlen = len; man[c].tz = z
    }
    private func armsOff() { for c in 0..<5 { man[c].tlen = 0; man[c].tz = 1 } }
    private func stepArms(_ dt: Double) {
        let k = 1 - exp(-dt * 6), t = clock
        if let d = dance {
            for c in 0..<5 {
                man[c].ta = Story.sector(c) + sin(t * d.speed + Double(c) * 1.9) * d.wob
                man[c].tlen = d.amp * (0.62 + 0.38 * sin(t * d.speed * 1.4 + Double(c) * 1.7))
                man[c].tz = 1 + 0.08 * sin(t * 2.2 + Double(c))
            }
        }
        for c in 0..<5 {
            var da = man[c].ta - man[c].a; da = atan2(sin(da), cos(da))
            man[c].a += da * k; man[c].len += (man[c].tlen - man[c].len) * k; man[c].z += (man[c].tz - man[c].z) * k
        }
        you?.manual = man.map { SIMD4(cos($0.a), sin($0.a), max(0.6, $0.z), $0.len) }
        // the black itself tugs around while the colours move
        if let y = you, g?.o !== y {
            if wiggle > 0 {
                y.grabK = 7
                y.grab = SIMD2(engine.cx + sin(t * 3.1) * wiggle + sin(t * 7.3) * wiggle * 0.4, engine.cy + cos(t * 2.6) * wiggle * 0.8)
            } else if stage != .name && stage != .orb { y.grab = nil }
        }
    }

    // MARK: 1. This is your orb
    @MainActor private func sOrb() async throws {
        stage = .orb; orbit.colMix = 0; armsOff(); you?.tr = 0.12
        try await sleep(0.8)
        try await cap("This is your orb", above: true); try await sleep(0.25); arrowOn = true; arrowProgress = 0
        try await sleep(3.4)
        arrowOn = false
        try await cap("Your orb is entirely unique to you", above: true)
        try await sleep(3.2); try await cap(nil)
    }

    // MARK: 2. Spell your name
    private var nameR: Double { min(0.37, (W / 2 - 22) / U) }
    private var letterR: Double { .pi * nameR / Double(letters.count) / 1.04 }
    private func ringSlot(_ i: Int) -> (a: Double, R: Double, dir: Double) { (-Double.pi / 2 + Double(i) * 2 * .pi / Double(letters.count), nameR, 2.2) }
    @discardableResult private func spawnLetter(_ i: Int) -> Orb {
        let o = engine.addStandIn(r: letterR, at: center)
        o.letter = letters[i]; o.letterIndex = i; o.nospring = true
        o.orbit = ringSlot(i)
        ringLetters.append(o)
        return o
    }
    private var rowGeom: (rr: Double, step: Double, total: Double) {
        let n = Double(row.count), room = 2 * (nameR - letterR * 1.7)
        let rr = min(letterR * 1.25, room / ((n + 1) * 1.86))
        return (rr, rr * 1.86, (n + 1) * rr * 1.86)
    }
    private func toRow(_ o: Orb) {
        ringLetters.removeAll { $0 === o }
        let i = row.filter { $0.x < o.x }.count
        o.orbit = nil; o.inRow = true; o.free = true
        row.insert(o, at: i)
        lastName = clock; thump(0.35)
    }
    private func outOfRow(_ o: Orb) { row.removeAll { $0 === o }; o.inRow = false; engine.remove(o.id); lastName = clock; tick() }
    var nameSoFar: String {
        var out = "", up = true
        for o in row { guard let ch = o.letter else { continue }; if ch == " " { out += " "; up = true } else { out += up ? String(ch) : String(ch).lowercased(); up = false } }
        return out
    }
    @MainActor private func sName() async throws {
        row = []; lastName = 0; you?.tr = 0.12
        stage = .name
        for i in letters.indices { spawnLetter(i); try await sleep(0.035) }
        try await cap("Spell your name")
        // no button: a beat after the last letter lands, your orb takes the name
        try await until { row.contains { $0.letter != " " } && g == nil && clock - lastName > 2.6 }
        stage = .nameOut
        let full = nameSoFar.trimmingCharacters(in: .whitespaces).split(separator: " ").joined(separator: " ")
        me.fullName = full; me.name = full.split(separator: " ").first.map(String.init) ?? full
        try await cap(nil)
        let c = center
        for (i, o) in row.enumerated() { o.free = true; o.home = (c.x, c.y, 12); _ = i }
        try await sleep(0.3)
        for o in ringLetters { o.orbit = nil; o.home = (c.x, c.y, 9) }
        try await sleep(0.2); you?.tr = 0.12 * 1.2; you?.grab = nil; thump(0.6)
        try await sleep(0.5)
        for o in row + ringLetters { engine.remove(o.id) }
        row = []; ringLetters = []
        you?.tr = 0.12 * 0.9; try await sleep(0.24); you?.tr = 0.12
        dance = (0.42, 2.2, 0.35); wiggle = 0.012; thump(0.4)
        try await sleep(2.7); dance = nil; wiggle = 0; armsOff(); try await sleep(0.7)
    }
    private func tickLetters() {
        guard stage == .name, let y = you else { return }
        let c = center, geo = rowGeom, n = row.count
        for (i, o) in row.enumerated() where o.grab == nil {
            o.tr = geo.rr; o.home = (c.x - geo.total / 2 + geo.step * (Double(i) + 0.5), c.y, 14)
        }
        y.tr = n > 0 ? geo.rr * 1.1 : 0.12
        y.grabK = n > 0 ? 14 : 16
        y.grab = n > 0 ? SIMD2(c.x - geo.total / 2 + geo.step * (Double(n) + 0.5), c.y) : nil
    }
    /// Letter labels for the layer.
    struct LetterLabel: Identifiable { let id: UUID; let text: String; let at: CGPoint; let size: CGFloat }
    var letterLabels: [LetterLabel] {
        var out: [LetterLabel] = []
        var up = true
        for o in row {
            guard let ch = o.letter else { continue }
            let t = ch == " " ? "" : (up ? String(ch) : String(ch).lowercased())
            up = ch == " "
            out.append(LetterLabel(id: o.id, text: t, at: screen(o), size: CGFloat(max(9, rpx(o) * 0.95))))
        }
        for o in ringLetters { if let ch = o.letter { out.append(LetterLabel(id: o.id, text: ch == " " ? "␣" : String(ch), at: screen(o), size: CGFloat(max(9, rpx(o) * 0.95)))) } }
        return out
    }

    // MARK: 3. How old are you
    private let pitTopF = 0.75, gravity = 2.6
    private var pitTop: Double { H * pitTopF }
    private var pitFill: Int { let r = br * U; return Int(W * (H - pitTop) * 0.78 / (.pi * r * r)) }
    private func ringR(_ n: Int) -> Double { let chord = n > 2 ? br * 1.94 / (2 * sin(.pi / Double(n))) : 0; return max(br * 3, chord) }
    private func spawnBank() {
        let r = br * U
        let p = world(CGPoint(x: r + Double.random(in: 0...1) * (W - 2 * r), y: H + r * 0.6))
        let o = engine.addStandIn(r: br, at: p)
        o.bankOrb = true; o.nospring = true; o.grav = gravity; o.vy = -0.4
        o.jit = Double.random(in: -0.4...0.4); o.jr = Double.random(in: -0.25...0.25)
        bank.append(o)
    }
    private func joinRing(_ o: Orb, quiet: Bool) {
        bank.removeAll { $0 === o }
        o.home = nil; o.fly = false; o.grav = 0
        o.ang = atan2(o.y - engine.cy, o.x - engine.cx) - engine.t * 0.018
        ring.append(o)
        func norm(_ a: Double) -> Double { let m = a.truncatingRemainder(dividingBy: 2 * .pi); return m < 0 ? m + 2 * .pi : m }
        ring.sort { norm($0.ang) < norm($1.ang) }
        if !quiet { tick(); lastAdd = clock }
    }
    private func leaveRing(_ o: Orb) {
        ring.removeAll { $0 === o }
        o.orbit = nil; o.tr = br; o.bankOrb = true; o.grav = gravity
        bank.append(o); tick(); lastAdd = clock
    }
    @MainActor private func sAge() async throws {
        br = orbit.friends.reduce(0) { $0 + Orbit.radius(of: $1) } / Double(max(1, orbit.friends.count)) * min(0.56, W / U * 0.5)
        ring = []; bank = []; lastAct = clock; lastAdd = 0; ageConfirmed = false; spawnT = 0; cyF = 0.36; drain = false
        stage = .age
        try await sleep(0.35)
        // your orb breaks into the first eighteen
        let c = center
        for i in 0..<18 {
            let o = engine.addStandIn(r: br, at: SIMD2(c.x + cos(Double(i)) * 0.01, c.y + sin(Double(i)) * 0.01))
            o.nospring = true; o.jit = Double.random(in: -0.4...0.4); o.jr = Double.random(in: -0.25...0.25)
            ring.append(o)
        }
        you?.tr = 0
        try await sleep(0.5)
        numberOn = true
        try await cap("How old are you?")
        lastAct = clock; lastAdd = 0
        try await until { ageConfirmed || (lastAdd > 0 && ring.count > 18 && g == nil && !bank.contains { $0.fly } && clock - lastAdd > 4) }
        stage = .ageOut
        var b = me.basics ?? Basics(); b.age = ring.count; me.basics = b
        thump(0.6)
        drain = true
        for o in bank { o.fly = false; o.grav = gravity * 1.6 }
        for o in ring { o.orbit = nil; o.home = (engine.cx, engine.cy, 10) }
        numberOn = false; promptOn = false
        try await sleep(0.38); you?.tr = 0.12; try await sleep(0.2)
        for o in ring { engine.remove(o.id) }
        try await sleep(0.7)
        for o in bank { engine.remove(o.id) }
        bank = []; ring = []
        cyF = 0.44; try await cap(nil)
        try await sleep(0.4)
    }
    var ageNumber: Int {
        let c = center, n = ring.count, R = ringR(n)
        var shown = n
        for o in ring where o.grab != nil && n > 18 && hypot(o.x - c.x, o.y - c.y) > R + br * 2.5 { shown -= 1 }
        return max(18, shown)
    }
    private func pitPhysics() {
        let ps = bank.filter { $0.grab == nil && !$0.fly && $0.alive }
        let tl = world(CGPoint(x: 0, y: 0)), brp = world(CGPoint(x: W, y: H - 2))
        for _ in 0..<3 {
            for i in ps.indices {
                let a = ps[i]
                for j in (i + 1)..<max(i + 1, ps.count) {
                    let b = ps[j], dx = b.x - a.x, dy = b.y - a.y, mn = (a.r + b.r) * 1.1, d2 = dx * dx + dy * dy
                    if d2 >= mn * mn || d2 < 1e-10 { continue }
                    let d = sqrt(d2), push = (mn - d) / 2, ux = dx / d, uy = dy / d
                    a.x -= ux * push; a.y -= uy * push; b.x += ux * push; b.y += uy * push
                    let rv = (b.vx - a.vx) * ux + (b.vy - a.vy) * uy
                    if rv < 0 { a.vx += ux * rv * 0.5; a.vy += uy * rv * 0.5; b.vx -= ux * rv * 0.5; b.vy -= uy * rv * 0.5 }
                }
                if !drain && a.y + a.r > brp.y { a.y = brp.y - a.r; if a.vy > 0 { a.vy = 0 } }
                if a.x - a.r < tl.x { a.x = tl.x + a.r; a.vx = abs(a.vx) * 0.3 }
                if a.x + a.r > brp.x { a.x = brp.x - a.r; a.vx = -abs(a.vx) * 0.3 }
            }
        }
    }
    private func tickAge() {
        let c = center
        if stage == .age && bank.count < min(pitFill, Orbit.capacity - 14 - ring.count) && clock - spawnT > (bank.count < 20 ? 0.03 : 0.14) { spawnBank(); spawnT = clock }
        for o in bank {
            if o.grab != nil { o.grav = 0; continue }
            if o.fly {
                let sy = Double(screen(o).y)
                if hypot(o.x - c.x, o.y - c.y) < ringR(ring.count) + br * 2.2 || sy < pitTop - 140 { joinRing(o, quiet: false); continue }
                if clock - o.flyT > 1.5 { o.fly = false; o.home = nil; o.grav = gravity } else { o.grav = 0; o.home = (c.x, c.y, 6) }
                continue
            }
            if stage == .age { o.grav = gravity }
        }
        pitPhysics()
        guard stage == .age else { return }
        // past a point the ring stops growing and its orbs get a touch smaller, so it always fits above the prompt
        let n = ring.count, Rmax = min(W / 2 - 22, pitTop - 120 - H * cyF) / U
        let Rnat = ringR(n), f = Rnat > Rmax ? Rmax / Rnat : 1, R = Rnat * f
        for (i, o) in ring.enumerated() {
            if o.grab != nil { o.orbit = nil; continue }
            o.tr = br * f
            let sp = 2 * .pi / Double(max(n, 1))
            o.orbit = (a: -Double.pi / 2 + Double(i) * sp + o.jit * min(sp, 0.9) * 0.5, R: R + o.jr * br * f, dir: 1.0)
        }
        promptOn = clock - lastAct > 8
    }
    var promptY: CGFloat { CGFloat(pitTop - 96) }
    func confirmAge() { if stage == .age { ageConfirmed = true } }

    // MARK: 4 + 5. Split into choices
    @MainActor private func choose(_ opts: [(value: String, label: String, symbol: String?, sex: String?)], _ positions: [(Double, Double)], r: Double, caption: String?) async throws -> String {
        choiceOrbs = []; picked = nil
        if let caption { try await cap(caption) }
        let c = center
        you?.tr = 0.04 // a little of it always stays in the middle
        for (i, op) in opts.enumerated() {
            let o = engine.addStandIn(r: r, at: c)
            o.nospring = true; o.home = (c.x + positions[i].0, c.y + positions[i].1, 5); o.choice = op.value
            choiceOrbs.append(o)
        }
        choiceViews = opts.enumerated().map { ChoiceView(id: $0.offset, label: $0.element.label, symbol: $0.element.symbol, sex: $0.element.sex) }
        stage = .choice
        try await sleep(0.6); choicesOn = true
        try await until { picked != nil }
        stage = .choiceOut; Resonator.shared.play(.snap)
        let p = picked ?? opts[0].value
        choicesOn = false
        for o in choiceOrbs { o.home = (c.x, c.y, 2.2) } // back together, slowly
        try await sleep(0.7); you?.tr = 0.12
        try await sleep(0.5); for o in choiceOrbs { engine.remove(o.id) }
        try await sleep(0.3); choiceOrbs = []; choiceViews = []; try await cap(nil)
        try await sleep(0.7)
        return p
    }
    private func tickChoices() {
        for (i, o) in choiceOrbs.enumerated() where i < choiceViews.count {
            choiceViews[i].at = screen(o); choiceViews[i].r = CGFloat(rpx(o))
        }
    }
    func pick(_ i: Int) { if stage == .choice, i < choiceOrbs.count { picked = choiceOrbs[i].choice } }

    // MARK: 6. Colour arrives
    @MainActor private func sColours() async throws {
        stage = .colours
        let R = heroR; you?.tr = R
        try await sleep(0.7)
        dance = (0.42, 3.2, 0.45); wiggle = 0.016; try await sleep(1.7)
        dance = nil; wiggle = 0; armsOff(); you?.tr = R * 0.8; try await sleep(0.52)
        Resonator.shared.play(.ascend)
        you?.tr = R * 1.14; colTween = (orbit.colMix, 1, clock, 0.38); dance = (0.9, 3.6, 0.3); wiggle = 0.02
        try await sleep(0.52); you?.tr = R; dance = (0.52, 1.6, 0.28); wiggle = 0.011
        try await sleep(3.5)
        dance = nil; wiggle = 0; armsOff()
        let sol = Element.sol.index, ya = Story.starAngle(0)
        orbit.layerOverride = [sol] + [0, 1, 2, 3, 4].filter { $0 != sol }
        arm(sol, ya, 0.55)
        orbit.targetZoom = 1.14; orbit.targetCamX = engine.cx + cos(ya) * R * 0.45; orbit.targetCamY = engine.cy + sin(ya) * R * 0.45
        try await sleep(0.9)
        try await cap("This is a part of your personality and changes with you.")
        try await sleep(2.6)
        arm(sol, ya, 0.95, 1.3); thump(0.5); try await sleep(1.1)
        arm(sol, ya, 0.25, 0.82); try await sleep(1.1)
        arm(sol, ya, 0.62, 1.05)
        try await cap("Larger colours mean it’s a bigger part of you.")
        try await sleep(3); try await cap(nil)
        try await sleep(0.4); orbit.targetZoom = 1; orbit.targetCamX = 0; orbit.targetCamY = 0; try await sleep(1.3)
        try await cap("Different colours can mean different things.")
        try await sleep(3)
        orbit.layerOverride = [0, 1, 2, 3, 4]
        for (j, ax) in Catalog.axes.enumerated() { arm(ax.element.index, Story.starAngle(j), armLen(0.5)) }
        try await sleep(0.9)
        try await cap("Let’s get to know you")
        try await sleep(2.6)
    }

    // MARK: 7. The five sides of you
    @MainActor private func sKnow() async throws {
        amt = [Double](repeating: 0.5, count: 5); counts = [Int](repeating: 0, count: 5); isSet = [Bool](repeating: false, count: 5)
        open = 0; active = nil; told = false; intsAxis = nil; pills = []; taken = []; allSet = 0
        me.interests = [:]; me.picks = [:]
        stage = .know
        try await cap(Catalog.axes[0].name)
        lastAct = clock
        try await until { allSet > 0 && g == nil && clock - lastAct > 7 }
        stage = .knowOut
        clearPills(); knob = nil
        var ax: [String: Double] = [:]
        for (j, a) in Catalog.axes.enumerated() { ax[a.element.rawValue] = max(Catalog.axisMin, amt[j]) }
        me.axes = ax
        try await cap(nil)
    }
    private func tip(_ j: Int) -> (CGPoint, Double) {
        guard let y = you else { return (.zero, 0) }
        let m = man[Catalog.axes[j].element.index], p = screen(y), d = rpx(y) * (m.z + m.len)
        return (CGPoint(x: Double(p.x) + cos(m.a) * d, y: Double(p.y) + sin(m.a) * d), m.a)
    }
    private func tickKnow() {
        for (j, a) in Catalog.axes.enumerated() { arm(a.element.index, Story.starAngle(j), armLen(amt[j]), armZ(counts[a.element.index])) }
        let show = stage == .know && open < 5 && !isSet[open] && active == nil
        knob = show ? tip(open).0 : nil
        tickPills()
    }
    private func grabArm(_ p: SIMD2<Double>) -> Int? {
        guard let y = you else { return nil }
        let d = hypot(p.x - y.x, p.y - y.y); if d < y.r * 0.35 { return nil }
        let ang = atan2(p.y - y.y, p.x - y.x)
        var best: Int?, bd = 9.0
        for j in 0...min(open, 4) {
            let da = abs(atan2(sin(ang - Story.starAngle(j)), cos(ang - Story.starAngle(j))))
            if da < bd { bd = da; best = j }
        }
        return bd < 0.75 ? best : nil
    }
    private func releaseArm(_ j: Int) {
        isSet[j] = true; active = nil
        showPills(j)
        if j == open && open < 4 { open += 1 }
        if isSet.allSatisfy({ $0 }) && allSet == 0 { allSet = clock }
    }
    // interests float around the tip; untouched ones fade away and something else takes their place
    private let life = 4.3, fade = 2.1, maxVis = 6
    private func showPills(_ j: Int) {
        if intsAxis == j { return }
        clearPills()
        intsAxis = j
        queue = Catalog.axes[j].ints.filter { !taken.contains($0.0) }
        for i in 0..<5 where !queue.isEmpty { addPill(queue.removeFirst(), child: false, parent: nil, delay: Double(i) * 0.12) }
    }
    private func addPill(_ v: (String, [String]), child: Bool, parent: String?, delay: Double = 0) {
        pillSeq += 1
        let used = Set(pills.filter { !$0.gone }.map(\.slot))
        let slot = (0..<maxVis).first { !used.contains($0) } ?? 0
        pills.append(Pill(id: pillSeq, name: v.0, kids: v.1, child: child, parent: parent, born: clock + delay, slot: slot))
    }
    private func clearPills() { for i in pills.indices where !pills[i].gone { pills[i].gone = true; pills[i].goneAt = clock }; intsAxis = nil }
    func tapPill(_ id: Int) {
        guard let j = intsAxis, let i = pills.firstIndex(where: { $0.id == id && !$0.gone }) else { return }
        lastAct = clock
        let p = pills[i], el = Catalog.axes[j].element
        let iid = Catalog.interestID(named: p.name)
        me.interests[iid] = 6; taken.insert(p.name); counts[el.index] += 1
        if let parent = p.parent { var pk = me.picks ?? [:]; pk[parent, default: []].append(p.name); me.picks = pk }
        thump(0.25 + 0.08 * Float(min(6, counts[el.index])))
        pills[i].gone = true; pills[i].goneAt = clock
        let kids = p.kids.filter { !taken.contains($0) }
        if !kids.isEmpty {
            addPill((kids[0], []), child: true, parent: iid)
            if kids.count > 1 && pills.filter({ !$0.gone }).count < maxVis { addPill((kids[1], []), child: true, parent: iid, delay: 0.12) }
            lastDrill = clock
        } else if !queue.isEmpty { addPill(queue.removeFirst(), child: false, parent: nil) }
    }
    private func tickPills() {
        pills.removeAll { $0.gone && clock - $0.goneAt > 0.6 }
        guard let j = intsAxis else { return }
        for i in pills.indices where !pills[i].gone {
            let age = clock - pills[i].born
            pills[i].fading = age > fade
            if age > life {
                pills[i].gone = true; pills[i].goneAt = clock
                if !pills[i].child { queue.append((pills[i].name, pills[i].kids)) }
                if !queue.isEmpty { addPill(queue.removeFirst(), child: false, parent: nil) }
            }
        }
        let (t, a) = tip(j), o = you.map { screen($0) } ?? .zero, orr = you.map { rpx($0) } ?? 0
        let top = Double(orbit.insets.top), bot = Double(orbit.insets.bottom)
        var ps: [(Int, Double, Double, Double, Double)] = pills.indices.filter { !pills[$0].gone }.map { i in
            let pl = pills[i], off = (Double(pl.slot) - Double(maxVis - 1) / 2) * 0.62, ang = a + off, dist = 78 + Double(pl.slot % 2) * 46
            let w = Double(pl.name.count) * 8.2 + 42
            return (i, Double(t.x) + cos(ang) * dist, Double(t.y) + sin(ang) * dist, w, 38.0)
        }
        for _ in 0..<8 {
            for i in ps.indices { for k in (i + 1)..<max(i + 1, ps.count) {
                let dx = ps[k].1 - ps[i].1, dy = ps[k].2 - ps[i].2
                let ox = (ps[i].3 + ps[k].3) / 2 + 8 - abs(dx), oy = (ps[i].4 + ps[k].4) / 2 + 6 - abs(dy)
                if ox > 0 && oy > 0 {
                    if oy < ox { let m = oy / 2 * (dy < 0 ? -1 : 1); ps[i].2 -= m; ps[k].2 += m }
                    else { let m = ox / 2 * (dx < 0 ? -1 : 1); ps[i].1 -= m; ps[k].1 += m }
                }
            } }
            for i in ps.indices {
                let dx = ps[i].1 - Double(o.x), dy = ps[i].2 - Double(o.y), d = max(1, hypot(dx, dy)), need = orr * 1.25 + ps[i].4 / 2 + 10
                if d < need { ps[i].1 = Double(o.x) + dx / d * need; ps[i].2 = Double(o.y) + dy / d * need }
                ps[i].1 = max(ps[i].3 / 2 + 10, min(W - ps[i].3 / 2 - 10, ps[i].1))
                ps[i].2 = max(top + 150, min(H - bot - 90, ps[i].2))
            }
        }
        for p in ps {
            let bob = sin(clock / 0.9 + Double(pills[p.0].id)) * 3.5
            let target = CGPoint(x: p.1, y: p.2 + bob)
            if let s = pills[p.0].shown { pills[p.0].shown = CGPoint(x: s.x + (target.x - s.x) * 0.12, y: s.y + (target.y - s.y) * 0.12) }
            else { pills[p.0].shown = target }
        }
    }
    func axisColor(_ id: Int) -> Color { intsAxis.map { Catalog.axes[$0].element.color } ?? OrbPalette.ink }

    // MARK: 8. Contacts
    @MainActor private func sContacts() async throws {
        stage = .contacts
        you?.tr = heroR * 0.72; orbit.targetZoom = 1; orbit.targetCamX = 0; orbit.targetCamY = 0
        try await cap("Add your contacts?")
        contactsOn = true; contact = nil
        try await sleep(0.1)
        // friend-sized orbs drift in and clump around Yes
        let yes = CGPoint(x: W / 2, y: H - Double(orbit.insets.bottom) - 60 - 54 - 30)
        let fr = br > 0 ? br : 0.045
        for i in 0..<16 {
            let a = Double(i) / 16 * 2 * .pi + Double.random(in: 0...0.3)
            let rx = 86 + Double.random(in: 0...30), ry = 48 + Double.random(in: 0...24)
            let h = world(CGPoint(x: Double(yes.x) + cos(a) * rx, y: Double(yes.y) + sin(a) * ry))
            let s0 = world(CGPoint(x: Double(yes.x) + cos(a) * 260, y: Double(yes.y) + sin(a) * 200))
            let o = engine.addStandIn(r: fr * Double.random(in: 0.7...1.0), at: s0)
            o.nospring = true
            o.home = (h.x, h.y, 4)
            friendsOrbs.append(o)
            try await sleep(0.045)
        }
        try await until { contact != nil }
        contactsOn = false
        for o in friendsOrbs { o.home = (o.x, world(CGPoint(x: 0, y: H + 200)).y, 3) }
        if contact == true {
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        }
        for o in friendsOrbs { engine.remove(o.id) }
        friendsOrbs = []
        try await cap(nil); try await sleep(0.3)
    }
    func answerContacts(_ yes: Bool) { contact = yes; if yes { Resonator.shared.play(.snap) } }
    var yesCenter: CGPoint { CGPoint(x: W / 2, y: H - Double(orbit.insets.bottom) - 60 - 54 - 30) }

    // MARK: Touches
    func down(_ p: CGPoint) {
        lastAct = clock; promptOn = false
        let w = world(p)
        var o = engine.hit(w.x, w.y)
        if let x = o {
            if index == 0 && !x.anchor { o = nil }
            if index != 0 && x.anchor { o = nil }
            if stage == .choice && x.choice == nil { o = nil }
            if stage == .name && x.letter == nil { o = nil }
            if stage != .name && x.letter != nil { o = nil }
            if stage != .age && (x.bankOrb || ring.contains { $0 === x }) { o = nil }
            if stage == .age && ring.contains(where: { $0 === x }) && ring.count <= 18 { o = nil }
            if stage != .choice && x.choice != nil { o = nil }
            if friendsOrbs.contains(where: { $0 === x }) { o = nil }
        }
        g = Grab(o: o, start: p, off: o.map { SIMD2($0.x - w.x, $0.y - w.y) } ?? .zero, p0: w)
        if stage == .know, let j = grabArm(w) {
            g?.arm = j; g?.amt0 = amt[j]; active = j; knob = nil
            if intsAxis != nil && intsAxis != j { clearPills() }
            Task { @MainActor in try? await self.cap(Catalog.axes[j].name) }
            if !told {
                told = true
                Task { @MainActor in
                    try? await self.sleep(0.5)
                    if self.stage == .know && self.active != nil { try? await self.cap("Pull out for more of you. Push in for less.") }
                }
            }
        }
    }
    func move(_ p: CGPoint) {
        guard var gr = g else { return }
        if hypot(p.x - gr.start.x, p.y - gr.start.y) > 6 { gr.moved = true }
        g = gr
        let w = world(p)
        if let j = gr.arm {
            let a = Story.starAngle(j), r = max(you?.r ?? 0.1, 0.01)
            let proj = ((w.x - gr.p0.x) * cos(a) + (w.y - gr.p0.y) * sin(a)) / r
            let v = max(Catalog.axisMin, min(1, gr.amt0 + proj / 0.72 * 0.85)), prev = amt[j]
            if Int(v * 20) != Int(prev * 20) { thump(Float(0.15 + 0.7 * v)) }
            if v >= 1 && prev < 1 {
                Resonator.shared.play(VibrationScore(name: "thud", beats: [Beat(t: 0, intensity: 1, sharpness: 0.1), Beat(t: 0.05, intensity: 0.5, sharpness: 0.1)]))
                man[Catalog.axes[j].element.index].z += 0.12
            }
            amt[j] = v
            return
        }
        guard let o = gr.o, gr.moved else { return }
        if o.anchor && index == 0 {
            let c = center
            var t = SIMD2(w.x + gr.off.x, w.y + gr.off.y)
            let d = hypot(t.x - c.x, t.y - c.y), mx = 0.22
            if d > mx { t = SIMD2(c.x + (t.x - c.x) / d * mx, c.y + (t.y - c.y) / d * mx) }
            o.grabK = 1.2; o.grab = t
            return
        }
        if stage == .age || stage == .name {
            o.pin = nil; o.home = nil; o.grav = 0; o.fly = false; o.orbit = nil
            o.grab = SIMD2(w.x + gr.off.x, w.y + gr.off.y)
        }
    }
    func up(_ p: CGPoint) {
        guard let gr = g else { return }
        g = nil
        gr.o?.grab = nil
        if let a = gr.o, a.anchor { a.grabK = 16 }
        if let j = gr.arm {
            releaseArm(j)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                guard let self, self.active == nil, self.stage == .know, self.intsAxis == j else { return }
                Task { @MainActor in try? await self.cap(Catalog.axes[j].name) }
            }
            return
        }
        guard let o = gr.o else { return }
        if stage == .choice, let c = o.choice, !gr.moved { picked = c; return }
        if stage == .name, o.letter != nil {
            let c = center, geo = rowGeom
            if o.inRow {
                if abs(o.y - c.y) > geo.rr * 3 || abs(o.x - c.x) > geo.total / 2 + geo.rr * 3 { outOfRow(o) }
                else { row.removeAll { $0 === o }; row.insert(o, at: row.filter { $0.x < o.x }.count); lastName = clock }
                return
            }
            if hypot(o.x - c.x, o.y - c.y) < nameR - letterR * 2 {
                if o.letter == " " && row.isEmpty { o.orbit = ringSlot(o.letterIndex); return }
                let i = o.letterIndex
                toRow(o)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) { [weak self] in
                    guard let self, self.stage == .name else { return }
                    self.spawnLetter(i)
                }
            } else { o.orbit = ringSlot(o.letterIndex) }
            return
        }
        if stage == .age && gr.moved {
            let c = center
            if ring.contains(where: { $0 === o }) {
                if ring.count > 18 && hypot(o.x - c.x, o.y - c.y) > ringR(ring.count) + br * 2.5 { leaveRing(o) }
            } else {
                let sy = Double(screen(o).y)
                if o.vy < -0.15 || sy < pitTop - 40 { o.fly = true; o.flyT = clock } else { o.grav = gravity }
            }
        }
    }

    // MARK: Every frame
    func tick(_ dt: Double) {
        clock += dt
        let top = Double(orbit.insets.top)
        let tl = world(CGPoint(x: 6, y: top)), br_ = world(CGPoint(x: W - 6, y: H - 2))
        engine.rect = (l: tl.x, t: tl.y, r: br_.x, b: br_.y)
        engine.cx = 0; engine.cy = (H * cyF - H / 2) / U; engine.gather = 0
        if let ct = colTween {
            let k = min(1, (clock - ct.t0) / ct.dur)
            orbit.colMix = ct.from + (ct.to - ct.from) * k
            if k >= 1 { colTween = nil }
        }
        if index == 6 && stage == .know { tickKnow() }
        stepArms(dt)
        if stage == .age || stage == .ageOut { tickAge() }
        if !choiceOrbs.isEmpty { tickChoices() }
        if stage == .name { tickLetters() }
        if arrowOn { arrowProgress = min(1, arrowProgress + dt / 1.1) }
    }
    var youScreen: CGPoint { you.map { screen($0) } ?? .zero }
    var youRadius: CGFloat { CGFloat(you.map { rpx($0) } ?? 0) }
}

// MARK: - The layer on top of the field

struct StoryLayer: View {
    let orbit: Orbit
    let story: Story

    var body: some View {
        let _ = orbit.frame
        let top = orbit.insets.top
        ZStack(alignment: .topLeading) {
            // letters
            ForEach(story.letterLabels) { l in
                Text(l.text).font(.app(l.size, .bold)).foregroundStyle(OrbPalette.paper)
                    .position(l.at).allowsHitTesting(false)
            }
            // caption
            if let c = story.caption {
                let y: CGFloat = story.captionAbove ? max(top + 40, story.youScreen.y - story.youRadius - 80) : top + 62
                Text(c)
                    .font(.display(27)).foregroundStyle(OrbPalette.ink)
                    .multilineTextAlignment(.center)
                    .frame(width: orbit.size.width - 56)
                    .position(x: orbit.size.width / 2, y: y)
                    .opacity(story.captionOn ? 1 : 0)
                    .offset(y: story.captionOn ? 0 : 10)
                    .animation(.easeOut(duration: 0.45), value: story.captionOn)
                    .animation(.easeOut(duration: 0.45), value: c)
                    .allowsHitTesting(false)
            }
            // pencil arrow to your orb
            if story.arrowOn {
                PencilArrow(from: CGPoint(x: orbit.size.width / 2 + 96, y: max(top + 40, story.youScreen.y - story.youRadius - 80) + 8),
                            to: CGPoint(x: story.youScreen.x + story.youRadius * 0.78, y: story.youScreen.y - story.youRadius * 0.78 - 6))
                    .trim(from: 0, to: story.arrowProgress)
                    .stroke(OrbPalette.ink, style: StrokeStyle(lineWidth: 2.3, lineCap: .round, lineJoin: .round))
                    .allowsHitTesting(false)
            }
            // age
            if story.numberOn {
                Button { story.confirmAge() } label: {
                    Text("\(story.ageNumber)").font(.display(62)).foregroundStyle(OrbPalette.ink).monospacedDigit()
                }
                .buttonStyle(.plain)
                .position(story.youScreen)
            }
            VStack(spacing: 6) {
                Text("Try grabbing and throwing an orb").font(.app(16, .semibold))
                Image(systemName: "arrow.down").font(.system(size: 22, weight: .regular))
            }
            .foregroundStyle(OrbPalette.ink)
            .frame(width: orbit.size.width)
            .position(x: orbit.size.width / 2, y: story.promptY + 30)
            .opacity(story.promptOn ? 0.5 : 0)
            .animation(.easeInOut(duration: 0.8), value: story.promptOn)
            .allowsHitTesting(false)
            // choices
            ForEach(story.choiceViews) { c in
                Group {
                    if let s = c.sex { SexSymbol(male: s == "male").stroke(OrbPalette.paper, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).frame(width: 30, height: 30) }
                    else if let sym = c.symbol { Image(systemName: sym).font(.system(size: 24, weight: .medium)).foregroundStyle(OrbPalette.paper) }
                }
                .position(c.at)
                .opacity(story.choicesOn ? 1 : 0)
                .allowsHitTesting(false)
                Text(c.label).font(.display(18)).foregroundStyle(OrbPalette.ink)
                    .position(x: c.at.x, y: c.at.y + c.r + 20)
                    .opacity(story.choicesOn ? 1 : 0)
                    .onTapGesture { story.pick(c.id) }
            }
            .animation(.easeInOut(duration: 0.35), value: story.choicesOn)
            // knob on the tip of the colour to grab next
            if let k = story.knob {
                Circle().fill(Color.white.opacity(0.55)).overlay(Circle().strokeBorder(OrbPalette.ink, lineWidth: 2))
                    .frame(width: 30, height: 30)
                    .shadow(color: .black.opacity(0.15), radius: 7, y: 4)
                    .position(k)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            // interests
            ForEach(story.pills) { p in
                if let at = p.shown {
                    Button { story.tapPill(p.id) } label: {
                        HStack(spacing: 8) {
                            Circle().fill(story.axisColor(p.id)).frame(width: 9, height: 9)
                            Text(p.name).font(.app(15, .semibold)).foregroundStyle(OrbPalette.ink)
                        }
                        .padding(.horizontal, 15).padding(.vertical, 11)
                        .glassCapsule()
                        .overlay(Capsule().strokeBorder(p.child ? story.axisColor(p.id) : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .position(at)
                    .opacity(p.gone ? 0 : p.fading ? 0 : 1)
                    .animation(.linear(duration: p.fading && !p.gone ? 2.2 : 0.3), value: p.fading)
                    .animation(.easeOut(duration: 0.3), value: p.gone)
                    .allowsHitTesting(!p.gone)
                }
            }
            // contacts
            if story.contactsOn {
                VStack(spacing: 54) {
                    Button { story.answerContacts(true) } label: {
                        Text("Yes").font(.display(20)).foregroundStyle(OrbPalette.paper)
                            .padding(.horizontal, 50).padding(.vertical, 18)
                            .background(OrbPalette.ink, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    HStack(alignment: .bottom, spacing: 4) {
                        Button { story.answerContacts(false) } label: {
                            Text("No").font(.app(16, .semibold)).foregroundStyle(OrbPalette.muted).padding(.horizontal, 26).padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                        DustBunny().frame(width: 46, height: 38)
                    }
                }
                .position(x: orbit.size.width / 2, y: story.yesCenter.y + 50)
                .transition(.opacity.combined(with: .offset(y: 16)))
            }
        }
        .frame(width: orbit.size.width, height: orbit.size.height, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.4), value: story.contactsOn)
    }
}

/// A hand-drawn arrow: a loose curve and a two-stroke head.
struct PencilArrow: Shape {
    let from: CGPoint
    let to: CGPoint
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: from)
        p.addCurve(to: to, control1: CGPoint(x: from.x + 46, y: from.y + 4), control2: CGPoint(x: to.x + 40, y: to.y - 50))
        let ang = atan2(50.0, -40.0) + .pi
        func h(_ a: Double) -> CGPoint { CGPoint(x: to.x + cos(a) * 12, y: to.y + sin(a) * 12) }
        p.move(to: h(ang - 0.5)); p.addLine(to: to); p.addLine(to: h(ang + 0.55))
        return p
    }
}

/// ♂ / ♀ drawn as strokes in a 24×24 box.
struct SexSymbol: Shape {
    let male: Bool
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 24
        var p = Path()
        if male {
            p.addEllipse(in: CGRect(x: 4 * s, y: 8 * s, width: 12 * s, height: 12 * s))
            p.move(to: CGPoint(x: 14.3 * s, y: 9.7 * s)); p.addLine(to: CGPoint(x: 20 * s, y: 4 * s))
            p.move(to: CGPoint(x: 15 * s, y: 4 * s)); p.addLine(to: CGPoint(x: 20 * s, y: 4 * s)); p.addLine(to: CGPoint(x: 20 * s, y: 9 * s))
        } else {
            p.addEllipse(in: CGRect(x: 6 * s, y: 3 * s, width: 12 * s, height: 12 * s))
            p.move(to: CGPoint(x: 12 * s, y: 15 * s)); p.addLine(to: CGPoint(x: 12 * s, y: 22 * s))
            p.move(to: CGPoint(x: 8.5 * s, y: 18.5 * s)); p.addLine(to: CGPoint(x: 15.5 * s, y: 18.5 * s))
        }
        return p
    }
}

/// A little dust bunny that wobbles beside No.
struct DustBunny: View {
    var body: some View {
        TimelineView(.animation) { tl in
            let t = tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let c = CGPoint(x: size.width / 2, y: size.height * 0.58)
                var fluff = Path()
                for i in 0..<14 {
                    let a = Double(i) / 14 * 2 * .pi, r = 13 + (i % 2 == 0 ? 4 : 0) + sin(t * 3 + Double(i)) * 0.8
                    let pt = CGPoint(x: c.x + cos(a) * r * 1.25, y: c.y + sin(a) * r * 0.9)
                    if i == 0 { fluff.move(to: pt) } else { fluff.addLine(to: pt) }
                }
                fluff.closeSubpath()
                ctx.fill(fluff, with: .color(Color(red: 0.74, green: 0.72, blue: 0.68)))
                ctx.stroke(fluff, with: .color(Color(red: 0.64, green: 0.62, blue: 0.58)), lineWidth: 1)
                for dx in [-5.0, 5.0] { ctx.fill(Path(ellipseIn: CGRect(x: c.x + dx - 1.8, y: c.y - 3, width: 3.6, height: 3.6)), with: .color(.black.opacity(0.8))) }
            }
            .rotationEffect(.degrees(sin(t * 2) * 4), anchor: .bottom)
        }
        .allowsHitTesting(false)
    }
}
