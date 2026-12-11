import SwiftUI

/// Friends > +: requests waiting for you, your invite link, people by @username, and contacts already on Starfall.
struct AddFriendsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private var social: Social { Social.shared }
    @State private var query = ""
    @State private var results: [Person] = []
    @State private var searching: Task<Void, Never>?
    @State private var contacts: [Person]?
    @State private var lookingUp = false
    @State private var invite: Social.Invite?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Add friends").font(.display(17))
                HStack {
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.app(15, .semibold)).foregroundStyle(OrbPalette.paper)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(OrbPalette.ink, in: Capsule())
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // search
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(OrbPalette.muted)
                        TextField("", text: $query, prompt: Text("Search @username or name").foregroundStyle(OrbPalette.muted.opacity(0.7)))
                            .font(.app(16)).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .onChange(of: query) { _, q in look(q) }
                    }
                    .padding(.horizontal, 16).frame(minHeight: 50)
                    .background(Color.white.opacity(0.7), in: Capsule())

                    if !results.isEmpty {
                        card { rows(results) }.padding(.top, 12)
                    }

                    if !social.incoming.isEmpty {
                        header("Requests")
                        card { rows(social.incoming) }
                    }

                    header("Your link")
                    card {
                        HStack {
                            Text(invite?.url.absoluteString.replacingOccurrences(of: "https://", with: "") ?? "Making your link")
                                .font(.app(15)).foregroundStyle(OrbPalette.muted).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 12)
                            if let url = invite?.url {
                                ShareLink(item: url, message: Text("Join me on Starfall")) { pill("Share", solid: true) }
                            }
                        }
                        .frame(minHeight: 54).padding(.horizontal, 16)
                    }

                    header("Contacts on Starfall")
                    card {
                        if let c = contacts {
                            if c.isEmpty { line("None of your contacts are here yet") } else { rows(c) }
                        } else {
                            Button { Task { lookingUp = true; contacts = await social.contactsOnStarfall() ?? []; lookingUp = false } } label: {
                                HStack {
                                    Text("Look through my contacts").font(.app(16)).foregroundStyle(OrbPalette.ink)
                                    Spacer()
                                    if lookingUp { ProgressView() }
                                }
                                .frame(minHeight: 50).padding(.horizontal, 16).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !social.outgoing.isEmpty {
                        header("Asked")
                        card { rows(social.outgoing) }
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 40)
            }
        }
        .foregroundStyle(OrbPalette.ink)
        .background(Color(red: 0.929, green: 0.929, blue: 0.922).ignoresSafeArea())
        .presentationDetents([.fraction(0.62)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(30)
        .task { invite = await social.invite(); await social.refreshFriends() }
    }

    private func look(_ q: String) {
        searching?.cancel()
        guard q.trimmingCharacters(in: .whitespaces).count >= 2 else { results = []; return }
        searching = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let r = await social.search(q)
            if !Task.isCancelled { results = r }
        }
    }

    @ViewBuilder private func rows(_ people: [Person]) -> some View {
        ForEach(Array(people.enumerated()), id: \.element.id) { i, p in
            if i > 0 { Rectangle().fill(OrbPalette.hair).frame(height: 0.5).padding(.leading, 68) }
            HStack(spacing: 12) {
                SoloOrb(soul: p.asSoul).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.display(15)).lineLimit(1)
                    if let u = p.username { Text("@\(u)").font(.app(13)).foregroundStyle(OrbPalette.muted) }
                }
                Spacer(minLength: 8)
                action(p)
            }
            .padding(.horizontal, 12).frame(minHeight: 62)
        }
    }

    @ViewBuilder private func action(_ p: Person) -> some View {
        let rel = social.person(p.id)?.relation ?? p.relation
        switch rel ?? "" {
        case "friends": pill("Friends", solid: false)
        case "outgoing": pill("Asked", solid: false)
        case "incoming":
            Button { Task { await social.accept(p.id); refresh(p.id, "friends") } } label: { pill("Accept", solid: true) }.buttonStyle(.plain)
        default:
            Button { Task { if let n = await social.request(p.id) { refresh(p.id, n.relation) } } } label: { pill("Add", solid: true) }.buttonStyle(.plain)
        }
    }
    private func refresh(_ id: UUID, _ rel: String?) {
        Resonator.shared.play(.snap)
        if let i = results.firstIndex(where: { $0.id == id }) { results[i].relation = rel }
        if let i = contacts?.firstIndex(where: { $0.id == id }) { contacts?[i].relation = rel }
    }

    private func pill(_ t: String, solid: Bool) -> some View {
        Text(t).font(.app(14, .semibold))
            .foregroundStyle(solid ? OrbPalette.paper : OrbPalette.muted)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(solid ? OrbPalette.ink : OrbPalette.ink.opacity(0.06), in: Capsule())
    }
    private func header(_ t: String) -> some View {
        Text(t).font(.app(13, .semibold)).foregroundStyle(OrbPalette.muted)
            .padding(.leading, 4).padding(.top, 22).padding(.bottom, 8)
    }
    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 0) { content() }
            .background(Color.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
    private func line(_ t: String) -> some View {
        Text(t).font(.app(15)).foregroundStyle(OrbPalette.muted)
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).padding(.horizontal, 16)
    }
}
