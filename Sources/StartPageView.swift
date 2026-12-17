import SwiftUI

struct SiteTile: View {
    let title: String
    let url: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(SiteInfo.color(for: SiteInfo.displayHost(url)).gradient)
                    Text(SiteInfo.letter(url))
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                }
                .frame(width: 58, height: 58)
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}

/// Page d'accueil d'un nouvel onglet.
@MainActor
struct StartPageView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var store: BrowserStore
    @ObservedObject var ui: BrowserUI
    let space: Space

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    private static let suggestions: [(String, String)] = [
        ("Wikipédia", "https://fr.wikipedia.org"),
        ("YouTube", "https://www.youtube.com"),
        ("GitHub", "https://github.com"),
        ("Reddit", "https://www.reddit.com"),
        ("Le Monde", "https://www.lemonde.fr"),
        ("OpenStreetMap", "https://www.openstreetmap.org"),
        ("Archive.org", "https://archive.org"),
        ("Météo France", "https://meteofrance.com")
    ]

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        switch h {
        case 0..<5: return "Bonne nuit"
        case 5..<12: return "Bonjour"
        case 12..<18: return "Bon après-midi"
        default: return "Bonsoir"
        }
    }

    private func open(_ url: String) {
        if let u = URL(string: url) { model.go(u) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(greeting)
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    HStack(spacing: 6) {
                        Image(systemName: space.symbol)
                        Text(space.name)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(space.color)
                }
                .padding(.top, 24)

                Button { ui.omnibox = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                        Text("Rechercher ou saisir une adresse")
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                }
                .buttonStyle(.plain)

                if space.isPrivate {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "eye.slash.fill").font(.title2)
                        Text("Navigation privée : l'historique, les cookies et les miniatures ne sont pas conservés. Les onglets de cet espace sont perdus à la fermeture de l'app.")
                            .font(.footnote)
                    }
                    .padding(14)
                    .background(space.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 16))
                }

                let favs = Array(store.bookmarks.prefix(8))
                VStack(alignment: .leading, spacing: 12) {
                    Text(favs.isEmpty ? "Suggestions" : "Favoris").font(.headline)
                    LazyVGrid(columns: columns, spacing: 16) {
                        if favs.isEmpty {
                            ForEach(Self.suggestions, id: \.1) { s in
                                SiteTile(title: s.0, url: s.1) { open(s.1) }
                            }
                        } else {
                            ForEach(favs) { b in
                                SiteTile(title: b.title, url: b.url) { open(b.url) }
                            }
                        }
                    }
                }

                let recent = space.isPrivate ? [] : Array(store.history.prefix(5))
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Reprendre").font(.headline)
                            Spacer()
                            Button("Tout voir") { ui.history = true }.font(.subheadline)
                        }
                        VStack(spacing: 0) {
                            ForEach(recent) { e in
                                Button { open(e.url) } label: {
                                    HStack(spacing: 12) {
                                        ZStack {
                                            Circle().fill(SiteInfo.color(for: SiteInfo.displayHost(e.url)))
                                            Text(SiteInfo.letter(e.url)).font(.caption.bold()).foregroundStyle(.white)
                                        }
                                        .frame(width: 30, height: 30)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(e.title.isEmpty ? SiteInfo.displayHost(e.url) : e.title).font(.subheadline).lineLimit(1)
                                            Text(SiteInfo.displayHost(e.url)).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                    }
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }
                        }
                        .padding(.horizontal, 14)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    }
                }

                HStack(spacing: 12) {
                    StatCard(symbol: "square.on.square", value: "\(model.tabs.filter { $0.spaceID == space.id }.count)", label: "onglets")
                    StatCard(symbol: "star.fill", value: "\(store.bookmarks.count)", label: "favoris")
                    StatCard(symbol: "shield.lefthalf.filled", value: Prefs.adblock ? "actif" : "off", label: "bouclier")
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 120)
        }
        .background(
            LinearGradient(colors: [space.color.opacity(0.30), Color(.systemBackground)], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        )
    }
}

struct StatCard: View {
    let symbol: String
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(.secondary)
            Text(value).font(.title3.bold())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
