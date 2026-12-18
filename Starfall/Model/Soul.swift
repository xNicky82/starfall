import SwiftUI

/// A soul is a fixed amount of light spent across interests and values,
/// plus a position on each trait polarity.
struct Soul: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    /// interest id → light spent (0…interestCeiling)
    var interests: [String: Double] = [:]
    /// interests that were pushed past their ceiling and became part of their root value
    var ascended: Set<String> = []
    /// value id → light spent directly (0…valueCeiling)
    var values: [String: Double] = [:]
    /// trait id → position, -1 (left pole) … +1 (right pole)
    var traits: [String: Double] = [:]
    var bornAt: Date = Date()
    /// interest id → the specific things you love inside it (Sport → Hockey). Optional so older saves still load.
    var picks: [String: [String]]?
    /// interest id → watch / play / both, when you have said so. Otherwise it is assumed from Observe ↔ Partake.
    var modes: [String: Engagement]?
    /// Age, sex, location, education. Optional so older saves still load.
    var basics: Basics?
    /// The five sides of you, one per colour, 0.15…1. When set, they replace the eleven spectrums.
    var axes: [String: Double]?
    /// The name as typed; `name` is the first name.
    var fullName: String?
}

struct Basics: Codable, Hashable {
    var age: Int?
    var sex: String?
    var location: String?
    /// Highest level (Bachelor's, Master's…).
    var education: String?
    /// What you're doing with your days right now.
    var status: Status?
    var job: String?
    var company: String?
    /// What you study or studied, and where.
    var program: String?
    var school: String?
    /// Where you are while travelling or on vacation.
    var place: String?

    enum Status: String, Codable, CaseIterable, Identifiable {
        case working, studying, travelling, vacationing
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
        var symbol: String {
            switch self {
            case .working: return "briefcase.fill"
            case .studying: return "graduationcap.fill"
            case .travelling: return "airplane"
            case .vacationing: return "sun.max.fill"
            }
        }
    }

    static let sexes = ["Woman", "Man", "Non-binary", "Prefer not to say"]
    static let educations = ["High school", "College", "Trade", "Bachelor's", "Master's", "Doctorate", "Self-taught"]

    static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
    private static func at(_ a: String?, _ b: String?) -> String? {
        switch (clean(a), clean(b)) {
        case let (x?, y?): return "\(x) at \(y)"
        case let (x?, nil): return x
        case let (nil, y?): return y
        default: return nil
        }
    }

    var isStudying: Bool { status == .studying }
    /// "Hardware engineer at Nordexa"
    var work: String? { Basics.at(job, company) }
    /// "Architecture at TMU"
    var study: String? { Basics.at(program, school) }
    /// "Studying Architecture at TMU" / "Studied Architecture at TMU"
    var educationLine: String? { study.map { (isStudying ? "Studying " : "Studied ") + $0 } }
    /// What you're up to now, as one line: "Studying Architecture at TMU", "Travelling in Lisbon".
    var now: String? {
        guard let status else { return nil }
        switch status {
        case .working: return work.map { "Working · \($0)" } ?? "Working"
        case .studying: return educationLine ?? "Studying"
        case .travelling, .vacationing:
            return Basics.clean(place).map { "\(status.title) in \($0)" } ?? status.title
        }
    }

    /// "27 · Toronto"
    var line: String {
        [age.map { String($0) }, Basics.clean(location)].compactMap { $0 }.joined(separator: " · ")
    }
}

extension Soul {
    /// "Theo, 29" when the age is known.
    var nameAndAge: String { basics?.age.map { "\(name), \($0)" } ?? name }
}

// MARK: - The Bank

extension Soul {
    /// Every soul gets the same amount of light. Loving one thing costs loving another.
    static let bank: Double = 100
    /// An interest cannot hold more than this. Pushing past it turns the interest into a value.
    static let interestCeiling: Double = 20
    static let valueCeiling: Double = 40
    /// Share of a (non-ascended) interest's light that quietly feeds its root value.
    static let undercurrent: Double = 0.25

    var spent: Double { interests.values.reduce(0, +) + values.values.reduce(0, +) }
    var remaining: Double { max(0, Soul.bank - spent) }

    func interestWeight(_ id: String) -> Double { interests[id] ?? 0 }
    func valueWeight(_ id: String) -> Double { values[id] ?? 0 }

    /// The most this interest could hold right now, given what's left in the bank.
    func interestLimit(_ id: String) -> Double { min(Soul.interestCeiling, interestWeight(id) + remaining) }
    func valueLimit(_ id: String) -> Double { min(Soul.valueCeiling, valueWeight(id) + remaining) }

    mutating func setInterest(_ id: String, _ w: Double) {
        guard !ascended.contains(id) else { return }
        interests[id] = max(0, min(w, interestLimit(id)))
    }
    mutating func setValue(_ id: String, _ w: Double) {
        values[id] = max(0, min(w, valueLimit(id)))
    }
    mutating func toggleInterest(_ id: String) {
        if interests[id] != nil {
            interests[id] = nil; ascended.remove(id)
            picks?[id] = nil; modes?[id] = nil
        } else {
            interests[id] = 6
        }
    }
    func canAscend(_ id: String) -> Bool { !ascended.contains(id) && interestWeight(id) >= Soul.interestCeiling - 0.01 }

    /// An interest loved at full strength stops being a hobby and becomes something you *are*.
    mutating func ascend(_ id: String) {
        guard interests[id] != nil else { return }
        interests[id] = Soul.interestCeiling
        ascended.insert(id)
    }
    mutating func descend(_ id: String) {
        ascended.remove(id)
        interests[id] = Soul.interestCeiling * 0.75
    }

    /// The light that flows into a value from interests rooted in it.
    func undercurrent(into valueID: String) -> Double {
        Catalog.interests(rootedIn: valueID).reduce(0) { acc, f in
            guard let w = interests[f.id] else { return acc }
            return acc + (ascended.contains(f.id) ? w : w * Soul.undercurrent)
        }
    }
    /// What a value actually weighs: what you gave it + what your interests feed it.
    func effectiveValue(_ id: String) -> Double { valueWeight(id) + undercurrent(into: id) }
    var effectiveValues: [String: Double] {
        Dictionary(uniqueKeysWithValues: Catalog.values.map { ($0.id, effectiveValue($0.id)) })
    }
    /// Interests that are still interests (not ascended).
    var activeInterests: [(Facet, Double)] {
        interests.compactMap { id, w in
            guard !ascended.contains(id), let f = Catalog.facet(id) else { return nil }
            return (f, w)
        }.sorted { $0.0.name < $1.0.name }
    }
    var topValues: [(Facet, Double)] {
        Catalog.values.map { ($0, effectiveValue($0.id)) }.filter { $0.1 > 0.5 }.sorted { $0.1 > $1.1 }
    }
    func trait(_ id: String) -> Double { traits[id] ?? 0 }

    // MARK: Specifics and engagement

    func specifics(_ id: String) -> [String] { picks?[id] ?? [] }
    mutating func toggleSpecific(_ id: String, _ name: String) {
        var p = picks ?? [:]
        var list = p[id] ?? []
        if let i = list.firstIndex(of: name) { list.remove(at: i) } else { list.append(name) }
        p[id] = list.isEmpty ? nil : list
        picks = p
    }
    /// Watch, play or both. Until you say otherwise it is assumed from where you sit on Observe ↔ Partake,
    /// so a full observer who loves Sport → Hockey is assumed to watch it.
    func engagement(_ id: String) -> (mode: Engagement, assumed: Bool) {
        if let m = modes?[id] { return (m, false) }
        let t = trait("stance")
        return (t < -0.33 ? .watch : t > 0.33 ? .play : .both, true)
    }
    mutating func setEngagement(_ id: String, _ m: Engagement?) {
        var d = modes ?? [:]
        d[id] = m
        modes = d
    }

    // MARK: Aura

    /// Your nature as colour: each spectrum's poles belong to energies, weighted by where you sit. Sums to 1.
    var nature: [Element: Double] {
        if let ax = axes, !ax.isEmpty {
            var e: [Element: Double] = [:]
            for el in Element.allCases { e[el] = max(Catalog.axisMin, ax[el.rawValue] ?? 0.5) }
            let total = e.values.reduce(0, +)
            return e.mapValues { $0 / total }
        }
        var e: [Element: Double] = [:]
        for p in Catalog.traits {
            let t = trait(p.id)
            e[p.leftEnergy, default: 0] += pow((1 - t) / 2, 2)
            e[p.rightEnergy, default: 0] += pow((1 + t) / 2, 2)
        }
        let total = e.values.reduce(0, +)
        guard total > 0 else { return [.tide: 1] }
        return e.mapValues { $0 / total }
    }
    /// Where your light goes: interests and values, by energy. Sums to 1, or empty when nothing is spent.
    var light: [Element: Double] {
        var e: [Element: Double] = [:]
        for (id, w) in interests where !ascended.contains(id) {
            if let f = Catalog.facet(id) { e[f.element, default: 0] += w * (1 - Soul.undercurrent) }
        }
        for (id, w) in effectiveValues { if let f = Catalog.facet(id) { e[f.element, default: 0] += w } }
        let total = e.values.reduce(0, +)
        guard total > 0 else { return [:] }
        return e.mapValues { $0 / total }
    }
    /// How much of each energy this soul shows (sums to 1).
    /// Nature picks the colours; your interests and how much you love them decide how strongly each takes hold.
    var elements: [Element: Double] {
        let n = nature, l = light
        var e: [Element: Double] = [:]
        for el in Element.allCases {
            let hold = l.isEmpty ? 1 : 0.3 + 0.7 * min(1, (l[el] ?? 0) * 2.5)
            e[el] = (n[el] ?? 0) * hold
        }
        let total = e.values.reduce(0, +)
        guard total > 0 else { return [.tide: 1] }
        return e.mapValues { $0 / total }
    }
    /// 0…1: how much light you spend on interests, so how far your colour bands can reach.
    var hold: Double { min(1, interests.values.reduce(0, +) / 60) }
    /// Dominant energies, strongest first.
    var aura: [(Element, Double)] { elements.sorted { $0.value > $1.value }.filter { $0.value > 0.04 } }
    var auraColors: [Color] {
        let a = aura.prefix(3).map { $0.0.color }
        return a.isEmpty ? [SF.blue] : a
    }
    /// The soul's dominant energy colour (blending all of them turns to mud).
    var hue: Color { aura.first?.0.color ?? SF.blue }
    var isAttuned: Bool { !interests.isEmpty && spent > 0 }
}


// A friend's soul may come from an older or newer build than yours. One unknown field (a new status, a mode
// this build hasn't heard of) used to fail the whole thing, and they showed up as a plain black orb.
extension Soul {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init(name: (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "")
        if let v = try? c.decodeIfPresent(UUID.self, forKey: .id) { id = v }
        interests = (try? c.decodeIfPresent([String: Double].self, forKey: .interests)) ?? [:]
        ascended = (try? c.decodeIfPresent(Set<String>.self, forKey: .ascended)) ?? []
        values = (try? c.decodeIfPresent([String: Double].self, forKey: .values)) ?? [:]
        traits = (try? c.decodeIfPresent([String: Double].self, forKey: .traits)) ?? [:]
        if let v = try? c.decodeIfPresent(Date.self, forKey: .bornAt) { bornAt = v }
        picks = try? c.decodeIfPresent([String: [String]].self, forKey: .picks)
        if let raw = try? c.decodeIfPresent([String: String].self, forKey: .modes) {
            modes = raw.compactMapValues(Engagement.init(rawValue:))
        }
        basics = try? c.decodeIfPresent(Basics.self, forKey: .basics)
        axes = try? c.decodeIfPresent([String: Double].self, forKey: .axes)
        fullName = try? c.decodeIfPresent(String.self, forKey: .fullName)
    }
}

extension Basics {
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        self.init()
        age = (try? c.decodeIfPresent(Int.self, forKey: .age)) ?? (try? c.decodeIfPresent(String.self, forKey: .age)).flatMap { $0.flatMap(Int.init) }
        sex = try? c.decodeIfPresent(String.self, forKey: .sex)
        location = try? c.decodeIfPresent(String.self, forKey: .location)
        education = try? c.decodeIfPresent(String.self, forKey: .education)
        status = (try? c.decodeIfPresent(String.self, forKey: .status)).flatMap { $0.flatMap(Status.init(rawValue:)) }
        job = try? c.decodeIfPresent(String.self, forKey: .job)
        company = try? c.decodeIfPresent(String.self, forKey: .company)
        program = try? c.decodeIfPresent(String.self, forKey: .program)
        school = try? c.decodeIfPresent(String.self, forKey: .school)
        place = try? c.decodeIfPresent(String.self, forKey: .place)
    }
}
