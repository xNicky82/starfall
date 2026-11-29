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
