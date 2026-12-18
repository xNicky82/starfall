import Foundation
import Observation
import UIKit

/// You, signed in with your phone number. Holds the session and keeps your profile on the server in step.
@Observable
final class Session {
    static let shared = Session()

    private(set) var signedIn = Keychain.token != nil
    private(set) var userID: UUID? = UserDefaults.standard.string(forKey: "session.user").flatMap(UUID.init)
    var username: String? = UserDefaults.standard.string(forKey: "session.username") { didSet { UserDefaults.standard.set(username, forKey: "session.username") } }
    /// Screenshots and the simulator demo run without an account.
    var offline: Bool { UserDefaults.standard.string(forKey: "seedDemo") == "1" }

    @ObservationIgnored private var pendingSoul: Soul?
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    // MARK: Sign in

    func start(phone: String) async throws {
        try await API.call("POST", "auth/start", ["phone": phone])
    }

    private struct Verified: Decodable { let token: String; let me: MeDTO; let isNew: Bool }
    /// Returns your profile when this number already has one (signing back in on a new phone).
    @MainActor
    func verify(phone: String, code: String) async throws -> MeDTO? {
        let v = try await API.call("POST", "auth/verify", ["phone": phone, "code": code], as: Verified.self)
        Keychain.token = v.token
        userID = v.me.id
        UserDefaults.standard.set(v.me.id.uuidString, forKey: "session.user")
        username = v.me.username
        signedIn = true
        Social.shared.start()
        return v.isNew ? nil : v.me
    }

    /// The server said the session is gone (signed out elsewhere, account deleted).
    @MainActor func lost() {
        guard signedIn else { return }
        Keychain.token = nil
        signedIn = false
        Social.shared.stop()
    }

    @MainActor
    func signOut() async {
        try? await API.call("POST", "auth/signout")
        Keychain.token = nil
        signedIn = false
        username = nil
        Social.shared.stop()
    }

    /// Apple requires this: your account and everything on the server, gone.
    @MainActor
    func deleteAccount() async throws {
        try await API.call("DELETE", "me")
        Keychain.token = nil
        signedIn = false
        username = nil
        Social.shared.stop()
    }

    // MARK: Profile

    private struct Avail: Decodable { let username: String; let available: Bool }
    func usernameAvailable(_ u: String) async -> Bool? {
        (try? await API.call("GET", "usernames/\(u)", as: Avail.self))?.available
    }
    @MainActor
    func setUsername(_ u: String) async throws {
        // only success matters here: the server already holds the rest of your profile
        try await API.call("PUT", "me", ["username": u])
        username = u
    }

    /// This phone lost your profile (reinstall, a save that no longer loads): take it back from the server
    /// instead of starting blank.
    @MainActor func restore(into store: Store) async {
        guard signedIn, !offline, let m = try? await API.call("GET", "me", as: MeDTO.self),
              var soul = m.soul, !soul.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        soul.id = m.id
        store.me = soul
        if store.photo == nil, let b64 = m.photo, let d = Data(base64Encoded: b64), let img = UIImage(data: d) {
            store.setPhoto(original: img, crop: img, edit: PhotoEdit())
        }
        store.attuned = true
    }

    /// Your soul changed: send it a moment later, once the dragging stops.
    func soulChanged(_ s: Soul) {
        guard signedIn, !offline, !s.name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        pendingSoul = s
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled, let s = self.pendingSoul else { return }
            struct Up: Encodable { let name: String; let soul: Soul }
            _ = try? await API.call("PUT", "me", Up(name: s.name, soul: s))
        }
    }

    /// Your photo, small enough to travel (friends see it inside your orb).
    func photoChanged(_ img: UIImage?) {
        guard signedIn, !offline else { return }
        Task.detached {
            struct Up: Encodable { let photo: String? }
            let data = img.flatMap { Self.small($0).jpegData(compressionQuality: 0.7) }
            _ = try? await API.call("PUT", "me", Up(photo: data?.base64EncodedString()))
        }
    }
    private static func small(_ img: UIImage) -> UIImage {
        let side: CGFloat = 320
        let s = min(1, side / max(img.size.width, img.size.height))
        let size = CGSize(width: img.size.width * s, height: img.size.height * s)
        return UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
