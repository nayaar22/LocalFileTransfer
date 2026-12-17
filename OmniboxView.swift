import SwiftUI

/// Action rapide disponible dans la barre de commandes (tape par exemple « sombre », « pdf », « > »).
struct BrowserCommand: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let keywords: [String]
    let run: () -> Void
}

@MainActor
enum BrowserCommands {
    static func all(model: BrowserModel, ui: BrowserUI, router: AppRouter) -> [BrowserCommand] {
        var list: [BrowserCommand] = []
        if let tab = model.activeTab, !tab.isBlank {
            list += [
                BrowserCommand(id: "reader", title: "Mode lecture", symbol: "doc.plaintext", keywords: ["lecture", "reader", "article"]) { model.readerMode(tab) },
                BrowserCommand(id: "dark", title: "Mode sombre pour ce site", symbol: "moon.fill", keywords: ["sombre", "dark", "nuit"]) { model.toggleDark(tab) },
                BrowserCommand(id: "clean", title: "Nettoyer la page", symbol: "sparkles", keywords: ["nettoyer", "popup", "bandeau", "clean"]) { model.cleanPage(tab) },
                BrowserCommand(id: "unlock", title: "Débloquer sélection et copie", symbol: "text.cursor", keywords: ["copier", "selection", "debloquer"]) { model.unlockSelection(tab) },
                BrowserCommand(id: "find", title: "Rechercher dans la page", symbol: "magnifyingglass", keywords: ["trouver", "find", "chercher"]) { model.findInPage(tab) },
                BrowserCommand(id: "pdf", title: "Page en PDF", symbol: "doc.richtext", keywords: ["pdf", "imprimer"]) { model.sharePDF(tab) },
                BrowserCommand(id: "shot", title: "Capture dans Photos", symbol: "camera.viewfinder", keywords: ["capture", "screenshot", "photo"]) { model.screenshotToPhotos(tab) },
                BrowserCommand(id: "shield", title: "Bouclier : activer / couper pour ce site", symbol: "shield.lefthalf.filled", keywords: ["bouclier", "adblock", "pub"]) { model.toggleShield(tab) },
                BrowserCommand(id: "desktop", title: tab.desktop ? "Version mobile" : "Version ordinateur", symbol: "desktopcomputer", keywords: ["ordinateur", "desktop", "mobile"]) { model.toggleDesktop(tab) },
                BrowserCommand(id: "pin", title: tab.pinned ? "Désépingler l'onglet" : "Épingler l'onglet", symbol: "pin", keywords: ["epingler", "pin"]) { model.togglePin(tab) },
                BrowserCommand(id: "bookmark", title: "Ajouter / retirer des favoris", symbol: "star", keywords: ["favori", "bookmark", "etoile"]) { model.toggleBookmark(tab) },
                BrowserCommand(id: "share", title: "Partager la page", symbol: "square.and.arrow.up", keywords: ["partager", "share"]) { model.sharePage(tab) },
                BrowserCommand(id: "dl", title: "Téléchargeur de médias", symbol: "arrow.down.circle", keywords: ["telecharger", "video", "download"]) { ui.downloads = true },
                BrowserCommand(id: "closetab", title: "Fermer l'onglet", symbol: "xmark", keywords: ["fermer", "close"]) { model.close(tab) }
            ]
        }
        list += [
            BrowserCommand(id: "new", title: "Nouvel onglet", symbol: "plus", keywords: ["nouveau", "new", "onglet"]) { model.newTab() },
            BrowserCommand(id: "private", title: "Nouvel onglet privé", symbol: "eye.slash", keywords: ["prive", "private", "incognito"]) {
                if let sp = model.store.spaces.first(where: { $0.isPrivate }) { model.newTab(spaceID: sp.id) }
            },
            BrowserCommand(id: "reopen", title: "Rouvrir l'onglet fermé", symbol: "arrow.uturn.backward", keywords: ["rouvrir", "restaurer", "undo"]) { model.reopenClosed() },
            BrowserCommand(id: "history", title: "Historique", symbol: "clock", keywords: ["historique", "history"]) { ui.history = true },
            BrowserCommand(id: "bookmarks", title: "Favoris", symbol: "star.fill", keywords: ["favoris", "bookmarks"]) { ui.bookmarks = true },
            BrowserCommand(id: "settings", title: "Réglages du navigateur", symbol: "slider.horizontal.3", keywords: ["reglages", "settings", "options", "scripts", "bouclier"]) { ui.settings = true },
            BrowserCommand(id: "geo", title: Geo.enabled ? "Désactiver la localisation simulée" : "Activer la localisation simulée (\(Geo.placeName))", symbol: "location", keywords: ["localisation", "position", "france", "pays", "gps", "geo"]) {
                UserDefaults.standard.set(!Geo.enabled, forKey: "bLocOn")
                model.applyVirtualCamIfChanged()
            },
            BrowserCommand(id: "vcam", title: "Caméra virtuelle", symbol: "film", keywords: ["camera", "virtuelle", "video"]) { ui.vcam = true },
            BrowserCommand(id: "endprivate", title: "Effacer la session privée", symbol: "trash", keywords: ["effacer", "prive"]) { model.endPrivateSession() },
            BrowserCommand(id: "home", title: "Retour à Envoyer / Recevoir", symbol: "arrow.left.arrow.right", keywords: ["retour", "envoyer", "recevoir", "pc"]) { router.tab = 0 }
        ]
        return list
    }
}

@MainActor
struct OmniboxView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var store: BrowserStore
    @ObservedObject var ui: BrowserUI
    let router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var webSuggestions: [String] = []
    @State private var suggestTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var q: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var needle: String {
        q.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "> "))
    }

    private var commands: [BrowserCommand] {
        let all = BrowserCommands.all(model: model, ui: ui, router: router)
        if q.isEmpty { return Array(all.prefix(6)) }
        if needle.isEmpty { return all }
        return Array(all.filter { c in
            c.title.lowercased().contains(needle) || c.keywords.contains(where: { $0.contains(needle) })
        }.prefix(q.hasPrefix(">") ? 20 : 4))
    }

    private var tabMatches: [BrowserTab] {
        guard !needle.isEmpty, !q.hasPrefix(">") else { return [] }
        return Array(model.tabs.filter { $0.title.lowercased().contains(needle) || $0.urlString.lowercased().contains(needle) }.prefix(4))
    }

    private var bookmarkMatches: [Bookmark] {
        if q.hasPrefix(">") { return [] }
        if needle.isEmpty { return Array(store.bookmarks.prefix(5)) }
        return Array(store.bookmarks.filter { $0.title.lowercased().contains(needle) || $0.url.lowercased().contains(needle) }.prefix(4))
    }

    private var historyMatches: [HistoryEntry] {
        if q.hasPrefix(">") || (model.activeTab?.isPrivate ?? false) { return [] }
        if needle.isEmpty { return Array(store.history.prefix(6)) }
        return Array(store.history.filter { $0.title.lowercased().contains(needle) || $0.url.lowercased().contains(needle) }.prefix(5))
    }

    private func openURL(_ s: String, newTab: Bool = false) {
        guard let u = URL(string: s) else { return }
        dismiss()
        if newTab { model.newTab(url: u) } else { model.go(u) }
    }

    private func submit(newTab: Bool = false) {
        guard let u = model.resolve(q) else { return }
        dismiss()
        if newTab { model.newTab(url: u) } else { model.go(u) }
    }

    private func runCommand(_ c: BrowserCommand) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { c.run() }
    }

    private func fetchSuggestions() {
        suggestTask?.cancel()
        let query = q
        guard Prefs.bool("bSuggestions", true), !(model.activeTab?.isPrivate ?? false), query.count >= 2, !query.hasPrefix(">"),
              !query.contains("://"), !query.hasPrefix("!") else { webSuggestions = []; return }
        suggestTask = Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            guard let url = URL(string: "https://duckduckgo.com/ac/?type=list&q=" + SearchEngine.encode(query)) else { return }
            var req = URLRequest(url: url)
            req.timeoutInterval = 4
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
            let phrases = arr.compactMap { $0["phrase"] as? String }.filter { $0.lowercased() != query.lowercased() }
            if Task.isCancelled { return }
            await MainActor.run { webSuggestions = Array(phrases.prefix(6)) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Rechercher, adresse, ou > commande", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.webSearch)
                        .submitLabel(.go)
                        .focused($focused)
                        .onSubmit { submit() }
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(Color(.secondarySystemBackground), in: Capsule())
                Button("Annuler") { dismiss() }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            List {
                if !q.isEmpty && !q.hasPrefix(">") {
                    Section {
                        Button { submit() } label: {
                            Label(model.resolve(q)?.host != nil && !q.contains(" ") && q.contains(".") ? "Aller à \(q)" : "Rechercher « \(q) »",
                                  systemImage: q.contains(" ") || !q.contains(".") ? "magnifyingglass" : "arrow.up.right")
                        }
                        Button { submit(newTab: true) } label: {
                            Label("Ouvrir dans un nouvel onglet", systemImage: "plus.square.on.square")
                        }
                        ForEach(webSuggestions, id: \.self) { s in
                            Button { openSearch(s) } label: {
                                Label(s, systemImage: "magnifyingglass").foregroundStyle(.primary)
                            }
                        }
                    }
                }
                if !commands.isEmpty {
                    Section(q.isEmpty ? "Actions rapides" : "Commandes") {
                        ForEach(commands) { c in
                            Button { runCommand(c) } label: { Label(c.title, systemImage: c.symbol) }
                        }
                    }
                }
                if !tabMatches.isEmpty {
                    Section("Onglets ouverts") {
                        ForEach(tabMatches) { t in
                            Button { dismiss(); model.select(t) } label: {
                                Label(t.displayTitle, systemImage: "square.on.square")
                            }
                        }
                    }
                }
                if !bookmarkMatches.isEmpty {
                    Section("Favoris") {
                        ForEach(bookmarkMatches) { b in
                            Button { openURL(b.url) } label: {
                                VStack(alignment: .leading) {
                                    Label(b.title, systemImage: "star.fill")
                                    Text(SiteInfo.displayHost(b.url)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                if !historyMatches.isEmpty {
                    Section(q.isEmpty ? "Récents" : "Historique") {
                        ForEach(historyMatches) { e in
                            Button { openURL(e.url) } label: {
                                VStack(alignment: .leading) {
                                    Label(e.title.isEmpty ? SiteInfo.displayHost(e.url) : e.title, systemImage: "clock")
                                    Text(SiteInfo.displayHost(e.url)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            focused = true
            if let t = model.activeTab, !t.isBlank { text = t.webView?.url?.absoluteString ?? t.urlString }
        }
        .onChange(of: text) { _, _ in fetchSuggestions() }
    }

    private func openSearch(_ s: String) {
        dismiss()
        if let u = SearchEngine.searchURL(s) { model.go(u) }
    }
}
