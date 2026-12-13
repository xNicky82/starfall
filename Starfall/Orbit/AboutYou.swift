import SwiftUI

/// The things people actually want to know first: name, age, what you're doing, where you study or studied, where you live.
/// Everything empty shows as a blank that asks to be filled, and every blank opens its own small editor.
enum Fact: String, Identifiable {
    case age, location, education, work, place, sex
    var id: String { rawValue }
}

// MARK: - Profile hero (light, editable)

struct ProfileHero: View {
    @Binding var soul: Soul
    let stats: [(Int, String)]
    @State private var editing: Fact? = UserDefaults.standard.string(forKey: "editFact").flatMap(Fact.init) // screenshot hook

    private var b: Basics { soul.basics ?? Basics() }

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(soul.name.isEmpty ? "You" : soul.name)
                        .font(.display(32)).tracking(-0.3)
                    if let age = b.age {
                        Button { editing = .age } label: {
                            Text(", \(age)").font(.app(32, .regular)).tracking(-0.7)
                                .foregroundStyle(OrbPalette.ink.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Blank(placeholder: "age", size: 15) { editing = .age }
                            .padding(.leading, 10)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 9 }
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.6)

                nowSentence
                    .animation(.spring(response: 0.35, dampingFraction: 0.85), value: b.status)

                StatusToggle(selection: Binding(get: { b.status }, set: { s in update { $0.status = s } }))
            }
            .frame(maxWidth: .infinity)

            HStack(spacing: 0) {
                ForEach(Array(stats.enumerated()), id: \.offset) { i, s in
                    VStack(spacing: 1) {
                        Text("\(s.0)").font(.app(18, .semibold)).monospacedDigit()
                        Text(s.1).font(.app(12.5)).foregroundStyle(OrbPalette.muted)
                    }
                    .frame(maxWidth: .infinity)
                    if i < stats.count - 1 { Rectangle().fill(OrbPalette.hair).frame(width: 1, height: 26) }
                }
            }

            VStack(spacing: 0) {
                FactRow(symbol: "mappin", label: "Lives in", value: Basics.clean(b.location),
                        placeholder: "Your city") { editing = .location }
                divider
                FactRow(symbol: "graduationcap", label: b.isStudying ? "Studying" : "Studied",
                        value: b.study, detail: Basics.clean(b.education),
                        placeholder: "Where did you study?") { editing = .education }
                divider
                FactRow(symbol: "briefcase", label: "Work", value: b.work,
                        placeholder: "What do you do?") { editing = .work }
                divider
                FactRow(symbol: "person", label: "Sex", value: Basics.clean(b.sex),
                        placeholder: "Add") { editing = .sex }
            }
            .background(Color.white.opacity(0.5), in: RoundedRectangle(cornerRadius: 20, style: .continuous))

        }
        .sheet(item: $editing) { f in
            FactEditor(fact: f, soul: $soul)
                .presentationDetents([.height(FactEditor.height(f))])
                .presentationDragIndicator(.visible)
                .presentationBackground(OrbPalette.ground)
                .presentationCornerRadius(30)
        }
    }

    /// The fill-in-the-blank line under your name: "[what you do] at [where]".
    @ViewBuilder private var nowSentence: some View {
        switch b.status {
        case .working:
            sentence(Basics.clean(b.job), "what you do", Basics.clean(b.company), "where") { editing = .work }
        case .studying:
            sentence(Basics.clean(b.program), "what you study", Basics.clean(b.school), "where") { editing = .education }
        case .travelling, .vacationing:
            HStack(spacing: 8) {
                Text("in").foregroundStyle(OrbPalette.muted)
                slot(Basics.clean(b.place), "where") { editing = .place }
            }
            .font(.app(17))
            .transition(.opacity)
        case nil:
            EmptyView()
        }
    }

    private func sentence(_ a: String?, _ pa: String, _ c: String?, _ pc: String, action: @escaping () -> Void) -> some View {
        let at = Text("at").foregroundStyle(OrbPalette.muted)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { slot(a, pa, action: action); at; slot(c, pc, action: action) }
            VStack(spacing: 4) { slot(a, pa, action: action); HStack(spacing: 8) { at; slot(c, pc, action: action) } }
        }
        .font(.app(17))
        .multilineTextAlignment(.center)
        .transition(.opacity)
    }

    @ViewBuilder private func slot(_ v: String?, _ placeholder: String, action: @escaping () -> Void) -> some View {
        if let v {
            Button(action: action) {
                Text(v).font(.app(17, .semibold)).foregroundStyle(OrbPalette.ink).padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        } else {
            Blank(placeholder: placeholder, size: 15, action: action)
        }
    }

    private var divider: some View { Rectangle().fill(OrbPalette.hair).frame(height: 1).padding(.leading, 52) }

    private func update(_ f: (inout Basics) -> Void) {
        var x = soul.basics ?? Basics()
        f(&x)
        soul.basics = x
    }
}

/// An unfilled slot: a dashed capsule with a soft prompt and a plus.
struct Blank: View {
    let placeholder: String
    var size: CGFloat = 15
    let action: () -> Void
    @State private var breathe = false

    var body: some View {
        Button(action: { Resonator.shared.play(.tick); action() }) {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.system(size: size * 0.7, weight: .bold))
                Text(placeholder).font(.system(size: size, weight: .medium))
            }
            .foregroundStyle(Element.tide.color)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Element.tide.color.opacity(breathe ? 0.10 : 0.05), in: Capsule())
            .overlay(Capsule().strokeBorder(Element.tide.color.opacity(0.55), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3.5])))
        }
        .buttonStyle(.plain)
        .onAppear { withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) { breathe = true } }
    }
}

/// One line of the About card.
struct FactRow: View {
    let symbol: String
    let label: String
    let value: String?
    var detail: String? = nil
    let placeholder: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.app(15, .medium))
                    .foregroundStyle(OrbPalette.ink.opacity(0.75))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.app(12.5, .medium)).foregroundStyle(OrbPalette.muted)
                    if let value {
                        Text(value).font(.app(16, .semibold)).foregroundStyle(OrbPalette.ink)
                            .lineLimit(2).multilineTextAlignment(.leading)
                        if let detail { Text(detail).font(.app(13)).foregroundStyle(OrbPalette.muted) }
                    } else {
                        HStack(spacing: 6) {
                            Text(placeholder).font(.app(16, .medium))
                            Image(systemName: "plus.circle.fill").font(.system(size: 14))
                        }
                        .foregroundStyle(Element.tide.color)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Status: a capsule that slides between four ways of spending your days

struct StatusToggle: View {
    @Binding var selection: Basics.Status?
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Basics.Status.allCases) { s in
                let on = selection == s
                Button {
                    Resonator.shared.play(on ? .tick : .snap)
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selection = on ? nil : s }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: s.symbol).font(.system(size: 11, weight: .semibold))
                        if on { Text(s.title).font(.app(13.5, .semibold)).fixedSize() }
                    }
                    .foregroundStyle(on ? OrbPalette.paper : OrbPalette.ink.opacity(0.6))
                    .padding(.horizontal, on ? 14 : 12).frame(height: 34)
                    .background {
                        if on { Capsule().fill(OrbPalette.ink).matchedGeometryEffect(id: "status", in: ns) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.55), in: Capsule())
        .overlay(alignment: .center) {
            if selection == nil {
                // Nudge: an empty status is a blank too.
                Capsule().strokeBorder(Element.tide.color.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [3, 3.5]))
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Editors: one question at a time

struct FactEditor: View {
    let fact: Fact
    @Binding var soul: Soul
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus: Int?

    private var b: Basics { soul.basics ?? Basics() }
    static let cities = ["Toronto", "Montréal", "Vancouver", "New York", "London", "Lisbon", "Berlin", "Mexico City"]

    var body: some View {
        // Done sits up top beside the question, so the keyboard can never cover it; everything hugs the top
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                Text(question).font(.display(26)).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                Button { dismiss() } label: {
                    Text("Done").font(.app(15, .semibold)).foregroundStyle(OrbPalette.paper)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(OrbPalette.ink, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 26)
            fields
            Spacer(minLength: 0)
        }
        .foregroundStyle(OrbPalette.ink)
        .tint(OrbPalette.ink)
        .padding(.horizontal, 22).padding(.bottom, 14)
        .onAppear {
            if fact != .age && fact != .sex { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focus = 0 } }
            if fact == .age && b.age == nil { update { $0.age = 25 } }
        }
    }

    /// Tall enough for the question, the fields and their pills, and no more; the keyboard adds its own height.
    static func height(_ f: Fact) -> CGFloat {
        switch f {
        case .age: return 330
        case .sex: return 260
        case .location, .place: return 290
        case .work: return 240
        case .education: return 400
        }
    }

    private var question: String {
        switch fact {
        case .age: return "How old are you?"
        case .location: return "Where do you live?"
        case .education: return b.isStudying ? "What are you studying?" : "Where did you study?"
        case .work: return "What do you do?"
        case .place: return b.status == .vacationing ? "Where are you vacationing?" : "Where are you travelling?"
        case .sex: return "Sex"
        }
    }

    @ViewBuilder private var fields: some View {
        switch fact {
        case .age:
            AgeDial(age: Binding(get: { b.age ?? 25 }, set: { v in update { $0.age = v } }))
        case .sex:
            FlowLayout(spacing: 8) {
                ForEach(Basics.sexes, id: \.self) { s in
                    pill(s, on: b.sex == s) { update { $0.sex = $0.sex == s ? nil : s } }
                }
            }
        case .location:
            field("City", text(\.location), 0)
            suggestions(Self.cities) { c in update { $0.location = c } }
        case .place:
            field("City or country", text(\.place), 0)
            suggestions(Self.cities) { c in update { $0.place = c } }
        case .education:
            field("What you study or studied", text(\.program), 0)
            field("School or university", text(\.school), 1)
            Toggle(isOn: Binding(get: { b.isStudying },
                                 set: { on in update { $0.status = on ? .studying : ($0.status == .studying ? nil : $0.status) } })) {
                Text("I'm studying here now").font(.app(16, .medium))
            }
            .padding(.top, 2)
            FlowLayout(spacing: 8) {
                ForEach(Basics.educations, id: \.self) { e in
                    pill(e, on: b.education == e) { update { $0.education = $0.education == e ? nil : e } }
                }
            }
        case .work:
            field("Your role", text(\.job), 0)
            field("Company or place", text(\.company), 1)
        }
    }

    private func field(_ prompt: String, _ t: Binding<String>, _ i: Int) -> some View {
        TextField("", text: t, prompt: Text(prompt).foregroundStyle(OrbPalette.muted.opacity(0.7)))
            .font(.app(18, .medium))
            .textInputAutocapitalization(.words)
            .submitLabel(.next)
            .focused($focus, equals: i)
            .onSubmit { focus = i == 0 && (fact == .education || fact == .work) ? 1 : nil }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func suggestions(_ xs: [String], _ pick: @escaping (String) -> Void) -> some View {
        FlowLayout(spacing: 8) { ForEach(xs, id: \.self) { c in pill(c, on: false) { pick(c) } } }
    }

    private func pill(_ t: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Resonator.shared.play(.tick); action() } label: {
            Text(t).font(.app(14.5, .medium))
                .foregroundStyle(on ? OrbPalette.paper : OrbPalette.ink)
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(on ? OrbPalette.ink : Color.white.opacity(0.65), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func text(_ kp: WritableKeyPath<Basics, String?>) -> Binding<String> {
        Binding(get: { b[keyPath: kp] ?? "" }, set: { v in update { $0[keyPath: kp] = v.isEmpty ? nil : v } })
    }
    private func update(_ f: (inout Basics) -> Void) {
        var x = soul.basics ?? Basics()
        f(&x)
        soul.basics = x
    }
}

/// Scrub a ruler sideways to set your age.
struct AgeDial: View {
    @Binding var age: Int
    @State private var start: Int?
    private let gap: CGFloat = 14

    var body: some View {
        VStack(spacing: 10) {
            Text("\(age)").font(.app(64, .semibold)).monospacedDigit().tracking(-2)
                .contentTransition(.numericText(value: Double(age)))
                .frame(maxWidth: .infinity)
            GeometryReader { g in
                Canvas { ctx, size in
                    let mid = size.width / 2
                    for a in 18...99 {
                        let x = mid + CGFloat(a - age) * gap
                        guard x > -10, x < size.width + 10 else { continue }
                        let major = a % 5 == 0
                        var p = Path()
                        p.move(to: CGPoint(x: x, y: size.height - (major ? 26 : 14)))
                        p.addLine(to: CGPoint(x: x, y: size.height))
                        let fade = 1 - min(1, abs(x - mid) / mid)
                        ctx.stroke(p, with: .color(OrbPalette.ink.opacity(0.15 + 0.5 * fade)), lineWidth: major ? 1.5 : 1)
                    }
                    var c = Path()
                    c.move(to: CGPoint(x: mid, y: 0)); c.addLine(to: CGPoint(x: mid, y: size.height))
                    ctx.stroke(c, with: .color(Element.tide.color), lineWidth: 2.5)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        let s = start ?? age
                        if start == nil { start = age }
                        let n = min(99, max(18, s - Int((v.translation.width / gap).rounded())))
                        if n != age { Resonator.shared.tick(); withAnimation(.snappy(duration: 0.12)) { age = n } }
                    }
                    .onEnded { _ in start = nil })
            }
            .frame(height: 44)
        }
        .accessibilityElement()
        .accessibilityLabel("Age")
        .accessibilityValue("\(age)")
        .accessibilityAdjustableAction { d in age = min(99, max(18, age + (d == .increment ? 1 : -1))) }
    }
}

// MARK: - The same facts on a dark person card (you and friends only)

struct CardFacts: View {
    let basics: Basics?

    var body: some View {
        let b = basics ?? Basics()
        let rows: [(String, String)] = [
            b.status.map { ($0.symbol, b.now ?? $0.title) },
            b.status == .studying ? nil : b.educationLine.map { ("graduationcap", $0) },
            b.status == .working ? nil : b.work.map { ("briefcase", $0) },
            Basics.clean(b.location).map { ("mappin", $0) },
        ].compactMap { $0 }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: r.0).font(.system(size: 13, weight: .medium)).frame(width: 18).opacity(0.7)
                        Text(r.1).font(.app(15, .medium)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}
