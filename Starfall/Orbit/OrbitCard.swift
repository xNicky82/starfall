import SwiftUI

/// Dark card that rises above the tab bar. The field re-centres above it so nothing hides.
struct OrbitCardHost: View {
    let orbit: Orbit

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let s = orbit.sheet {
                Group {
                    switch s {
                    case .person(let id): PersonCard(orbit: orbit, id: id)
                    case .read: ReadCard(orbit: orbit)
                    }
                }
                .padding(20)
                .frame(maxWidth: 460, alignment: .leading)
                .background(OrbPalette.ink, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 25, y: 18)
                .foregroundStyle(OrbPalette.paper)
                .padding(.horizontal, max(10, orbit.insets.leading))
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { orbit.cardHeight = g.size.height; orbit.refreshRegion() }
                        .onChange(of: g.size.height) { _, h in orbit.cardHeight = h; orbit.refreshRegion() }
                })
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .padding(.bottom, orbit.size.height - orbit.barTop + 10)
        .frame(width: orbit.size.width, height: orbit.size.height)
    }
}

struct PersonCard: View {
    let orbit: Orbit
    let id: UUID
    @AppStorage("pref.neverMet") private var suggestNeverMet = true

    var body: some View {
        if id == orbit.me.id {
            SelfCard(orbit: orbit)
        } else if let s = orbit.soul(id) {
            let me = orbit.me
            let r = orbit.resonance(me, s)
            let nearby = orbit.tab == .home
            // Age, school, work and city are for friends only. Nearby strangers see a first name.
            let friend = orbit.isFriend(id)
            let mine = Set(me.interests.keys)
            let only = s.activeInterests.map { $0.0 }.filter { !mine.contains($0.id) }
            let shared = r.sharedInterests.compactMap { Catalog.facet($0) }
            let values = r.sharedValues.prefix(3).compactMap { Catalog.facet($0) }
            let here = orbit.engine.orbs.filter { $0.alive && !$0.anchor && $0.id != id }
                .map { $0.soul }.sorted { orbit.resonance(s, $0).score > orbit.resonance(s, $1).score }.prefix(3)
            let neverMet = (!friend || !suggestNeverMet) ? [] : Array(orbit.friends
                .filter { f in f.id != id && !here.contains { $0.id == f.id } }
                .sorted { orbit.resonance(s, $0).score > orbit.resonance(s, $1).score }.prefix(3))

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    CardHead(soul: s, label: nearby ? "Nearby · \(orbit.distance(s))" : "Friend",
                             title: friend ? s.nameAndAge : s.name)
                    if friend { CardFacts(basics: s.basics) }
                    if friend { CircleControl(orbit: orbit, id: id) }
                    group("Shared · \(shared.count + values.count)") {
                        if shared.isEmpty && values.isEmpty {
                            Text("Nothing in common yet, so \(s.name) keeps a gap and the edge stays dark.")
                                .font(.app(14)).opacity(0.6)
                        } else {
                            FlowLayout {
                                ForEach(shared) { OrbChip(text: $0.name, color: $0.element.color) }
                                ForEach(values) { OrbChip(text: $0.name, color: $0.element.color) }
                            }
                        }
                    }
                    if !r.sharedSpecifics.isEmpty {
                        group("Specifically") {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(r.sharedSpecifics.prefix(4).enumerated()), id: \.offset) { _, sp in
                                    Text(specificLine(sp.interest, sp.name, me, s)).font(.app(15))
                                }
                            }
                        }
                    }
                    if !only.isEmpty {
                        group("Only \(s.name)") {
                            FlowLayout { ForEach(only) { OrbChip(text: $0.name, color: $0.element.color, dim: true) } }
                        }
                    }
                    if friend && !here.isEmpty {
                        group("\(s.name) with the others here") { PairTiles(orbit: orbit, a: s, others: Array(here)) }
                    }
                    if !neverMet.isEmpty {
                        group("Never met, would click") { PairTiles(orbit: orbit, a: s, others: neverMet) }
                    }
                    HStack(spacing: 8) {
                        Spacer()
                        if nearby {
                            ghost("Pass") { orbit.pass(id) }
                            switch (orbit.online ? orbit.relation(id) : nil) ?? "" {
                            case "outgoing": ghost("Asked") { orbit.closeSheet() }
                            case "incoming": solid("Accept") { orbit.sayHi(id) }
                            default: solid(orbit.online ? "Add friend" : "Say hi") { orbit.sayHi(id) }
                            }
                        } else {
                            ghost("Close") { orbit.closeSheet() }
                            solid("Message") { orbit.message(id) }
                        }
                    }
                }
            }
            .frame(maxHeight: orbit.size.height * 0.52)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// "Hockey · you watch, Theo plays". Watch or play is assumed from Observe to Partake when not stated.
    private func specificLine(_ interest: String, _ name: String, _ me: Soul, _ s: Soul) -> String {
        guard let w = Catalog.engagement[interest] else { return name }
        func conjugate(_ v: String) -> String {
            var parts = v.split(separator: " ").map(String.init)
            guard var first = parts.first else { return v }
            if first == "go" || first == "do" || ["ch", "sh", "s", "x"].contains(where: { first.hasSuffix($0) }) { first += "es" } else { first += "s" }
            parts[0] = first
            return parts.joined(separator: " ")
        }
        func verb(_ e: Engagement, _ third: Bool) -> String {
            let base: String
            switch e {
            case .watch: base = w.watch.lowercased()
            case .play: base = w.play.lowercased()
            case .both: base = "do both"
            }
            return third ? conjugate(base) : base
        }
        let a = me.engagement(interest).mode, b = s.engagement(interest).mode
        if a == b { return "\(name) · you both \(verb(a, false))" }
        return "\(name) · you \(verb(a, false)), \(s.name) \(verb(b, true))"
    }
}

/// The top of every card: the orb on a little square of ground, a quiet label, the name.
struct CardHead: View {
    let soul: Soul
    let label: String
    let title: String
    var photo: UIImage? = nil

    var body: some View {
        HStack(spacing: 14) {
            SoloOrb(soul: soul, photo: photo)
                .frame(width: 56, height: 56)
                .background(OrbPalette.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text(label).font(.app(13, .medium)).opacity(0.6)
                Text(title).font(.display(24)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Close circle or wider circle: which ring a friend sits on.
struct CircleControl: View {
    let orbit: Orbit
    let id: UUID
    @State private var close = false

    var body: some View {
        HStack(spacing: 4) {
            seg("Close circle", on: close) { set(true) }
            seg("Wider circle", on: !close) { set(false) }
        }
        .padding(4)
        .background(OrbPalette.ink2, in: Capsule())
        .onAppear { close = orbit.closeCircle.contains(id) }
    }

    private func seg(_ t: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.app(13.5, .semibold))
                .foregroundStyle(on ? OrbPalette.ink : OrbPalette.paper.opacity(0.6))
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(on ? OrbPalette.paper : .clear, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func set(_ toClose: Bool) {
        guard toClose != close else { return }
        let inner = orbit.closeCircle.count, outer = orbit.friends.count - inner
        if toClose && inner >= 6 { orbit.show("Your close circle is full at 6"); return }
        if !toClose && inner <= 2 { orbit.show("Your close circle needs at least 2"); return }
        if toClose && outer <= 2 { orbit.show("Your wider circle needs at least 2"); return }
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { close = toClose }
        if toClose { orbit.closeCircle.insert(id) } else { orbit.closeCircle.remove(id) }
        orbit.saveCircles()
        Resonator.shared.play(.tick)
        orbit.apply()
    }
}

/// Little windows into the field: this person beside each of the others. Hold one to introduce them.
struct PairTiles: View {
    let orbit: Orbit
    let a: Soul
    let others: [Soul]
    @State private var holding: UUID?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(others, id: \.id) { b in
                VStack(alignment: .leading, spacing: 6) {
                    PairOrbs(a: a, b: b, shared: shared(a, b))
                        .aspectRatio(4 / 3, contentMode: .fit)
                        .background(OrbPalette.ground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .scaleEffect(holding == b.id ? 0.94 : 1)
                    Text(b.name).font(.display(13)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 0.65) {
                    Resonator.shared.play(.snap)
                    orbit.introduce(a.id, b.id)
                } onPressingChanged: { p in
                    withAnimation(.easeOut(duration: p ? 0.6 : 0.2)) { holding = p ? b.id : nil }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(a.name) and \(b.name)")
                .accessibilityHint("Hold to introduce them")
                .accessibilityAction(named: "Introduce") { orbit.introduce(a.id, b.id) }
            }
            ForEach(0..<max(0, 3 - others.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 1) }
        }
    }

    private func shared(_ a: Soul, _ b: Soul) -> [Double] {
        Element.allCases.map { min(a.elements[$0] ?? 0, b.elements[$0] ?? 0) }
    }
}

/// Tapping yourself: your card as friends see it.
struct SelfCard: View {
    let orbit: Orbit
    @Environment(Store.self) private var store

    var body: some View {
        let me = orbit.me
        let interests = me.activeInterests.map(\.0).sorted { me.interestWeight($0.id) > me.interestWeight($1.id) }
        let values = me.topValues.prefix(3).map(\.0)
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                CardHead(soul: me, label: "You", title: me.nameAndAge.isEmpty ? "You" : me.nameAndAge, photo: store.photo)
                CardFacts(basics: me.basics)
                if !interests.isEmpty {
                    group("Into") { FlowLayout { ForEach(interests) { OrbChip(text: $0.name, color: $0.element.color) } } }
                }
                if !values.isEmpty {
                    group("Holds") { FlowLayout { ForEach(values) { OrbChip(text: $0.name, color: $0.element.color) } } }
                }
                HStack(spacing: 8) {
                    Spacer()
                    ghost("Close") { orbit.closeSheet() }
                    solid("Edit profile") { orbit.select(.profile) }
                }
            }
        }
        .frame(maxHeight: orbit.size.height * 0.52)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Friends: how the whole group fits, and who has never met but would click.
struct ReadCard: View {
    let orbit: Orbit

    var body: some View {
        let me = orbit.me
        let fr = orbit.friends
        let all = [me] + fr
        let pairs = all.indices.flatMap { i in all.indices.filter { $0 > i }.map { (all[i], all[$0]) } }
        let scores = pairs.map { orbit.resonance($0.0, $0.1).score }
        let cohesion = scores.isEmpty ? 0 : scores.reduce(0, +) / Double(scores.count)
        let strangers = pairs.filter { $0.0.id != me.id && $0.1.id != me.id }
            .map { ($0.0, $0.1, orbit.resonance($0.0, $0.1)) }
            .sorted { $0.2.score > $1.2.score }.prefix(3)
        let avg: (Soul) -> Double = { s in
            let xs = all.filter { $0.id != s.id }.map { orbit.resonance(s, $0).score }
            return xs.reduce(0, +) / Double(max(1, xs.count))
        }
        let ranked = fr.map { ($0, avg($0)) }.sorted { $0.1 > $1.1 }

        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Circle read · \(fr.count) friends").font(.app(13, .medium)).opacity(0.6)
                        Text("Everyone").font(.display(24)).tracking(-0.4)
                    }
                    Spacer()
                    HStack(alignment: .top, spacing: 1) {
                        Text("\(Int((cohesion * 100).rounded()))").font(.app(42, .semibold)).tracking(-1.4)
                        Text("%").font(.app(17, .semibold)).padding(.top, 3)
                    }
                    .monospacedDigit()
                }
                Text("Average resonance across every pairing.").font(.app(14)).opacity(0.6)
                if !strangers.isEmpty {
                    group("Never met, would click") {
                        VStack(spacing: 8) {
                            ForEach(Array(strangers.enumerated()), id: \.offset) { _, p in
                                row("\(p.0.name) + \(p.1.name)", p.2.score, line(p.2))
                            }
                        }
                    }
                }
                if let b = ranked.first {
                    group("The bridge") {
                        row(b.0.name, b.1, "Highest average with everyone, so the easiest person to build plans around.")
                    }
                }
                if let d = ranked.last, ranked.count > 2, d.1 < (ranked.first?.1 ?? 0) - 0.08 {
                    group("Drifting") { row(d.0.name, d.1, "Least overlap with the rest of the group.") }
                }
                HStack { Spacer(); ghost("Close") { orbit.closeSheet() } }
            }
        }
        .frame(maxHeight: orbit.size.height * 0.5)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func line(_ r: Resonance) -> String {
        let names = (r.sharedInterests + r.sharedValues).prefix(3).compactMap { Catalog.facet($0)?.name.lowercased() }
        guard !names.isEmpty else { return "They overlap in energy more than in specifics." }
        return "Both into " + names.joined(separator: ", ") + "."
    }
    private func row(_ title: String, _ score: Double, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.app(15, .semibold))
                Spacer()
                Text("\(Int((score * 100).rounded()))%").font(.app(15, .semibold)).monospacedDigit()
            }
            Text(note).font(.app(13.5)).opacity(0.6).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(OrbPalette.ink2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Shared pieces

private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.app(13, .semibold)).opacity(0.6)
        content()
    }
}
private func ghost(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.app(14, .semibold))
            .padding(.horizontal, 15).padding(.vertical, 11)
            .overlay(Capsule().strokeBorder(OrbPalette.paper.opacity(0.22), lineWidth: 1))
    }
    .buttonStyle(.plain)
}
private func solid(_ title: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
        Text(title).font(.app(14, .semibold))
            .foregroundStyle(OrbPalette.ink)
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(OrbPalette.paper, in: Capsule())
    }
    .buttonStyle(.plain)
}

struct OrbChip: View {
    let text: String
    let color: Color
    var dim = false
    var light = false

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(dim ? Color.clear : color)
                .overlay(Circle().strokeBorder(dim ? OrbPalette.paper.opacity(0.6) : .clear, lineWidth: 1))
                .frame(width: 7, height: 7)
            Text(text).font(.app(13.5, .medium))
        }
        .foregroundStyle(light ? OrbPalette.ink : (dim ? OrbPalette.paper.opacity(0.6) : OrbPalette.paper))
        .padding(.leading, 10).padding(.trailing, 12).padding(.vertical, 8)
        .background(light ? Color.white.opacity(0.6) : OrbPalette.ink2, in: Capsule())
    }
}

/// Proportional strip of energy colours.
struct EnergyBar: View {
    let weights: [Element: Double]
    var thin = false

    var body: some View {
        let items = Element.allCases.map { ($0, weights[$0] ?? 0) }.filter { $0.1 > 0.02 }
        let tot = items.reduce(0) { $0 + $1.1 }
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    let e = item.0, w = item.1
                    Rectangle().fill(e.color)
                        .frame(width: max(0, (g.size.width - CGFloat(max(0, items.count - 1)) * 2) * CGFloat(w / max(tot, 1e-6))))
                }
            }
        }
        .frame(height: thin ? 4 : 8)
        .background(OrbPalette.ink2)
        .clipShape(Capsule())
    }
}

/// Wraps chips onto as many lines as they need.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            w = max(w, x - spacing)
        }
        return CGSize(width: min(w, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}

// MARK: - Orb snapshots: one orb, or two reaching their shared colours toward each other

/// Draws a few orbs with the field's own shader on a clear background.
struct OrbSnapView: View {
    let orbs: [Float]
    let offs: [Float]
    let depth: [Float]
    var n: Int { orbs.count / 4 }

    var body: some View {
        Rectangle()
            .fill(Color.white)
            .colorEffect(ShaderLibrary.orbSnap(.float(Float(n)), .floatArray(orbs), .floatArray(offs),
                                               .floatArray(depth), .floatArray(OrbPalette.flat)))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

enum OrbSnap {
    /// Band directions when an orb sits alone: its colours fan out around it.
    static let dirs: [CGPoint] = (0..<5).map { k in CGPoint(x: cos(Double(k) * 1.26 - 1.57), y: sin(Double(k) * 1.26 - 1.57)) }

    /// Offsets of each colour behind an orb of radius r. With `toward`, shared colours reach that way.
    static func offsets(_ s: Soul, r: CGFloat, toward: CGPoint? = nil, shared: [Double]? = nil) -> (offs: [CGPoint?], w: [Double]) {
        let w = Element.allCases.map { s.elements[$0] ?? 0 }
        let mx = max(w.max() ?? 0, 1e-6)
        let smx = max(shared?.max() ?? 0, 1e-6)
        var out: [CGPoint?] = []
        for c in 0..<5 {
            if w[c] < 0.04 { out.append(nil); continue }
            if let t = toward, let sh = shared, sh[c] > 0.02 {
                let k = r * CGFloat(0.2 + 0.55 * sh[c] / smx)
                out.append(CGPoint(x: t.x * k, y: t.y * k))
            } else {
                let m = r * CGFloat(toward != nil ? 0.05 + 0.08 * w[c] / mx : 0.1 + 0.26 * w[c] / mx)
                out.append(CGPoint(x: dirs[c].x * m, y: dirs[c].y * m))
            }
        }
        return (out, w)
    }

    /// Pack orbs (centre, radius, band offsets, weights) into shader arrays.
    static func pack(_ items: [(c: CGPoint, r: CGFloat, offs: [CGPoint?], w: [Double])]) -> (orbs: [Float], offs: [Float], depth: [Float]) {
        var orbs: [Float] = [], offs = [Float](repeating: 0, count: max(1, items.count) * 15)
        var wsum = [Double](repeating: 0, count: 5)
        for (i, it) in items.enumerated() {
            orbs += [Float(it.c.x), Float(it.c.y), Float(it.r), 0]
            for c in 0..<5 {
                guard let d = it.offs[c] else { continue }
                let k = (i * 5 + c) * 3
                offs[k] = Float(d.x); offs[k + 1] = Float(d.y); offs[k + 2] = 1
                wsum[c] += it.w[c]
            }
        }
        var depth = [Float](repeating: 0, count: 5)
        for (rank, c) in (0..<5).sorted(by: { wsum[$0] > wsum[$1] }).enumerated() { depth[c] = Float(rank) }
        return (orbs, offs, depth)
    }
}

/// One soul's orb, alone, in a square. Your own photo sits inside yours.
struct SoloOrb: View {
    let soul: Soul
    var photo: UIImage? = nil

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let r = min(w, h) * 0.3
            let c = CGPoint(x: w / 2, y: h / 2 - 2)
            let o = OrbSnap.offsets(soul, r: r)
            let p = OrbSnap.pack([(c, r, o.offs, o.w)])
            ZStack {
                OrbSnapView(orbs: p.orbs, offs: p.offs, depth: p.depth)
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(width: r * 1.8, height: r * 1.8).clipShape(Circle())
                        .position(c)
                }
            }
        }
    }
}

/// Two souls side by side, their shared colours reaching for each other.
struct PairOrbs: View {
    let a: Soul
    let b: Soul
    let shared: [Double]

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let r = min(h * 0.19, w * 0.125), gap = r * 3.0
            let A = OrbSnap.offsets(a, r: r, toward: CGPoint(x: 1, y: 0), shared: shared)
            let B = OrbSnap.offsets(b, r: r, toward: CGPoint(x: -1, y: 0), shared: shared)
            let p = OrbSnap.pack([(CGPoint(x: w / 2 - gap / 2, y: h / 2 - 3), r, A.offs, A.w),
                                  (CGPoint(x: w / 2 + gap / 2, y: h / 2 - 3), r, B.offs, B.w)])
            OrbSnapView(orbs: p.orbs, offs: p.offs, depth: p.depth)
        }
    }
}
