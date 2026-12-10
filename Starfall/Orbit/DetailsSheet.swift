import SwiftUI
import PhotosUI

/// Photo (choose, crop, edit), name, and Start over. Everything else is filled in on the profile itself.
/// Settings: your photo and name, a few switches, and the two ways back to the start.
/// Built from the same pieces as the rest of the app (ground, white cards, ink), never a stock Form.
struct DetailsSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var pick: PhotosPickerItem?
    @State private var cropping: CropJob?
    @State private var editing: EditJob?
    @State private var confirmReset = false
    var pickOnAppear = false
    var onPlayOnboarding: (() -> Void)?
    @State private var picking = false
    @State private var pairingOUI = false
    @State private var devFriend = false
    @State private var confirmDelete = false
    @State private var confirmForget = false
    @AppStorage("pref.haptics") private var haptics = true
    @AppStorage("pref.neverMet") private var neverMet = true
    @AppStorage("pref.receipts") private var receipts = true

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Settings").font(.display(17))
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.app(15, .semibold))
                        .foregroundStyle(OrbPalette.paper)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(OrbPalette.ink, in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    photoBlock
                        .frame(maxWidth: .infinity)
                        .padding(.top, 8).padding(.bottom, 6)

                    header("You")
                    card {
                        HStack {
                            Text("Name").font(.app(16))
                            Spacer(minLength: 16)
                            TextField("Your name", text: bind(\.name, ""))
                                .font(.app(16)).multilineTextAlignment(.trailing)
                                .textContentType(.name).submitLabel(.done)
                        }
                        .settingsRow()
                    }

                    header("OUI")
                    ouiCard

                    header("General")
                    card { toggle("Haptics", $haptics) }

                    header("Friends")
                    card { toggle("Suggest friends who have never met", $neverMet) }

                    header("Inbox")
                    card { toggle("Read receipts", $receipts) }

                    header("Story")
                    card {
                        Button { play() } label: {
                            HStack {
                                Text("Play onboarding").font(.app(16)).foregroundStyle(OrbPalette.ink)
                                Spacer()
                                ZStack {
                                    Circle().fill(OrbPalette.ink)
                                    Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(OrbPalette.paper).offset(x: 1)
                                }
                                .frame(width: 30, height: 30)
                            }
                            .settingsRow()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if !Session.shared.offline {
                        header("Account")
                        card {
                            HStack {
                                Text("Username").font(.app(16))
                                Spacer()
                                Text(Session.shared.username.map { "@\($0)" } ?? "Not set").font(.app(15)).foregroundStyle(OrbPalette.muted)
                            }
                            .settingsRow()
                            hairline
                            HStack {
                                Text("Version").font(.app(16))
                                Spacer()
                                Text("\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))")
                                    .font(.app(15)).foregroundStyle(OrbPalette.muted)
                            }
                            .settingsRow()
                            hairline
                            Button { Task { await Session.shared.signOut(); dismiss(); store.reset() } } label: {
                                Text("Sign out").font(.app(16)).foregroundStyle(OrbPalette.ink)
                                    .frame(maxWidth: .infinity, alignment: .leading).settingsRow().contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            hairline
                            Button { confirmDelete = true } label: {
                                Text("Delete account").font(.app(16)).foregroundStyle(Element.ember.color)
                                    .frame(maxWidth: .infinity, alignment: .leading).settingsRow().contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        .confirmationDialog("Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
                            Button("Delete my account", role: .destructive) {
                                Task { try? await Session.shared.deleteAccount(); dismiss(); store.reset() }
                            }
                        } message: {
                            Text("Your profile, friends and messages are removed from Starfall for good.")
                        }
                    }

                    header("Developer")
                    card {
                        Button { devFriend = true } label: {
                            HStack {
                                Text("Test friend OUI").font(.app(16)).foregroundStyle(OrbPalette.ink)
                                Spacer()
                                Text(OUILink.shared.devFriend?.name ?? "Off").font(.app(15)).foregroundStyle(OrbPalette.muted)
                            }
                            .settingsRow()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    card {
                        Button { confirmReset = true } label: {
                            Text("Start over").font(.app(16, .medium)).foregroundStyle(Element.ember.color)
                                .frame(maxWidth: .infinity).settingsRow()
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 28)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .foregroundStyle(OrbPalette.ink)
        .tint(OrbPalette.ink)
        .background(Color(red: 0.929, green: 0.929, blue: 0.922).ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .confirmationDialog("Start over?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Erase me and start over", role: .destructive) {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { store.reset() }
            }
        } message: {
            Text("Your nature, interests, values, bonds and photo are erased.")
        }
        .sheet(isPresented: $pairingOUI) { OUIPairSheet() }
        .sheet(isPresented: $devFriend) { DevFriendSheet() }
        .photosPicker(isPresented: $picking, selection: $pick, matching: .images)
        .onAppear { if pickOnAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { picking = true } } }
        .onChange(of: pick) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    cropping = CropJob(image: img, isNew: true)
                }
                pick = nil
            }
        }
        .fullScreenCover(item: $cropping) { job in
            PhotoCropView(image: job.image) { cropped in
                // A new photo starts with fresh edits; re-cropping keeps the ones you made.
                let edit = job.isNew ? PhotoEdit() : store.photoEdit
                store.setPhoto(original: job.isNew ? job.image : nil, crop: cropped, edit: edit)
                cropping = nil
                if job.isNew { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editing = EditJob(base: cropped) } }
            } onCancel: { cropping = nil }
        }
        .fullScreenCover(item: $editing) { job in
            PhotoEditView(base: job.base, start: store.photoEdit) { edit in
                store.setPhoto(original: nil, crop: job.base, edit: edit)
                editing = nil
            } onCancel: { editing = nil }
        }
    }

    /// Your orb with your photo in it, and what you can do to the photo.
    private var photoBlock: some View {
        VStack(spacing: 14) {
            Button { picking = true } label: {
                Group {
                    if let me = store.me { SoloOrb(soul: me, photo: store.photo) } else { Color.clear }
                }
                .frame(width: 150, height: 150)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.photo == nil ? "Add a photo" : "Replace photo")
            HStack(spacing: 8) {
                Button { picking = true } label: { pill(store.photo == nil ? "Add photo" : "Replace") }
                if let original = store.photoOriginal {
                    Button { cropping = CropJob(image: original, isNew: false) } label: { pill("Crop") }
                }
                if let crop = store.photoCrop {
                    Button { editing = EditJob(base: crop) } label: { pill("Edit") }
                }
                if store.photo != nil {
                    Button { store.removePhoto() } label: { pill("Remove") }
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// Pair with OUI, or your OUI once it's yours.
    @ViewBuilder private var ouiCard: some View {
        let link = OUILink.shared
        if link.isPaired {
            card {
                HStack {
                    Text(link.pairedName ?? "OUI").font(.app(16))
                    Spacer()
                    Text(link.connected ? "Connected" : "Looking for it").font(.app(15)).foregroundStyle(OrbPalette.muted)
                }
                .settingsRow()
                hairline
                TimelineView(.periodic(from: .now, by: 5)) { _ in
                    HStack {
                        Text("OUIs nearby").font(.app(16))
                        Spacer()
                        Text("\(link.nearbyNow.count)").font(.app(15)).monospacedDigit().foregroundStyle(OrbPalette.muted)
                    }
                    .settingsRow()
                }
                hairline
                Button { confirmForget = true } label: {
                    Text("Forget OUI").font(.app(16)).foregroundStyle(Element.ember.color)
                        .frame(maxWidth: .infinity, alignment: .leading).settingsRow().contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .confirmationDialog("Forget \(link.pairedName ?? "OUI")?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget OUI", role: .destructive) { link.forget() }
            }
        } else {
            card {
                Button { pairingOUI = true } label: {
                    HStack {
                        Text("Pair with OUI").font(.app(16)).foregroundStyle(OrbPalette.ink)
                        Spacer()
                        Circle().fill(OrbPalette.ink).frame(width: 18, height: 18)
                            .overlay(Circle().fill(OrbPalette.paper).frame(width: 5, height: 5))
                    }
                    .settingsRow()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
    private var hairline: some View { Rectangle().fill(OrbPalette.hair).frame(height: 0.5).padding(.leading, 16) }

    private func play() {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            store.attuned = false
            onPlayOnboarding?()
        }
    }

    private func header(_ t: String) -> some View {
        Text(t).font(.app(13, .semibold)).foregroundStyle(OrbPalette.muted)
            .padding(.leading, 4).padding(.top, 22).padding(.bottom, 8)
    }
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func toggle(_ t: String, _ v: Binding<Bool>) -> some View {
        Toggle(isOn: v) { Text(t).font(.app(16)) }
            .onChange(of: v.wrappedValue) { _, _ in Resonator.shared.play(.tick) }
            .settingsRow()
    }
    private func pill(_ t: String) -> some View {
        Text(t).font(.app(14, .semibold)).foregroundStyle(OrbPalette.ink)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Color.white.opacity(0.7), in: Capsule())
    }

    private func bind(_ kp: WritableKeyPath<Soul, String>, _ fallback: String) -> Binding<String> {
        Binding(get: { store.me?[keyPath: kp] ?? fallback },
                set: { v in if var me = store.me { me[keyPath: kp] = v; store.me = me } })
    }
}

private extension View {
    func settingsRow() -> some View {
        frame(minHeight: 50).padding(.horizontal, 16).padding(.vertical, 4)
    }
}

struct CropJob: Identifiable { let id = UUID(); let image: UIImage; let isNew: Bool }
struct EditJob: Identifiable { let id = UUID(); let base: UIImage }

// MARK: - Crop: drag and pinch inside a circle

struct PhotoCropView: View {
    let image: UIImage
    let onDone: (UIImage) -> Void
    let onCancel: () -> Void

    @State private var zoom: CGFloat = 1
    @State private var lastZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        GeometryReader { g in
            let side = min(g.size.width - 40, 380)
            let w = max(1, image.size.width), h = max(1, image.size.height)
            let base = max(side / w, side / h)
            let dw = w * base * zoom, dh = h * base * zoom
            VStack(spacing: 0) {
                HStack {
                    Button("Cancel", action: onCancel)
                    Spacer()
                    Text("Move and scale").font(.app(16, .semibold))
                    Spacer()
                    Button("Done") { onDone(PhotoLab.crop(image, side: side, zoom: zoom, offset: offset)) }
                        .font(.app(16, .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20).padding(.top, 12)
                Spacer()
                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: dw, height: dh)
                        .offset(offset)
                    Rectangle()
                        .fill(Color.black.opacity(0.55))
                        .mask(ZStack { Rectangle(); Circle().blendMode(.destinationOut) }.compositingGroup())
                        .allowsHitTesting(false)
                    Circle().strokeBorder(.white.opacity(0.8), lineWidth: 1).allowsHitTesting(false)
                }
                .frame(width: side, height: side)
                .clipped()
                .contentShape(Rectangle())
                .gesture(
                    SimultaneousGesture(
                        DragGesture()
                            .onChanged { v in
                                offset = clamp(CGSize(width: lastOffset.width + v.translation.width,
                                                      height: lastOffset.height + v.translation.height), dw: dw, dh: dh, side: side)
                            }
                            .onEnded { _ in lastOffset = offset },
                        MagnifyGesture()
                            .onChanged { v in
                                zoom = min(5, max(1, lastZoom * v.magnification))
                                offset = clamp(offset, dw: w * base * zoom, dh: h * base * zoom, side: side)
                            }
                            .onEnded { _ in lastZoom = zoom; lastOffset = offset }
                    )
                )
                Spacer()
                Text("Pinch to zoom, drag to frame your face.").font(.app(14)).foregroundStyle(.white.opacity(0.6))
                    .padding(.bottom, 30)
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .background(Color.black.ignoresSafeArea())
    }

    private func clamp(_ o: CGSize, dw: CGFloat, dh: CGFloat, side: CGFloat) -> CGSize {
        let mx = max(0, (dw - side) / 2), my = max(0, (dh - side) / 2)
        return CGSize(width: min(mx, max(-mx, o.width)), height: min(my, max(-my, o.height)))
    }
}

// MARK: - Edit: looks and adjustments

struct PhotoEditView: View {
    let base: UIImage
    let onDone: (PhotoEdit) -> Void
    let onCancel: () -> Void

    @State private var edit: PhotoEdit
    @State private var preview: UIImage?
    @State private var small: UIImage
    @State private var thumbs: [PhotoEdit.Look: UIImage] = [:]

    init(base: UIImage, start: PhotoEdit, onDone: @escaping (PhotoEdit) -> Void, onCancel: @escaping () -> Void) {
        self.base = base; self.onDone = onDone; self.onCancel = onCancel
        _edit = State(initialValue: start)
        _small = State(initialValue: PhotoLab.downscaled(base, to: 640))
    }

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Text("Edit").font(.app(16, .semibold))
                Spacer()
                Button("Done") { onDone(edit) }.font(.app(16, .semibold))
            }
            .padding(.horizontal, 20).padding(.top, 12)

            Image(uiImage: preview ?? small)
                .resizable().scaledToFill()
                .frame(width: 240, height: 240)
                .clipShape(Circle())
                .padding(.top, 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(PhotoEdit.Look.allCases) { look in
                        Button { edit.look = look } label: {
                            VStack(spacing: 6) {
                                Image(uiImage: thumbs[look] ?? small)
                                    .resizable().scaledToFill()
                                    .frame(width: 62, height: 62)
                                    .clipShape(Circle())
                                    .overlay(Circle().strokeBorder(OrbPalette.ink, lineWidth: edit.look == look ? 2.5 : 0).padding(-4))
                                Text(look.title).font(.system(size: 12, weight: edit.look == look ? .semibold : .regular))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 4)
            }

            VStack(spacing: 14) {
                adjust("Brightness", $edit.brightness, -0.3...0.3)
                adjust("Contrast", $edit.contrast, 0.6...1.6)
                adjust("Saturation", $edit.saturation, 0...2)
                adjust("Warmth", $edit.warmth, -1...1)
            }
            .padding(.horizontal, 24)

            Button("Reset") { edit = PhotoEdit() }.font(.app(14, .semibold))
            Spacer(minLength: 0)
        }
        .foregroundStyle(OrbPalette.ink)
        .tint(OrbPalette.ink)
        .background(OrbPalette.ground.ignoresSafeArea())
        .onAppear {
            render()
            let t = PhotoLab.downscaled(base, to: 160)
            var out: [PhotoEdit.Look: UIImage] = [:]
            for l in PhotoEdit.Look.allCases { var e = PhotoEdit(); e.look = l; out[l] = PhotoLab.apply(e, to: t) }
            thumbs = out
        }
        .onChange(of: edit) { _, _ in render() }
    }

    private func render() { preview = PhotoLab.apply(edit, to: small) }

    private func adjust(_ title: String, _ v: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.app(14, .medium))
            Slider(value: v, in: range)
        }
    }
}
