import SwiftUI

/// Before the story: your number, then the code we text you. Signing back in brings your orb back.
struct SignInView: View {
    @Environment(Store.self) private var store
    var done: () -> Void

    private enum Step { case phone, code }
    @State private var step = Step.phone
    @State private var phone = ""
    @State private var code = ""
    @State private var busy = false
    @State private var error: String?
    @State private var sentAt = Date.distantPast
    @State private var breathe = false
    @FocusState private var focused: Bool

    // first launch: darkness, "Welcome to Starfall", the dark shrinks into the orb, the words retype themselves
    @AppStorage("introSeen") private var introSeen = false
    @State private var intro = !UserDefaults.standard.bool(forKey: "introSeen")
    @State private var dark: CGFloat = 1        // 1 = the whole screen, 0 = just the orb
    @State private var typed = "Welcome to Starfall"
    @State private var caret = false
    @State private var caretBlink = false
    @State private var introDone = false

    var body: some View {
        GeometryReader { geo in
        ZStack {
            OrbPalette.ground.ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer(minLength: 40)
                ZStack {
                    Circle().fill(OrbPalette.ink)
                        .frame(width: 118, height: 118)
                        .shadow(color: .black.opacity(0.2), radius: 22, y: 16)
                        .scaleEffect(breathe ? 1.04 : 0.97)
                        .scaleEffect(busy ? 0.9 : 1)
                        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: busy)
                        .opacity(intro && dark > 0 ? 0 : 1)
                    if intro {
                        Circle().fill(OrbPalette.ink)
                            .frame(width: 118, height: 118)
                            .scaleEffect(1 + dark * (hypot(geo.size.width, geo.size.height) * 2.4 / 118))
                            .allowsHitTesting(false)
                    }
                }
                .zIndex(0)
                HStack(spacing: 2) {
                    Text(intro ? typed : step == .phone ? (introDone ? "My number is..." : "What's your phone number?") : "Enter the code")
                    if caret { Rectangle().frame(width: 2, height: 28).opacity(caretBlink ? 0 : 1) }
                }
                .font(.display(28)).tracking(-0.3)
                .foregroundStyle(intro ? Color.white : OrbPalette.ink)
                .blendMode(intro ? .difference : .normal) // white on the dark, dark on the light, right where the edge passes
                .padding(.top, 44)
                .zIndex(1)
                field
                    .padding(.top, 26)
                    .opacity(intro ? 0 : 1)
                Text(error ?? " ")
                    .font(.app(14, .medium)).foregroundStyle(Element.ember.color)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320, minHeight: 40, alignment: .top)
                    .padding(.top, 12)
                    .opacity(intro ? 0 : 1)
                if step == .code {
                    HStack(spacing: 18) {
                        Button("Change number") { withAnimation { step = .phone; code = ""; error = nil } }
                        Button("Send again") { Task { await send() } }
                            .disabled(Date().timeIntervalSince(sentAt) < 20)
                    }
                    .font(.app(14, .semibold)).foregroundStyle(OrbPalette.muted)
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            if intro {
                Text("An Open Interactions Project")
                    .font(.app(12, .medium)).tracking(0.4)
                    .foregroundStyle(OrbPalette.paper.opacity(0.55))
                    .opacity(dark > 0.5 ? 1 : 0)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 26)
                    .allowsHitTesting(false)
            }
        }
        }
        .statusBarHidden(intro && dark > 0.5)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { breathe = true }
            if intro { Task { await playIntro() } }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true } }
        }
        .animation(.easeInOut(duration: 0.3), value: step)
    }

    @MainActor private func playIntro() async {
        func wait(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
        await wait(2.6)
        withAnimation(.timingCurve(0.7, 0, 0.25, 1, duration: 1.4)) { dark = 0 }
        await wait(2.0)
        caret = true
        Task { while caret { try? await Task.sleep(for: .milliseconds(500)); caretBlink.toggle() } }
        await wait(0.5)
        while !typed.isEmpty { typed.removeLast(); await wait(0.038) }
        await wait(0.28)
        for ch in "My number is..." { typed.append(ch); Resonator.shared.tick(); await wait(ch == "." ? 0.16 : 0.07) }
        await wait(0.5)
        caret = false; introDone = true; introSeen = true
        withAnimation(.easeInOut(duration: 0.45)) { intro = false }
        try? await Task.sleep(for: .seconds(0.3))
        focused = true
    }

    private var field: some View {
        HStack(spacing: 10) {
            Group {
                if step == .phone {
                    TextField("", text: $phone, prompt: Text("(416) 555-0100").foregroundStyle(OrbPalette.muted.opacity(0.6)))
                        .keyboardType(.numberPad).textContentType(.telephoneNumber)
                        .onChange(of: phone) { _, v in
                            let f = SignInView.format(v)
                            if f != v { phone = f }
                        }
                } else {
                    TextField("", text: $code, prompt: Text("6 digits").foregroundStyle(OrbPalette.muted.opacity(0.6)))
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        .onChange(of: code) { _, v in
                            code = String(v.filter(\.isNumber).prefix(6))
                            if code.count == 6 { Task { await verify() } }
                        }
                }
            }
            .font(.app(20, .semibold)).foregroundStyle(OrbPalette.ink)
            .focused($focused)
            .padding(.leading, 20)
            Button { Task { step == .phone ? await send() : await verify() } } label: {
                ZStack {
                    Circle().fill(OrbPalette.ink)
                    if busy { ProgressView().tint(OrbPalette.paper) }
                    else { Image(systemName: "arrow.right").font(.system(size: 17, weight: .semibold)).foregroundStyle(OrbPalette.paper) }
                }
                .frame(width: 46, height: 46)
            }
            .buttonStyle(.plain)
            .disabled(busy || !ready)
            .opacity(ready ? 1 : 0.35)
            .accessibilityLabel(step == .phone ? "Send code" : "Sign in")
        }
        .padding(5)
        .frame(maxWidth: 340)
        .background(Color.white.opacity(0.7), in: Capsule())
    }

    private var ready: Bool { step == .phone ? e164 != nil : code.count == 6 }
    /// Starfall is North America only for now: ten digits, always +1.
    private var e164: String? {
        let d = phone.filter(\.isNumber)
        return d.count == 10 ? "+1" + d : nil
    }
    /// "4165550100" becomes "(416) 555-0100" as you type. Autofill's "+1 416 555 0100" drops its 1.
    static func format(_ v: String) -> String {
        var d = v.filter(\.isNumber)
        if d.count == 11 && d.hasPrefix("1") { d = String(d.dropFirst()) }
        d = String(d.prefix(10))
        switch d.count {
        case 0: return ""
        case 1...3: return "(\(d)"
        case 4...6: return "(\(d.prefix(3))) \(d.dropFirst(3))"
        default: return "(\(d.prefix(3))) \(d.dropFirst(3).prefix(3))-\(d.dropFirst(6))"
        }
    }

    private func send() async {
        guard let p = e164 else { error = "That number needs its area code"; return }
        busy = true; error = nil
        do {
            try await Session.shared.start(phone: p)
            sentAt = Date()
            withAnimation { step = .code }
            Resonator.shared.play(.tick)
        } catch { self.error = error.localizedDescription }
        busy = false
    }

    private func verify() async {
        guard let p = e164, code.count == 6, !busy else { return }
        busy = true; error = nil
        do {
            let existing = try await Session.shared.verify(phone: p, code: code)
            Resonator.shared.play(.snap)
            if let m = existing, var soul = m.soul {
                // welcome back: your orb as you left it
                soul.id = m.id
                store.me = soul
                if let b64 = m.photo, let d = Data(base64Encoded: b64), let img = UIImage(data: d) {
                    store.setPhoto(original: img, crop: img, edit: PhotoEdit())
                }
                store.attuned = true
            } else {
                var s = store.me ?? Soul(name: "")
                if let id = Session.shared.userID { s.id = id }
                store.me = s
                store.attuned = false
            }
            done()
        } catch {
            self.error = error.localizedDescription
            code = ""
            Resonator.shared.play(.clash)
        }
        busy = false
    }
}

/// After the story: the @name friends find you by.
struct UsernameView: View {
    let name: String
    var done: () -> Void

    @State private var text = ""
    @State private var available: Bool?
    @State private var busy = false
    @State private var error: String?
    @State private var check: Task<Void, Never>?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            OrbPalette.ground.opacity(0.96).ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                Text("Pick a username").font(.display(28)).tracking(-0.3).foregroundStyle(OrbPalette.ink)
                HStack(spacing: 4) {
                    Text("@").font(.app(20, .semibold)).foregroundStyle(OrbPalette.muted).padding(.leading, 20)
                    TextField("", text: $text, prompt: Text("yourname").foregroundStyle(OrbPalette.muted.opacity(0.6)))
                        .font(.app(20, .semibold)).foregroundStyle(OrbPalette.ink)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused)
                        .onChange(of: text) { _, v in
                            let clean = String(v.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }.prefix(20))
                            if clean != v { text = clean }
                            look()
                        }
                        .onSubmit { Task { await save() } }
                    Circle().fill(available == true ? Element.grove.color : available == false ? Element.ember.color : .clear)
                        .frame(width: 9, height: 9).padding(.trailing, 4)
                    Button { Task { await save() } } label: {
                        ZStack {
                            Circle().fill(OrbPalette.ink)
                            if busy { ProgressView().tint(OrbPalette.paper) }
                            else { Image(systemName: "arrow.right").font(.system(size: 17, weight: .semibold)).foregroundStyle(OrbPalette.paper) }
                        }
                        .frame(width: 46, height: 46)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || available != true)
                    .opacity(available == true ? 1 : 0.35)
                    .accessibilityLabel("Use this username")
                }
                .padding(5)
                .frame(maxWidth: 340)
                .background(Color.white.opacity(0.7), in: Capsule())
                .padding(.top, 26)
                Text(error ?? (available == false ? "@\(text) is taken" : " "))
                    .font(.app(14, .medium)).foregroundStyle(Element.ember.color)
                    .frame(minHeight: 40, alignment: .top).padding(.top, 12)
                Spacer(); Spacer()
            }
            .padding(.horizontal, 24)
        }
        .onAppear {
            text = String(name.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(16))
            look()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focused = true }
        }
    }

    private func look() {
        available = nil; error = nil
        check?.cancel()
        let u = text
        guard u.count >= 3 else { return }
        check = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let ok = await Session.shared.usernameAvailable(u)
            if !Task.isCancelled && u == text { available = ok }
        }
    }

    private func save() async {
        guard available == true else { return }
        busy = true
        do {
            try await Session.shared.setUsername(text)
            Resonator.shared.play(.snap)
            done()
        } catch { self.error = error.localizedDescription }
        busy = false
    }
}
