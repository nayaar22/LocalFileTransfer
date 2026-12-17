import SwiftUI

@MainActor
struct HistoryView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var confirmClear = false

    private var filtered: [HistoryEntry] {
        let n = search.lowercased()
        if n.isEmpty { return store.history }
        return store.history.filter { $0.title.lowercased().contains(n) || $0.url.lowercased().contains(n) }
    }

    private var groups: [(String, [HistoryEntry])] {
        let cal = Calendar.current
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM"
        var order: [String] = []
        var map: [String: [HistoryEntry]] = [:]
        for e in filtered {
            let key: String
            if cal.isDateInToday(e.date) { key = "Aujourd'hui" }
            else if cal.isDateInYesterday(e.date) { key = "Hier" }
            else { key = f.string(from: e.date).capitalized }
            if map[key] == nil { order.append(key); map[key] = [] }
            map[key]?.append(e)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.history.isEmpty {
                    Text("Aucune page visitée pour l'instant.").foregroundStyle(.secondary)
                }
                ForEach(groups, id: \.0) { g in
                    Section(g.0) {
                        ForEach(g.1) { e in
                            Button {
                                dismiss()
                                if let u = URL(string: e.url) { model.go(u) }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.title.isEmpty ? SiteInfo.displayHost(e.url) : e.title).lineLimit(1).foregroundStyle(.primary)
                                    Text(e.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .contextMenu {
                                Button {
                                    dismiss()
                                    if let u = URL(string: e.url) { _ = model.newTab(url: u) }
                                } label: { Label("Ouvrir dans un nouvel onglet", systemImage: "plus.square.on.square") }
                                Button { UIPasteboard.general.string = e.url } label: { Label("Copier le lien", systemImage: "link") }
                                Button(role: .destructive) { store.removeHistory(ids: [e.id]) } label: { Label("Supprimer", systemImage: "trash") }
                            }
                            .swipeActions {
                                Button(role: .destructive) { store.removeHistory(ids: [e.id]) } label: { Label("Supprimer", systemImage: "trash") }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Rechercher dans l'historique")
            .navigationTitle("Historique")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Effacer") { confirmClear = true }.disabled(store.history.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("OK") { dismiss() }.bold() }
            }
            .confirmationDialog("Effacer l'historique", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("La dernière heure") { store.clearHistory(since: Date().addingTimeInterval(-3600)) }
                Button("Aujourd'hui") { store.clearHistory(since: Calendar.current.startOfDay(for: Date())) }
                Button("Tout l'historique", role: .destructive) { store.clearHistory() }
                Button("Annuler", role: .cancel) {}
            }
        }
    }
}

@MainActor
struct BookmarksView: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var store: BrowserStore
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var renaming: Bookmark?
    @State private var newName = ""
    @State private var exportURL: URL?

    private var filtered: [Bookmark] {
        let n = search.lowercased()
        if n.isEmpty { return store.bookmarks }
        return store.bookmarks.filter { $0.title.lowercased().contains(n) || $0.url.lowercased().contains(n) }
    }

    var body: some View {
        NavigationStack {
            List {
                if store.bookmarks.isEmpty {
                    Text("Aucun favori. Ouvre une page puis ⋯ › Ajouter aux favoris.").foregroundStyle(.secondary)
                }
                ForEach(filtered) { b in
                    Button {
                        dismiss()
                        if let u = URL(string: b.url) { model.go(u) }
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 8).fill(SiteInfo.color(for: SiteInfo.displayHost(b.url)))
                                Text(SiteInfo.letter(b.url)).font(.subheadline.bold()).foregroundStyle(.white)
                            }
                            .frame(width: 34, height: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.title).lineLimit(1).foregroundStyle(.primary)
                                Text(SiteInfo.displayHost(b.url)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .contextMenu {
                        Button {
                            dismiss()
                            if let u = URL(string: b.url) { _ = model.newTab(url: u) }
                        } label: { Label("Ouvrir dans un nouvel onglet", systemImage: "plus.square.on.square") }
                        Button { renaming = b; newName = b.title } label: { Label("Renommer", systemImage: "pencil") }
                        Button { UIPasteboard.general.string = b.url } label: { Label("Copier le lien", systemImage: "link") }
                        Button(role: .destructive) { remove(b) } label: { Label("Supprimer", systemImage: "trash") }
                    }
                    .swipeActions {
                        Button(role: .destructive) { remove(b) } label: { Label("Supprimer", systemImage: "trash") }
                        Button { renaming = b; newName = b.title } label: { Label("Renommer", systemImage: "pencil") }.tint(.orange)
                    }
                }
            }
            .searchable(text: $search, prompt: "Rechercher dans les favoris")
            .navigationTitle("Favoris")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if let url = exportURL {
                        ShareLink(item: url) { Label("Exporter", systemImage: "square.and.arrow.up") }
                    } else {
                        Button { exportURL = store.exportBookmarksHTML() } label: { Label("Préparer l'export", systemImage: "square.and.arrow.up") }
                            .disabled(store.bookmarks.isEmpty)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("OK") { dismiss() }.bold() }
            }
            .alert("Renommer le favori", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Nom", text: $newName)
                Button("Annuler", role: .cancel) { renaming = nil }
                Button("OK") {
                    if let b = renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty { store.rename(b, to: newName) }
                    renaming = nil
                }
            }
        }
    }

    private func remove(_ b: Bookmark) {
        store.bookmarks.removeAll { $0.id == b.id }
        store.saveBookmarks()
        exportURL = nil
    }
}
