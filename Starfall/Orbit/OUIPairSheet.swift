import SwiftUI

/// Pair with OUI: your OUI shows up as an orb. Tap it and it's yours.
struct OUIPairSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Store.self) private var store
    private var link: OUILink { OUILink.shared }
    @State private var breathe = false
    @State private var landed = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Pair with OUI").font(.display(17))
                HStack {
                    Spacer()
                    Button(link.phase == .paired ? "Done" : "Cancel") { dismiss() }
                        .font(.app(15, .semibold))
                        .foregroundStyle(link.phase == .paired ? OrbPalette.paper : OrbPalette.ink)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(link.phase == .paired ? OrbPalette.ink : Color.white.opacity(0.7), in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).padding(.top, 18)

            Spacer(minLength: 0)
            stage.frame(height: 320)
            Text(status)
                .font(.app(15, .medium))
                .foregroundStyle(OrbPalette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
                .frame(minHeight: 44, alignment: .top)
                .animation(.easeInOut(duration: 0.25), value: status)
            if case .failed = link.phase {
                Button { link.startSearch() } label: {
                    Text("Try again").font(.app(15, .semibold)).foregroundStyle(OrbPalette.paper)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(OrbPalette.ink, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(OrbPalette.ink)
        .background(Color(red: 0.929, green: 0.929, blue: 0.922).ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .onAppear {
            link.startSearch()
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { breathe = true }
        }
        .onDisappear { link.stopSearch() }
        .onChange(of: link.phase) { _, p in
            if p == .paired {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { landed = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { dismiss() }
            }
        }
    }

    // MARK: The orbs

    @ViewBuilder private var stage: some View {
        switch link.phase {
        case .paired:
            // your OUI takes on your colours
            ZStack {
                if let me = store.me { SoloOrb(soul: me, photo: nil).frame(width: 260, height: 260) }
            }
            .scaleEffect(landed ? 1 : 0.6)
            .opacity(landed ? 1 : 0)
        case .unavailable, .idle:
            orb(size: 110, dim: true)
        default:
            if link.found.isEmpty {
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().strokeBorder(OrbPalette.ink.opacity(0.08), lineWidth: 1)
                            .frame(width: 130 + CGFloat(i) * 70, height: 130 + CGFloat(i) * 70)
                            .scaleEffect(breathe ? 1.06 : 0.96)
                            .opacity(breathe ? 0.4 : 1)
                    }
                    orb(size: 92, dim: false).scaleEffect(breathe ? 1.04 : 0.97)
                }
            } else {
                HStack(spacing: 22) {
                    ForEach(link.found.prefix(3)) { f in candidate(f) }
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.8), value: link.found.map(\.id))
            }
        }
    }

    private func candidate(_ f: OUILink.Found) -> some View {
        let connecting = link.phase == .connecting(f.id)
        let other = { () -> Bool in if case .connecting(let id) = link.phase { return id != f.id }; return false }()
        // closer OUIs read bigger: -40 dBm is in your hand, -90 is across the room
        let k = CGFloat(min(1, max(0, Double(f.rssi + 90) / 50)))
        return Button { if case .connecting = link.phase { return }; link.pair(f.id) } label: {
            VStack(spacing: 12) {
                orb(size: 64 + 34 * k, dim: false)
                    .scaleEffect(connecting ? (breathe ? 1.1 : 1.0) : 1)
                Text(f.name)
                    .font(.display(13))
                    .foregroundStyle(OrbPalette.paper)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(OrbPalette.ink, in: Capsule())
            }
            .frame(height: 170, alignment: .bottom)
        }
        .buttonStyle(.plain)
        .opacity(other ? 0.25 : 1)
        .transition(.scale(scale: 0.4).combined(with: .opacity))
        .accessibilityLabel("Pair with \(f.name)")
    }

    private func orb(size: CGFloat, dim: Bool) -> some View {
        Circle()
            .fill(OrbPalette.ink.opacity(dim ? 0.25 : 1))
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(dim ? 0 : 0.16), radius: 12, y: 10)
    }

    private var status: String {
        switch link.phase {
        case .idle: return ""
        case .unavailable(let m): return m
        case .searching: return link.found.isEmpty ? "Looking for your OUI. Its blue light breathes while it waits." : "Tap your OUI"
        case .connecting: return "Pairing"
        case .paired: return "Paired with \(link.pairedName ?? "OUI")"
        case .failed(let m): return m
        }
    }
}

// MARK: - Developer: a test friend on a second OUI

/// Name a pretend friend, give them a personality, and hand a second OUI to them.
/// Their orb then shows on Friends and moves in as the two boards come together.
struct DevFriendSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var link: OUILink { OUILink.shared }
    @State private var draft = OUILink.shared.devFriend ?? DevFriend()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Test friend").font(.display(17))
                HStack {
                    Spacer()
                    Button("Done") { save(); dismiss() }
                        .font(.app(15, .semibold)).foregroundStyle(OrbPalette.paper)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(OrbPalette.ink, in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    SoloOrb(soul: draft.soul).frame(width: 150, height: 150).frame(maxWidth: .infinity)

                    header("Name")
                    card {
                        TextField("Name", text: $draft.name)
                            .font(.app(16)).textContentType(.givenName).submitLabel(.done)
                            .frame(minHeight: 50).padding(.horizontal, 16)
                    }

                    header("Personality")
                    card {
                        VStack(spacing: 14) {
                            ForEach(Array(Catalog.axes.enumerated()), id: \.offset) { i, ax in
                                AxisBar(name: ax.name, color: ax.element.color, value: Binding(
                                    get: { i < draft.axes.count ? draft.axes[i] : 0.5 },
                                    set: { v in if i < draft.axes.count { draft.axes[i] = v } }))
                            }
                        }
                        .padding(16)
                    }

                    header("Their OUI")
                    card { deviceRows }
                }
                .padding(.horizontal, 20).padding(.bottom, 40)
            }
        }
        .foregroundStyle(OrbPalette.ink)
        .background(Color(red: 0.929, green: 0.929, blue: 0.922).ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .onAppear { link.devPhase = .idle; link.startSearch() }
        .onDisappear { save(); link.stopSearch() }
    }

    @ViewBuilder private var deviceRows: some View {
        if let f = link.devFriend, case .idle = link.devPhase {
            row(f.deviceName ?? "OUI", detail: signal)
            hairline
            Button { link.removeDevFriend(); draft = DevFriend() } label: {
                Text("Remove test friend").font(.app(16)).foregroundStyle(Element.ember.color)
                    .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).padding(.horizontal, 16).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            switch link.devPhase {
            case .working:
                row("Setting it up", detail: "")
            case .done:
                row("\(draft.name)'s OUI is ready", detail: "")
            case .failed(let m):
                Text(m).font(.app(15)).foregroundStyle(OrbPalette.muted).padding(16)
                hairline
                candidates
            case .idle:
                candidates
            }
        }
    }

    /// Other OUIs in range (not yours). Tap one to hand it to the test friend.
    @ViewBuilder private var candidates: some View {
        let others = link.found.filter { $0.name != link.pairedName }
        if others.isEmpty {
            row("Looking for a second OUI", detail: "")
        } else {
            ForEach(Array(others.prefix(4).enumerated()), id: \.element.id) { i, f in
                if i > 0 { hairline }
                Button { save(); link.provisionDevFriend(f.id, as: draft) } label: {
                    HStack {
                        Text(f.name).font(.app(16)).foregroundStyle(OrbPalette.ink)
                        Spacer()
                        Text("Use for \(draft.name)").font(.app(15, .semibold)).foregroundStyle(OrbPalette.paper)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(OrbPalette.ink, in: Capsule())
                    }
                    .frame(minHeight: 50).padding(.horizontal, 16).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var signal: String {
        guard let r = link.devRSSI, let s = link.devSeen, Date().timeIntervalSince(s) < 8 else { return "Out of range" }
        return r > -55 ? "Right beside you" : r > -70 ? "Close" : "In the room"
    }

    /// Keep the name and personality as they're edited; the token and device stay with the friend.
    private func save() {
        guard var f = link.devFriend else { return }
        f.name = draft.name; f.axes = draft.axes
        if f != link.devFriend { link.devFriend = f; link.onDevEdited?() }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.app(13, .semibold)).foregroundStyle(OrbPalette.muted)
            .padding(.leading, 4).padding(.top, 22).padding(.bottom, 8)
    }
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func row(_ t: String, detail: String) -> some View {
        HStack {
            Text(t).font(.app(16))
            Spacer()
            Text(detail).font(.app(15)).foregroundStyle(OrbPalette.muted)
        }
        .frame(minHeight: 50).padding(.horizontal, 16)
    }
    private var hairline: some View { Rectangle().fill(OrbPalette.hair).frame(height: 0.5).padding(.leading, 16) }
}

/// One side of a personality: a name and a colour bar you drag.
struct AxisBar: View {
    let name: String
    let color: Color
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.app(14, .medium))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(OrbPalette.ink.opacity(0.08))
                    Capsule().fill(color).frame(width: max(14, g.size.width * value))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    let nv = min(1, max(0, v.location.x / g.size.width))
                    if Int(nv * 10) != Int(value * 10) { Resonator.shared.tick() }
                    value = nv
                })
            }
            .frame(height: 14)
        }
        .accessibilityElement()
        .accessibilityLabel(name)
        .accessibilityValue("\(Int(value * 100)) percent")
        .accessibilityAdjustableAction { d in value = min(1, max(0, value + (d == .increment ? 0.1 : -0.1))) }
    }
}
