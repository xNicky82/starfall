import SwiftUI

// MARK: - Home: people around you appear as colour glows in the corners

/// Home, with a test friend's OUI around: a faint ring for how far they are, their name and distance
/// under their orb, and (until the compass has worked out which way) a nudge to turn slowly.
struct FinderMarks: View {
    let orbit: Orbit

    var body: some View {
        let _ = orbit.frame
        let f = OUILink.shared.finder
        if let d = orbit.devSoul, let you = orbit.engine.get(orbit.me.id), let o = orbit.engine.get(d.id) {
            let c = orbit.toScreen(you.x, you.y)
            let p = orbit.toScreen(o.x, o.y)
            let R = hypot(p.x - c.x, p.y - c.y)
            ZStack(alignment: .topLeading) {
                Circle()
                    .strokeBorder(OrbPalette.ink.opacity(f.live ? 0.14 : 0.06), style: StrokeStyle(lineWidth: 1, dash: [2, 5]))
                    .frame(width: R * 2, height: R * 2)
                    .position(c)
                Text(f.live ? "\(d.name) · \(Self.feet(f.feet))" : "\(d.name) · out of range")
                    .font(.app(13, .semibold)).foregroundStyle(OrbPalette.paper)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(OrbPalette.ink, in: Capsule())
                    .fixedSize()
                    .position(x: p.x, y: p.y + CGFloat(o.r * orbit.U * orbit.zoom) + 18)
                if f.live && f.bearing == nil {
                    Text(f.heading == nil ? "Walk around to find \(d.name)" : "Turn slowly to find \(d.name)")
                        .font(.app(14, .medium)).foregroundStyle(OrbPalette.muted)
                        .fixedSize()
                        .position(x: orbit.size.width / 2, y: orbit.barTop - 34)
                }
            }
            .allowsHitTesting(false)
            .animation(.easeInOut(duration: 0.3), value: f.bearing == nil)
        }
    }

    /// "Right here", "about 4 ft", "about 25 ft", "about 80 ft"
    static func feet(_ f: Double?) -> String {
        guard let f else { return "nearby" }
        if f < 1.5 { return "right here" }
        let n = f < 10 ? f.rounded() : f < 50 ? (f / 5).rounded() * 5 : (f / 10).rounded() * 10
        return "about \(Int(n)) ft"
    }
}

struct HomeGlows: View {
    let orbit: Orbit

    var body: some View {
        let _ = orbit.frame
        let ids = Array(orbit.homeQueue.prefix(4))
        ZStack(alignment: .topLeading) {
            FinderMarks(orbit: orbit)
            ForEach(Array(ids.enumerated()), id: \.element) { i, id in
                if let s = orbit.soul(id) {
                    let p = corner(i)
                    GlowSpot(name: s.name, distance: orbit.distance(s), color: orbit.dominant(s).color,
                             side: i % 2 == 0 ? 1 : -1, breathe: 1 + 0.05 * sin(orbit.time * 1.25 + Double(i) * 1.3))
                        .position(p)
                        .onTapGesture { orbit.pullIn(id, from: p) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                }
            }
        }
        .frame(width: orbit.size.width, height: orbit.size.height, alignment: .topLeading)
        .animation(.easeInOut(duration: 0.5), value: ids)
    }

    private func corner(_ i: Int) -> CGPoint {
        let w = orbit.size.width
        let top = orbit.insets.top + 64, bottom = orbit.barTop - 58
        switch i {
        case 0: return CGPoint(x: 26, y: top)
        case 1: return CGPoint(x: w - 26, y: top)
        case 2: return CGPoint(x: 26, y: bottom)
        default: return CGPoint(x: w - 26, y: bottom)
        }
    }
}

struct GlowSpot: View {
    let name: String
    let distance: String
    let color: Color
    /// +1 when the glow hugs the left edge, -1 for the right edge.
    let side: CGFloat
    let breathe: Double

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [color, color.opacity(0.55), color.opacity(0)],
                                     center: .center, startRadius: 0, endRadius: 85))
                .frame(width: 170, height: 170)
                .blur(radius: 14)
                .scaleEffect(breathe)
            VStack(spacing: 2) {
                Text(name).font(.display(13))
                Text(distance).font(.app(11.5, .medium)).foregroundStyle(OrbPalette.ink.opacity(0.6))
            }
            .foregroundStyle(OrbPalette.ink)
            .offset(x: side * 38)
        }
        .frame(width: 170, height: 170)
        .contentShape(Circle().inset(by: 30))
    }
}

// MARK: - Friends: zoomed out, everyone you know and how they overlap

struct FriendsLayer: View {
    let orbit: Orbit

    var body: some View {
        OrbitHeader(orbit: orbit, title: "Friends", subtitle: "") { EmptyView() }
    }
}

// MARK: - Inbox: orbs as avatars, clusters for groups

struct AvatarFrameKey: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private struct AvatarSlot: View {
    let key: String
    var body: some View {
        Color.clear.background(
            GeometryReader { g in
                Color.clear.preference(key: AvatarFrameKey.self, value: [key: g.frame(in: .global)])
            }
        )
    }
}

struct InboxLayer: View {
    let orbit: Orbit

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OrbitHeader(orbit: orbit, title: "Inbox", subtitle: "") { EmptyView() }
            Group {
                if let id = orbit.threadID, let t = orbit.thread(id) {
                    ThreadPane(orbit: orbit, thread: t)
                } else {
                    rows
                }
            }
            .padding(.horizontal, max(16, orbit.insets.leading))
            .padding(.top, 10)
        }
        .frame(width: orbit.size.width, height: orbit.size.height, alignment: .topLeading)
        .onPreferenceChange(AvatarFrameKey.self) { frames in
            orbit.avatarFrames = frames
            orbit.pinInbox()
        }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            row(orbit.notes, title: orbit.me.name.isEmpty ? "You" : orbit.me.name)
            ForEach(orbit.threads.prefix(5)) { t in row(t, title: t.title) }
        }
    }

    private func row(_ t: OrbThread, title: String) -> some View {
        VStack(spacing: 0) {
            Button { orbit.openThread(t.id) } label: {
                HStack(spacing: 12) {
                    AvatarSlot(key: t.id.uuidString).frame(width: 80, height: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.display(16)).foregroundStyle(OrbPalette.ink).lineLimit(1)
                        Text(preview(t))
                            .font(.app(14.5, t.unread ? .medium : .regular))
                            .foregroundStyle(t.unread ? OrbPalette.ink : OrbPalette.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 8) {
                        Text(t.time).font(.app(13)).foregroundStyle(OrbPalette.muted).monospacedDigit()
                        Circle().fill(t.unread ? Element.tide.color : .clear).frame(width: 9, height: 9)
                    }
                }
                .frame(minHeight: 78)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(OrbPalette.hair).frame(height: 0.5)
        }
    }

    private func preview(_ t: OrbThread) -> String {
        guard let m = t.msgs.last else { return "" }
        if m.from == nil { return t.members.isEmpty ? m.text : "You: " + m.text }
        if t.members.count > 1, let id = m.from, let s = orbit.soul(id) { return s.name + ": " + m.text }
        return m.text
    }
}

struct ThreadPane: View {
    let orbit: Orbit
    let thread: OrbThread
    @State private var draft = ""
    @FocusState private var focused: Bool
    @AppStorage("pref.receipts") private var receipts = true

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { orbit.closeThread() } label: {
                    Image(systemName: "chevron.left")
                        .font(.app(15, .semibold))
                        .frame(width: 36, height: 36)
                        .background(OrbPalette.ink.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to inbox")
                AvatarSlot(key: "header").frame(width: 66, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(thread.members.isEmpty ? (orbit.me.name.isEmpty ? "You" : orbit.me.name) : thread.title).font(.display(17))
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(OrbPalette.ink)
            .padding(.bottom, 10)
            Rectangle().fill(OrbPalette.hair).frame(height: 0.5)

            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 6) {
                        let lastMine = thread.msgs.lastIndex { $0.from == nil } ?? -1
                        ForEach(Array(thread.msgs.enumerated()), id: \.element.id) { i, m in
                            bubble(m, showName: m.from != nil && thread.members.count > 1 && (i == 0 || thread.msgs[i - 1].from != m.from),
                                   read: receipts && !thread.members.isEmpty && i == lastMine && i < thread.msgs.count - 1)
                                .id(m.id)
                        }
                    }
                    .padding(.vertical, 14)
                }
                .onAppear { if let last = thread.msgs.last?.id { proxy.scrollTo(last, anchor: .bottom) } }
                .onChange(of: thread.msgs.count) { _, _ in
                    if let last = thread.msgs.last?.id { withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(last, anchor: .bottom) } }
                }
            }

            HStack(spacing: 8) {
                TextField("Message", text: $draft)
                    .font(.app(16))
                    .focused($focused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .glassCapsule()
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.app(16, .bold))
                        .foregroundStyle(OrbPalette.paper)
                        .frame(width: 44, height: 44)
                        .background(OrbPalette.ink, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Send")
            }
            .padding(.top, 6)
            .padding(.bottom, bottomSpace)
        }
    }

    private var subtitle: String {
        if thread.members.count > 1 { return thread.members.compactMap { orbit.soul($0)?.name }.joined(separator: ", ") }
        guard let id = thread.members.first, let s = orbit.soul(id) else { return "" }
        return "\(orbit.pct(s))% resonance"
    }
    private var bottomSpace: CGFloat {
        let bar = orbit.size.height - orbit.barTop + 10
        return max(bar, orbit.keyboard + 8)
    }
    private func send() {
        orbit.send(draft)
        draft = ""
    }

    @ViewBuilder private func bubble(_ m: OrbMessage, showName: Bool, read: Bool) -> some View {
        let mine = m.from == nil
        HStack {
            if mine { Spacer(minLength: 60) }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                if showName, let id = m.from, let s = orbit.soul(id) {
                    Text(s.name).font(.app(12, .medium)).foregroundStyle(OrbPalette.muted).padding(.leading, 12)
                }
                Text(m.text)
                    .font(.app(15.5))
                    .foregroundStyle(mine ? OrbPalette.paper : OrbPalette.ink)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(mine ? OrbPalette.ink : Color.white.opacity(0.72),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                if read {
                    Text("Read").font(.app(12, .medium)).foregroundStyle(OrbPalette.muted)
                        .padding(.trailing, 12)
                }
            }
            if !mine { Spacer(minLength: 60) }
        }
    }
}
