import SwiftUI

/// Profile: your orb fanned open at the top, then everything it is made of, all editable in place.
/// Every edit writes to `store.me`, and the orb above recolours live.
struct ProfileLayer: View {
    @Bindable var orbit: Orbit
    @Environment(Store.self) private var store
    @State private var adding = false
    @State private var open: String?

    var body: some View {
        if let me = store.me {
            let soul = Binding<Soul>(get: { store.me ?? me }, set: { store.me = $0 })
            // A real page: your orb is part of the scroll content, so everything moves together.
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ProfileOrb(orbit: orbit)
                    VStack(alignment: .leading, spacing: 28) {
                        ProfileHero(soul: soul, stats: [(orbit.friends.count, "friends"),
                                                        (me.interests.count, "interests")])
                        interestsSection(me, soul)
                    }
                    .foregroundStyle(OrbPalette.ink)
                    .padding(.horizontal, 20)
                    .padding(.top, 26)
                    .padding(.bottom, orbit.size.height - orbit.barTop + 24)
                    .frame(maxWidth: 520)
                }
                .frame(maxWidth: .infinity)
                .background(GeometryReader { g in
                    Color.clear.preference(key: ProfileScrollKey.self, value: g.frame(in: .named("profileScroll")).minY)
                })
            }
            .ignoresSafeArea() // content starts at the very top of the screen, exactly where the field put your orb
            .coordinateSpace(name: "profileScroll")
            .onPreferenceChange(ProfileScrollKey.self) { y in orbit.setProfileScroll(-y) }
            .overlay(alignment: .top) {
                OrbitHeader(orbit: orbit, title: "Profile", subtitle: "") {
                    AddFriendsButton(orbit: orbit).padding(.trailing, 2)
                    Button { orbit.pickPhoto = false; orbit.showDetails = true } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(OrbPalette.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .glassCapsule()
                    .accessibilityLabel("Settings")
                }
                .padding(.bottom, 14)
                .background(
                    LinearGradient(stops: [.init(color: OrbPalette.ground, location: 0), .init(color: OrbPalette.ground, location: 0.7),
                                           .init(color: OrbPalette.ground.opacity(0), location: 1)], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false))
            }
            .frame(width: orbit.size.width, height: orbit.size.height, alignment: .top)
            .onChange(of: store.me) { _, _ in orbit.refreshMe() }
            .sheet(isPresented: $adding) { AddInterestsSheet(soul: soul) }
        }
    }

    // MARK: Sections

    /// The five sides of you, one bar per colour. Never below the floor: nobody has none of any.
    private func axesSection(_ soul: Binding<Soul>) -> some View {
        section("Your colours", "") {
            VStack(spacing: 16) {
                ForEach(Catalog.axes) { ax in
                    let v = soul.wrappedValue.axes?[ax.element.rawValue] ?? (soul.wrappedValue.nature[ax.element] ?? 0.2) * 2.5
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Circle().fill(ax.element.color).frame(width: 9, height: 9)
                            Text(ax.name).font(.app(15, .medium))
                        }
                        GeometryReader { g in
                            let w = g.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(OrbPalette.ink.opacity(0.07))
                                Capsule().fill(ax.element.color).frame(width: w * CGFloat(min(1, max(Catalog.axisMin, v))))
                            }
                            .frame(height: 10)
                            .frame(maxHeight: .infinity)
                            .horizontalDrag { p in
                                let nv = (min(1, max(Catalog.axisMin, Double(p.x / max(1, w)))) * 20).rounded() / 20
                                guard abs(nv - v) > 0.001 else { return }
                                Resonator.shared.tick()
                                var ax2 = soul.wrappedValue.axes ?? Dictionary(uniqueKeysWithValues: Catalog.axes.map { a in
                                    (a.element.rawValue, min(1, max(Catalog.axisMin, (soul.wrappedValue.nature[a.element] ?? 0.2) * 2.5))) })
                                ax2[ax.element.rawValue] = nv
                                soul.wrappedValue.axes = ax2
                            }
                        }
                        .frame(height: 30)
                    }
                }
            }
        }
    }

    private func natureSection(_ soul: Binding<Soul>) -> some View {
        section("Your nature", "Where you sit on each spectrum sets which colours you are.") {
            VStack(spacing: 18) {
                ForEach(Catalog.traits) { p in
                    NatureSlider(polarity: p, value: soul.wrappedValue.trait(p.id)) { soul.wrappedValue.traits[p.id] = $0 }
                }
            }
        }
    }

    private func coloursSection(_ me: Soul) -> some View {
        let els = me.aura
        let maxW = els.first?.1 ?? 1
        return section("Your colours", "Nature picks the colours. Your interests decide how strongly each one takes hold.") {
            VStack(spacing: 10) {
                ForEach(Array(els.enumerated()), id: \.offset) { _, item in
                    let e = item.0, w = item.1
                    HStack(spacing: 12) {
                        Text(e.name).font(.app(14, .medium)).frame(width: 64, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(OrbPalette.ink.opacity(0.07))
                                Capsule().fill(e.color).frame(width: g.size.width * CGFloat(w / maxW))
                            }
                        }
                        .frame(height: 6)
                        Text("\(Int((w * 100).rounded()))%").font(.app(13)).monospacedDigit()
                            .foregroundStyle(OrbPalette.muted).frame(width: 36, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func interestsSection(_ me: Soul, _ soul: Binding<Soul>) -> some View {
        let ids = me.interests.keys.sorted { (me.interests[$0] ?? 0) > (me.interests[$1] ?? 0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Interests").font(.display(20)).tracking(-0.2)
                Spacer()
                Button { adding = true } label: {
                    Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundStyle(OrbPalette.ink)
                        .frame(width: 34, height: 34).background(Color.white.opacity(0.55), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add interests")
            }
            VStack(spacing: 10) {
                ForEach(ids, id: \.self) { id in
                    if let f = Catalog.facet(id) {
                        InterestCard(facet: f, soul: soul, open: open == id) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { open = open == id ? nil : id }
                        }
                    }
                }
                Button { adding = true } label: {
                    Label("Add interests", systemImage: "plus")
                        .font(.app(15, .semibold))
                        .frame(maxWidth: .infinity).padding(.vertical, 13)
                        .background(Color.white.opacity(0.55), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func valuesSection(_ me: Soul, _ soul: Binding<Soul>) -> some View {
        section("Values", "What you hold. The faint part is what your interests already feed it.") {
            VStack(spacing: 12) {
                ForEach(Catalog.values) { f in
                    ValueBar(facet: f, direct: me.valueWeight(f.id), under: me.undercurrent(into: f.id),
                             limit: me.valueLimit(f.id)) { soul.wrappedValue.setValue(f.id, $0) }
                }
            }
        }
    }

    private func section<C: View>(_ title: String, _ note: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.display(20)).tracking(-0.2)
            }
            content()
        }
    }
}

// MARK: - A spectrum: Introvert ↔ Extrovert and the rest

struct NatureSlider: View {
    let polarity: Polarity
    let value: Double
    let onChange: (Double) -> Void

    var body: some View {
        let lc = polarity.leftEnergy.color, rc = polarity.rightEnergy.color
        VStack(spacing: 8) {
            HStack {
                Text(polarity.left).font(.system(size: 15, weight: value < -0.12 ? .semibold : .regular))
                    .foregroundStyle(value < -0.12 ? OrbPalette.ink : OrbPalette.muted)
                Spacer()
                Text(reading).font(.app(12, .medium)).foregroundStyle(OrbPalette.muted)
                Spacer()
                Text(polarity.right).font(.system(size: 15, weight: value > 0.12 ? .semibold : .regular))
                    .foregroundStyle(value > 0.12 ? OrbPalette.ink : OrbPalette.muted)
            }
            GeometryReader { g in
                let w = g.size.width, knob: CGFloat = 24
                let x = (w - knob) * CGFloat((value + 1) / 2)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(LinearGradient(colors: [lc, lc.opacity(0.25), rc.opacity(0.25), rc], startPoint: .leading, endPoint: .trailing))
                        .frame(height: 6)
                        .padding(.horizontal, knob / 2)
                    HStack(spacing: 0) {
                        ForEach(0..<9, id: \.self) { i in
                            Circle().fill(OrbPalette.ink.opacity(i == 4 ? 0.35 : 0.15)).frame(width: 3, height: 3)
                            if i < 8 { Spacer(minLength: 0) }
                        }
                    }
                    .padding(.horizontal, knob / 2 - 1.5)
                    .offset(y: 11)
                    Circle()
                        .fill(OrbPalette.ink)
                        .overlay(Circle().strokeBorder(value < 0 ? lc : rc, lineWidth: abs(value) > 0.05 ? 2 : 0).padding(-1))
                        .frame(width: knob, height: knob)
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .offset(x: x)
                }
                .frame(height: knob)
                .frame(maxHeight: .infinity)
                .horizontalDrag { p in
                    let raw = Double((p.x - knob / 2) / max(1, w - knob)) * 2 - 1
                    let nv = (min(max(raw, -1), 1) * 8).rounded() / 8
                    if nv != value { Resonator.shared.tick(); onChange(nv) }
                }
            }
            .frame(height: 30)
        }
        .accessibilityElement()
        .accessibilityLabel("\(polarity.left) to \(polarity.right)")
        .accessibilityValue(reading)
        .accessibilityAdjustableAction { dir in
            let step = dir == .increment ? 0.125 : -0.125
            onChange(min(1, max(-1, value + step)))
        }
    }

    private var reading: String {
        let a = abs(value)
        if a < 0.13 { return "Balanced" }
        let pole = value < 0 ? polarity.left : polarity.right
        return a > 0.8 ? "Fully \(pole.lowercased())" : a > 0.4 ? "Mostly \(pole.lowercased())" : "Leaning \(pole.lowercased())"
    }
}

// MARK: - One interest: how much, watch or play, and the specifics

struct InterestCard: View {
    let facet: Facet
    @Binding var soul: Soul
    let open: Bool
    let onTap: () -> Void

    var body: some View {
        let id = facet.id
        let w = soul.interestWeight(id)
        let ascended = soul.ascended.contains(id)
        let eng = soul.engagement(id)
        let options = Catalog.types(for: id)
        let picked = soul.specifics(id)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Circle().fill(facet.element.color).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(facet.name).font(.app(16, .semibold))
                    Text(subtitle(picked: picked, eng: eng, ascended: ascended))
                        .font(.app(13)).foregroundStyle(OrbPalette.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.down")
                    .font(.app(13, .semibold))
                    .foregroundStyle(OrbPalette.muted)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)

            if open {
                LightBar(value: w, ceiling: Soul.interestCeiling, limit: soul.interestLimit(id), color: facet.element.color, locked: ascended) {
                    soul.setInterest(id, $0)
                }
                if Catalog.engagement[id] != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            ForEach(Engagement.allCases, id: \.self) { m in
                                let on = eng.mode == m
                                Button { soul.setEngagement(id, on && !eng.assumed ? nil : m) } label: {
                                    Text(Catalog.engagementWord(id, m) ?? m.rawValue.capitalized)
                                        .font(.app(13.5, .semibold))
                                        .foregroundStyle(on ? OrbPalette.paper : OrbPalette.ink)
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(on ? OrbPalette.ink.opacity(eng.assumed ? 0.45 : 1) : Color.white.opacity(0.6), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        if eng.assumed {
                            Text("Assumed from where you sit on Observe to Partake. Tap one to say for sure.")
                                .font(.app(12.5)).foregroundStyle(OrbPalette.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !options.isEmpty {
                    FlowLayout {
                        ForEach(options, id: \.self) { n in
                            let on = picked.contains(n)
                            Button { soul.toggleSpecific(id, n) } label: {
                                Text(n).font(.app(13.5, .medium))
                                    .foregroundStyle(on ? OrbPalette.paper : OrbPalette.ink)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(on ? facet.element.color : Color.white.opacity(0.6), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                HStack {
                    if ascended {
                        Button("Bring back to an interest") { soul.descend(id) }
                    } else if soul.canAscend(id), let root = facet.root.flatMap(Catalog.facet) {
                        Button("Ascend into \(root.name)") { Resonator.shared.play(.ascend); soul.ascend(id) }
                    }
                    Spacer()
                    Button("Remove", role: .destructive) { soul.toggleInterest(id) }
                }
                .font(.app(14, .semibold))
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.45), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func subtitle(picked: [String], eng: (mode: Engagement, assumed: Bool), ascended: Bool) -> String {
        if ascended, let root = facet.root.flatMap(Catalog.facet) { return "Ascended into \(root.name)" }
        var parts: [String] = []
        if let word = Catalog.engagementWord(facet.id, eng.mode) { parts.append(word + (eng.assumed ? " (assumed)" : "")) }
        if !picked.isEmpty { parts.append(picked.joined(separator: ", ")) }
        return parts.isEmpty ? "Tap to pick specifics" : parts.joined(separator: " · ")
    }
}

/// Drag to spend light. The faint end of the track is what the bank still allows.
struct LightBar: View {
    let value: Double
    let ceiling: Double
    let limit: Double
    let color: Color
    var locked = false
    var under: Double = 0
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(OrbPalette.ink.opacity(0.06))
                Capsule().fill(color.opacity(0.14)).frame(width: w * CGFloat(min(1, limit / ceiling)))
                if under > 0 {
                    Capsule().fill(color.opacity(0.35)).frame(width: w * CGFloat(min(1, (value + under) / ceiling)))
                }
                Capsule().fill(color).frame(width: max(8, w * CGFloat(min(1, value / ceiling))))
            }
            .frame(height: 10)
            .frame(maxHeight: .infinity)
            .horizontalDrag { p in
                guard !locked else { return }
                let nv = (Double(p.x / max(1, w)) * ceiling).rounded()
                let clamped = min(max(0, nv), limit)
                if clamped != value { Resonator.shared.tick(); onChange(clamped) }
            }
        }
        .frame(height: 26)
        .padding(.vertical, -8)
        .opacity(locked ? 0.6 : 1)
    }
}

struct ValueBar: View {
    let facet: Facet
    let direct: Double
    let under: Double
    let limit: Double
    let onChange: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(facet.element.color).frame(width: 8, height: 8)
                Text(facet.name).font(.app(15, .medium))
                Text(facet.line).font(.app(13)).foregroundStyle(OrbPalette.muted).lineLimit(1)
                Spacer()
            }
            LightBar(value: direct, ceiling: Soul.valueCeiling, limit: limit, color: facet.element.color, under: under, onChange: onChange)
        }
    }
}

// MARK: - Add interests

struct AddInterestsSheet: View {
    @Binding var soul: Soul
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Catalog.values) { v in
                    let items = Catalog.interests(rootedIn: v.id)
                    if !items.isEmpty {
                        Section(v.name) {
                            ForEach(items) { f in
                                Button { soul.toggleInterest(f.id) } label: {
                                    HStack {
                                        Circle().fill(f.element.color).frame(width: 8, height: 8)
                                        Text(f.name).foregroundStyle(OrbPalette.ink)
                                        Spacer()
                                        if soul.interests[f.id] != nil {
                                            Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(OrbPalette.ink)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Interests")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text("\(Int(soul.remaining.rounded())) light left").font(.app(13)).foregroundStyle(OrbPalette.muted)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(OrbPalette.ink)
    }
}

// MARK: - Your orb on the Profile page (inside the scroll view, so it scrolls like everything else)

struct ProfileOrb: View {
    let orbit: Orbit
    @Environment(Store.self) private var store

    var body: some View {
        let _ = orbit.frame
        let rPx = orbit.profileOrbRadius
        let side = rPx * 4.6
        let c = CGPoint(x: side / 2, y: side / 2)
        let snap = orbit.youSnap(center: c)
        VStack(spacing: 0) {
            Color.clear.frame(height: orbit.orbTop)
            ZStack {
                OrbSnapView(orbs: snap.orbs, offs: snap.offs, depth: snap.depth)
                    .frame(width: side, height: side)
                if let img = store.photo {
                    let d = CGFloat(snap.orbs[2]) * 2 * 0.9
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: d, height: d).clipShape(Circle())
                }
            }
            .frame(width: rPx * 2, height: rPx * 2)
            .opacity(orbit.profileSolo ? 1 : 0)
            .contentShape(Circle())
            .onTapGesture { orbit.pickPhoto = true; orbit.showDetails = true }
            .accessibilityElement()
            .accessibilityLabel(store.photo == nil ? "Add a photo" : "Change photo")
            .accessibilityAddTraits(.isButton)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Your photo inside your orb, on every tab (the Profile page draws its own)

struct ProfilePhoto: View {
    let orbit: Orbit
    @Environment(Store.self) private var store

    var body: some View {
        let _ = orbit.frame
        ZStack(alignment: .topLeading) {
            if !orbit.attuning, orbit.story == nil, !orbit.profileSolo, let img = store.photo,
               let you = orbit.engine.orbs.first(where: { $0.anchor }), you.r * orbit.U * orbit.zoom > 7 {
                let p = orbit.toScreen(you.x, you.y)
                let d = CGFloat(you.r * orbit.U * orbit.zoom) * 2 * 0.9
                Image(uiImage: img)
                    .resizable().scaledToFill()
                    .frame(width: d, height: d)
                    .clipShape(Circle())
                    .position(p)
                    .transition(.opacity)
            }
        }
        .frame(width: orbit.size.width, height: orbit.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct ProfileScrollKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}
