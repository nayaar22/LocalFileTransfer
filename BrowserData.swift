import Foundation
import SwiftUI

// MARK: - Modèles

struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: String
    var added = Date()
}

struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var url: String
    var date: Date
    var visits: Int
}

struct Space: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var symbol: String
    var colorIndex: Int
    var isPrivate: Bool
    var isDefault: Bool

    var color: Color { SpacePalette.color(colorIndex) }
}

struct TabRecord: Codable {
    var id: UUID
    var spaceID: UUID
    var url: String
    var title: String
    var pinned: Bool
}

enum SpacePalette {
    static let colors: [Color] = [.blue, .purple, .pink, .orange, .green, .teal, .indigo, .red]
    static func color(_ i: Int) -> Color { colors[((i % colors.count) + colors.count) % colors.count] }
}

// MARK: - Moteurs de recherche

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckduckgo, google, brave, qwant, ecosia, startpage

    var id: String { rawValue }

    var name: String {
        switch self {
        case .duckduckgo: return "DuckDuckGo"
        case .google: return "Google"
        case .brave: return "Brave Search"
        case .qwant: return "Qwant"
        case .ecosia: return "Ecosia"
        case .startpage: return "Startpage"
        }
    }

    var template: String {
        switch self {
        case .duckduckgo: return "https://duckduckgo.com/?q=%s"
        case .google: return "https://www.google.com/search?q=%s"
        case .brave: return "https://search.brave.com/search?q=%s"
        case .qwant: return "https://www.qwant.com/?q=%s"
        case .ecosia: return "https://www.ecosia.org/search?q=%s"
        case .startpage: return "https://www.startpage.com/do/search?q=%s"
        }
    }

    static var current: SearchEngine {
        SearchEngine(rawValue: UserDefaults.standard.string(forKey: "bSearchEngine") ?? "") ?? .duckduckgo
    }

    /// Raccourcis « bang » : !yt chats, !w paris, !gh swift…
    static let bangs: [String: String] = [
        "g": "https://www.google.com/search?q=%s",
        "ddg": "https://duckduckgo.com/?q=%s",
        "yt": "https://www.youtube.com/results?search_query=%s",
        "w": "https://fr.wikipedia.org/w/index.php?search=%s",
        "gh": "https://github.com/search?q=%s",
        "maps": "https://www.google.com/maps/search/%s",
        "a": "https://www.amazon.fr/s?k=%s",
        "i": "https://www.google.com/search?tbm=isch&q=%s",
        "r": "https://www.reddit.com/search/?q=%s",
        "tr": "https://translate.google.com/?sl=auto&tl=fr&text=%s"
    ]

    static func encode(_ q: String) -> String {
        var cs = CharacterSet.urlQueryAllowed
        cs.remove(charactersIn: "&+=#?/")
        return q.addingPercentEncoding(withAllowedCharacters: cs) ?? q
    }

    static func searchURL(_ query: String) -> URL? {
        URL(string: current.template.replacingOccurrences(of: "%s", with: encode(query)))
    }
}

// MARK: - Aides sur les sites

enum SiteInfo {
    static func host(_ url: String) -> String {
        URL(string: url)?.host?.lowercased() ?? ""
    }

    static func displayHost(_ url: String) -> String {
        let h = host(url)
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static func letter(_ url: String) -> String {
        let h = displayHost(url)
        guard let c = h.first else { return "•" }
        return String(c).uppercased()
    }

    static func color(for text: String) -> Color {
        var hash: UInt32 = 5381
        for u in text.unicodeScalars { hash = (hash &* 33) &+ u.value }
        let hue = Double(hash % 360) / 360.0
        return Color(hue: hue, saturation: 0.55, brightness: 0.78)
    }

    static func isLocalHost(_ h: String) -> Bool {
        if h == "localhost" || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { Int($0) != nil }
    }
}

// MARK: - Préférences (valeurs par défaut centralisées)

enum Prefs {
    static let d = UserDefaults.standard

    static func bool(_ key: String, _ def: Bool) -> Bool { d.object(forKey: key) as? Bool ?? def }

    static var adblock: Bool { bool("bAdblock", true) }
    static var trackers: Bool { bool("bTrackers", true) }
    static var cosmetic: Bool { bool("bCosmetic", true) }
    static var cookieBanners: Bool { bool("bCookieBanners", true) }
    static var httpsUpgrade: Bool { bool("bHTTPS", true) }
    static var autoHide: Bool { bool("bAutoHide", true) }
    static var desktopDefault: Bool { bool("bDesktopDefault", false) }

    static var darkSites: [String] {
        get { d.stringArray(forKey: "bDarkSites") ?? [] }
        set { d.set(newValue, forKey: "bDarkSites") }
    }
    static var shieldOff: [String] {
        get { d.stringArray(forKey: "bShieldOff") ?? [] }
        set { d.set(newValue, forKey: "bShieldOff") }
    }
}

// MARK: - Fichiers JSON

enum JSONFile {
    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Browser", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    static func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: dir.appendingPathComponent(name), options: .atomic)
    }
}

// MARK: - Données du navigateur : favoris, historique, espaces

final class BrowserStore: ObservableObject {
    @Published var bookmarks: [Bookmark] = []
    @Published var history: [HistoryEntry] = []
    @Published var spaces: [Space] = []

    private var saveWork: DispatchWorkItem?

    init() {
        bookmarks = JSONFile.load("bookmarks.json", as: [Bookmark].self) ?? []
        history = JSONFile.load("history.json", as: [HistoryEntry].self) ?? []
        spaces = JSONFile.load("spaces.json", as: [Space].self) ?? []
        if !spaces.contains(where: { $0.isDefault }) {
            spaces.insert(Space(name: "Perso", symbol: "person.fill", colorIndex: 0, isPrivate: false, isDefault: true), at: 0)
        }
        if !spaces.contains(where: { $0.isPrivate }) {
            spaces.append(Space(name: "Privé", symbol: "eye.slash.fill", colorIndex: 1, isPrivate: true, isDefault: false))
        }
        saveSpaces()
    }

    var defaultSpace: Space { spaces.first(where: { $0.isDefault }) ?? spaces[0] }

    func space(_ id: UUID) -> Space? { spaces.first(where: { $0.id == id }) }

    // Favoris
    func isBookmarked(_ url: String) -> Bool { bookmarks.contains(where: { $0.url == url }) }

    func toggleBookmark(title: String, url: String) {
        if let i = bookmarks.firstIndex(where: { $0.url == url }) {
            bookmarks.remove(at: i)
        } else {
            bookmarks.insert(Bookmark(title: title.isEmpty ? SiteInfo.displayHost(url) : title, url: url), at: 0)
        }
        saveBookmarks()
    }

    func removeBookmarks(at offsets: IndexSet, from list: [Bookmark]) {
        let ids = offsets.map { list[$0].id }
        bookmarks.removeAll { ids.contains($0.id) }
        saveBookmarks()
    }

    func rename(_ b: Bookmark, to title: String) {
        if let i = bookmarks.firstIndex(where: { $0.id == b.id }) { bookmarks[i].title = title }
        saveBookmarks()
    }

    func saveBookmarks() { JSONFile.save(bookmarks, name: "bookmarks.json") }

    // Historique
    func record(title: String, url: String) {
        guard url.hasPrefix("http") else { return }
        let now = Date()
        if let i = history.firstIndex(where: { $0.url == url }) {
            var e = history.remove(at: i)
            e.visits += 1
            e.date = now
            if !title.isEmpty { e.title = title }
            history.insert(e, at: 0)
        } else {
            history.insert(HistoryEntry(title: title, url: url, date: now, visits: 1), at: 0)
            if history.count > 5000 { history.removeLast(history.count - 5000) }
        }
        scheduleSave()
    }

    func updateTitle(url: String, title: String) {
        guard !title.isEmpty, let i = history.firstIndex(where: { $0.url == url }) else { return }
        history[i].title = title
        scheduleSave()
    }

    func removeHistory(ids: Set<UUID>) {
        history.removeAll { ids.contains($0.id) }
        saveHistory()
    }

    func clearHistory(since: Date? = nil) {
        if let s = since { history.removeAll { $0.date >= s } } else { history.removeAll() }
        saveHistory()
    }

    func saveHistory() { JSONFile.save(history, name: "history.json") }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveHistory() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }

    var mostVisited: [HistoryEntry] {
        Array(history.sorted { $0.visits > $1.visits }.prefix(8))
    }

    // Espaces
    func saveSpaces() { JSONFile.save(spaces, name: "spaces.json") }

    func addSpace(name: String, symbol: String, colorIndex: Int) {
        spaces.append(Space(name: name, symbol: symbol, colorIndex: colorIndex, isPrivate: false, isDefault: false))
        saveSpaces()
    }

    func removeSpace(_ id: UUID) {
        guard let s = space(id), !s.isDefault, !s.isPrivate else { return }
        spaces.removeAll { $0.id == id }
        saveSpaces()
    }

    // Export des favoris au format que lisent Chrome, Edge, Firefox et Safari
    func exportBookmarksHTML() -> URL? {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var html = "<!DOCTYPE NETSCAPE-Bookmark-file-1>\n<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">\n<TITLE>Bookmarks</TITLE>\n<H1>Bookmarks</H1>\n<DL><p>\n"
        for b in bookmarks {
            html += "    <DT><A HREF=\"\(esc(b.url))\" ADD_DATE=\"\(Int(b.added.timeIntervalSince1970))\">\(esc(b.title))</A>\n"
        }
        html += "</DL><p>\n"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Favoris-Nova.html")
        do { try html.write(to: url, atomically: true, encoding: .utf8); return url } catch { return nil }
    }
}
