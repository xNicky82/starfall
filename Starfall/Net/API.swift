import Foundation
import Security

/// The Starfall server (server/ in the repo, hosted on Vercel). Every call is JSON over HTTPS.
enum API {
    /// Where the server lives. Set once in Info.plist (StarfallServer); `-server https://...` overrides it for testing.
    static var base: URL {
        let s = UserDefaults.standard.string(forKey: "server")
            ?? Bundle.main.object(forInfoDictionaryKey: "StarfallServer") as? String
            ?? "https://starfall-puce.vercel.app"
        return URL(string: s)!
    }

    struct Failure: LocalizedError { let status: Int; let message: String; var errorDescription: String? { message } }
    private struct Err: Decodable { let error: String }
    struct Empty: Decodable {}

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            // older profiles were saved with Swift's default date encoding: seconds since 2001
            if let n = try? c.decode(Double.self) { return Date(timeIntervalSinceReferenceDate: n) }
            let s = try c.decode(String.self)
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let v = f.date(from: s) { return v }
            f.formatOptions = [.withInternetDateTime]
            if let v = f.date(from: s) { return v }
            // Postgres style "2026-12-09 15:02:11.123+00"
            let p = DateFormatter()
            p.locale = Locale(identifier: "en_US_POSIX")
            for fmt in ["yyyy-MM-dd HH:mm:ss.SSSSSSXXXXX", "yyyy-MM-dd HH:mm:ss.SSSXXXXX", "yyyy-MM-dd HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss.SSSSSSX", "yyyy-MM-dd HH:mm:ssX"] {
                p.dateFormat = fmt
                if let v = p.date(from: s) { return v }
            }
            return Date()
        }
        return d
    }()

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()

    /// A call whose answer doesn't matter beyond succeeding.
    static func call(_ method: String, _ path: String, _ body: Encodable? = nil) async throws {
        _ = try await call(method, path, body, as: Empty.self)
    }

    @discardableResult
    static func call<T: Decodable>(_ method: String, _ path: String, _ body: Encodable? = nil, as: T.Type) async throws -> T {
        var req = URLRequest(url: base.appendingPathComponent("api").appendingPathComponent(path))
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        if let t = Keychain.token { req.setValue("Bearer \(t)", forHTTPHeaderField: "authorization") }
        if let body { req.httpBody = try encoder.encode(AnyEncodable(body)) }
        let (data, res) = try await URLSession.shared.data(for: req)
        let status = (res as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let msg = (try? decoder.decode(Err.self, from: data))?.error ?? "Couldn't reach Starfall. Check your connection."
            if status == 401 { await MainActor.run { Session.shared.lost() } }
            throw Failure(status: status, message: msg)
        }
        if T.self == Empty.self { return Empty() as! T }
        do { return try decoder.decode(T.self, from: data) }
        catch let e as DecodingError {
            // say where it broke, so a bad reply can be traced instead of "isn't in the correct format"
            let at: [CodingKey]
            switch e {
            case .typeMismatch(_, let c), .valueNotFound(_, let c), .keyNotFound(_, let c), .dataCorrupted(let c): at = c.codingPath
            @unknown default: at = []
            }
            let path = at.map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
            throw Failure(status: status, message: "Starfall sent back something this version can't read (\(path.isEmpty ? T.self == MeDTO.self ? "profile" : "reply" : path)). Update the app and try again.")
        }
    }
}

private struct AnyEncodable: Encodable {
    let v: Encodable
    init(_ v: Encodable) { self.v = v }
    func encode(to e: Encoder) throws { try v.encode(to: e) }
}

/// The session token lives in the Keychain, so it survives app updates but not a delete.
enum Keychain {
    private static let service = "com.xnicky82.starfall.session"
    static var token: String? {
        get {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(q as CFDictionary)
            guard let v = newValue else { return }
            var add = q
            add[kSecValueData as String] = Data(v.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

// MARK: - What the server sends

/// Someone else, as you're allowed to see them.
struct Person: Codable, Identifiable, Hashable {
    let id: UUID
    var username: String?
    var name: String
    var soul: Soul?
    var photo: String?
    /// "friends", "incoming", "outgoing" or nil
    var relation: String?
    /// Only from presence: "oui" or "location", and a rough band ("right here", "close"...)
    var via: String?
    var near: String?
    /// A friend's OUI token (hex), so your board and the app can tell their OUI from a stranger's.
    var oui: String?

    private enum K: String, CodingKey { case id, username, name, soul, photo, relation, via, near, oui }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(UUID.self, forKey: .id)
        username = try? c.decodeIfPresent(String.self, forKey: .username)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        soul = try? c.decodeIfPresent(Soul.self, forKey: .soul)
        photo = try? c.decodeIfPresent(String.self, forKey: .photo)
        relation = try? c.decodeIfPresent(String.self, forKey: .relation)
        via = try? c.decodeIfPresent(String.self, forKey: .via)
        near = try? c.decodeIfPresent(String.self, forKey: .near)
        oui = try? c.decodeIfPresent(String.self, forKey: .oui)
    }

    var isFriend: Bool { relation == "friends" }
    /// Their orb: their own soul, with the server's id and the name you're allowed to see.
    var asSoul: Soul {
        var s = soul ?? Soul(name: name)
        s.id = id
        s.name = shownName
        return s
    }
    /// Never a blank: their name, else the name on their orb, else their @username.
    var shownName: String {
        for n in [name, soul?.name ?? ""] where !n.trimmingCharacters(in: .whitespaces).isEmpty { return n }
        return username.map { "@\($0)" } ?? "Friend"
    }
}

struct MeDTO: Codable {
    let id: UUID; var username: String?; var name: String; var soul: Soul?; var photo: String?; var oui: String?
    private enum K: String, CodingKey { case id, username, name, soul, photo, oui }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        id = try c.decode(UUID.self, forKey: .id)
        username = try? c.decodeIfPresent(String.self, forKey: .username)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        // a profile saved by an older build must never stop you signing in or picking a username
        soul = try? c.decodeIfPresent(Soul.self, forKey: .soul)
        photo = try? c.decodeIfPresent(String.self, forKey: .photo)
        oui = try? c.decodeIfPresent(String.self, forKey: .oui)
    }
}

struct MessageDTO: Codable, Identifiable, Hashable { let id: UUID; let sender: UUID; let body: String; let at: Date }

struct ThreadDTO: Codable, Identifiable, Hashable {
    struct Last: Codable, Hashable { let sender: UUID; let body: String; let at: Date }
    let id: UUID
    var title: String?
    var updatedAt: Date
    var members: [Person]
    var readBy: [String: Date?]
    var last: Last?
    var unread: Bool
}
