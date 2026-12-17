import SwiftUI
import WebKit
import PhotosUI
import AVFoundation

/// Petits outils UIKit (partage, alertes) utilisables depuis SwiftUI.
enum UIKitBridge {
    static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        var vc = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene?.windows.first?.rootViewController
        while let p = vc?.presentedViewController { vc = p }
        return vc
    }

    static func share(_ items: [Any]) {
        guard let vc = topViewController() else { return }
        let a = UIActivityViewController(activityItems: items, applicationActivities: nil)
        a.popoverPresentationController?.sourceView = vc.view
        vc.present(a, animated: true)
    }

    @discardableResult
    static func present(_ alert: UIAlertController) -> Bool {
        guard let vc = topViewController() else { return false }
        vc.present(alert, animated: true)
        return true
    }
}

private struct TabsFile: Codable {
    var tabs: [TabRecord]
    var active: UUID?
    var space: UUID?
}

@MainActor
final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler, WKDownloadDelegate {
    let store = BrowserStore()
    let adblock = AdBlocker.shared
    let userScripts = UserScriptStore.shared
    let downloads = DownloadManager()

    @Published var tabs: [BrowserTab] = []
    @Published var activeID: UUID?
    @Published var activeSpaceID = UUID()
    @Published var chromeHidden = false
    @Published var toast: String?
    @Published var recentlyClosed: [TabRecord] = []

    // Caméra virtuelle
    @Published var vcamBusy = false
    @Published var vcamProgress = 0.0
    @Published var vcamInfo = ""
    struct VCamState: Equatable {
        var ready = false
        var t = 0.0
        var d = 0.0
        var paused = true
        var loop = true
        var zoom = 1.0
        var x = 0.0
        var y = 0.0
        var fit = "fit"
        var preview = false
    }
    @Published var vcamState: VCamState = {
        let d = UserDefaults.standard
        var s = VCamState()
        s.fit = d.string(forKey: "vcamFit") ?? "fit"
        s.zoom = d.object(forKey: "vcamZoom") as? Double ?? 1
        s.x = d.object(forKey: "vcamX") as? Double ?? 0
        s.y = d.object(forKey: "vcamY") as? Double ?? 0
        s.loop = d.object(forKey: "vcamLoop") as? Bool ?? true
        return s
    }()
    @Published var vcamSeeking = false
    var vcamSeekValue = 0.0

    private var vcamFrame: WKFrameInfo?
    private weak var vcamWebView: WKWebView?
    private var pollTimer: Timer?
    private var streaming = false

    private var configs: [UUID: WKWebViewConfiguration] = [:]
    private var controllers: [UUID: WKUserContentController] = [:]
    private var appliedKey = ""
    private var lastY: [UUID: CGFloat] = [:]
    private var lastToggle = Date.distantPast
    private var saveWork: DispatchWorkItem?
    private var upgraded: [ObjectIdentifier: URL] = [:]
    private var httpFallback = Set<String>()
    private var downloadNames: [ObjectIdentifier: String] = [:]
    private var downloadDest: [ObjectIdentifier: URL] = [:]
    private let maxLive = 8

    static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"
    private var mobileUA = ""

    // MARK: - Démarrage

    override init() {
        super.init()
        activeSpaceID = store.defaultSpace.id
        adblock.onChange = { [weak self] in self?.applyRuleLists() }
        userScripts.onChange = { [weak self] in self?.rebuildAllScripts() }
        restoreTabs()
        adblock.rebuild()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        Task { @MainActor in self.vcamInfo = await VCamStore.describe() }
    }

    var activeTab: BrowserTab? { tabs.first(where: { $0.id == activeID }) }

    var spaceTabs: [BrowserTab] {
        tabs.filter { $0.spaceID == activeSpaceID }.sorted { ($0.pinned ? 0 : 1) < ($1.pinned ? 0 : 1) }
    }

    func space(of tab: BrowserTab) -> Space { store.space(tab.spaceID) ?? store.defaultSpace }

    func tab(for webView: WKWebView) -> BrowserTab? { tabs.first(where: { $0.webView === webView }) }

    func showToast(_ text: String) {
        toast = text
        let t = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            if self?.toast == t { self?.toast = nil }
        }
    }

    // MARK: - Configuration par espace (cookies séparés)

    private func config(for space: Space) -> WKWebViewConfiguration {
        if let c = configs[space.id] { return c }
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.allowsPictureInPictureMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        if space.isPrivate {
            c.websiteDataStore = WKWebsiteDataStore.nonPersistent()
        } else if space.isDefault {
            c.websiteDataStore = WKWebsiteDataStore.default()
        } else {
            c.websiteDataStore = WKWebsiteDataStore(forIdentifier: space.id)
        }
        let uc = WKUserContentController()
        c.userContentController = uc
        uc.add(self, name: VCamConfig.handlerName)
        uc.add(self, name: MediaConfig.handlerName)
        controllers[space.id] = uc
        configs[space.id] = c
        applyScripts(to: uc)
        return c
    }

    private func currentKey() -> String {
        let state = VCamConfig.current()
        return (state.enabled ? "on" : "off") + state.config.key + "#" + MediaConfig.key + "#" + Geo.key
    }

    private func applyScripts(to uc: WKUserContentController) {
        uc.removeAllUserScripts()
        uc.addUserScript(WKUserScript(source: BrowserScript.source, injectionTime: .atDocumentEnd,
                                      forMainFrameOnly: false, in: .defaultClient))
        if MediaConfig.snifferEnabled {
            uc.addUserScript(WKUserScript(source: MediaSnifferScript.source(config: MediaConfig.payload()),
                                          injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        if let loc = Geo.script() {
            uc.addUserScript(WKUserScript(source: loc, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        let vc = VCamConfig.current()
        if vc.enabled {
            uc.addUserScript(WKUserScript(source: VirtualCamScript.source(config: vc.config),
                                          injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page))
        }
        let dark = Prefs.darkSites
        if !dark.isEmpty, let data = try? JSONSerialization.data(withJSONObject: dark),
           let list = String(data: data, encoding: .utf8) {
            let src = "(function(){var H=\(list);if(H.indexOf(location.hostname)<0&&H.indexOf(location.hostname.replace(/^www\\./,''))<0){return;}"
                + PageScripts.dark.replacingOccurrences(of: "__ON__", with: "true") + "})();"
            uc.addUserScript(WKUserScript(source: src, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        for s in userScripts.injectedScripts() { uc.addUserScript(s) }
        uc.removeAllContentRuleLists()
        if let l = adblock.ruleList { uc.add(l) }
        appliedKey = currentKey()
    }

    private func rebuildAllScripts() {
        for (_, uc) in controllers { applyScripts(to: uc) }
    }

    private func applyRuleLists() {
        for (_, uc) in controllers {
            uc.removeAllContentRuleLists()
            if let l = adblock.ruleList { uc.add(l) }
        }
    }

    /// À appeler quand les réglages (caméra virtuelle, téléchargeur) ont pu changer.
    func applyVirtualCamIfChanged() {
        guard currentKey() != appliedKey else { return }
        rebuildAllScripts()
        activeTab?.webView?.reload()
    }

    // MARK: - Pages web

    private func makeWebView(for tab: BrowserTab) -> WKWebView {
        let sp = store.space(tab.spaceID) ?? store.defaultSpace
        let wv = WKWebView(frame: .zero, configuration: config(for: sp))
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.isFindInteractionEnabled = true
        wv.customUserAgent = tab.desktop ? Self.desktopUA : nil
        let rc = UIRefreshControl()
        rc.addAction(UIAction { [weak wv] _ in Task { @MainActor in wv?.reload() } }, for: .valueChanged)
        wv.scrollView.refreshControl = rc
        tab.attach(wv)
        tab.onScroll = { [weak self] t, y in self?.handleScroll(t, y) }
        if mobileUA.isEmpty {
            wv.evaluateJavaScript("navigator.userAgent") { [weak self] r, _ in
                if let ua = r as? String { self?.mobileUA = ua; self?.downloads.userAgent = ua }
            }
        }
        return wv
    }

    @discardableResult
    func ensureWebView(_ tab: BrowserTab) -> WKWebView {
        if let w = tab.webView { return w }
        let wv = makeWebView(for: tab)
        if let u = tab.pendingURL {
            tab.pendingURL = nil
            wv.load(URLRequest(url: u))
        }
        return wv
    }

    func load(_ url: URL, in tab: BrowserTab) {
        tab.urlString = url.absoluteString
        tab.pendingURL = nil
        tab.failed = false
        let wv = ensureWebView(tab)
        if tab.id == activeID { downloads.webView = wv }
        wv.load(URLRequest(url: url))
    }

    /// Transforme ce que tu tapes en adresse : site, recherche ou raccourci « !yt chats ».
    func resolve(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if t.hasPrefix("!"), let sp = t.firstIndex(of: " ") {
            let key = String(t[t.index(after: t.startIndex)..<sp]).lowercased()
            let q = String(t[t.index(after: sp)...]).trimmingCharacters(in: .whitespaces)
            if let tpl = SearchEngine.bangs[key], !q.isEmpty {
                return URL(string: tpl.replacingOccurrences(of: "%s", with: SearchEngine.encode(q)))
            }
        }
        let lower = t.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("file://") || lower.hasPrefix("about:") {
            return URL(string: t)
        }
        if !t.contains(" "), t.contains(".") || lower.hasPrefix("localhost") {
            let host = lower.split(separator: "/").first.map(String.init) ?? lower
            let hostOnly = host.split(separator: ":").first.map(String.init) ?? host
            let local = SiteInfo.isLocalHost(hostOnly)
            if let u = URL(string: (local ? "http://" : "https://") + t), u.host != nil { return u }
        }
        return SearchEngine.searchURL(t)
    }

    func go(_ text: String) {
        guard let url = resolve(text) else { return }
        go(url)
    }

    func go(_ url: URL) {
        if let t = activeTab { load(url, in: t) } else { _ = newTab(url: url) }
    }

    // MARK: - Onglets

    @discardableResult
    func newTab(url: URL? = nil, spaceID: UUID? = nil, activate: Bool = true) -> BrowserTab {
        let sp = store.space(spaceID ?? activeSpaceID) ?? store.defaultSpace
        let tab = BrowserTab(spaceID: sp.id, url: "", title: "", pinned: false, isPrivate: sp.isPrivate, desktop: Prefs.desktopDefault)
        tabs.append(tab)
        if let u = url { load(u, in: tab) }
        if activate { select(tab) }
        saveTabs()
        return tab
    }

    func select(_ tab: BrowserTab) {
        if let prev = activeTab, prev.id != tab.id { captureSnapshot(prev) }
        activeID = tab.id
        activeSpaceID = tab.spaceID
        tab.lastActive = Date()
        chromeHidden = false
        if !tab.isBlank { ensureWebView(tab) }
        downloads.activeTabID = tab.id
        downloads.webView = tab.webView
        trimLiveTabs()
        saveTabs()
    }

    func close(_ tab: BrowserTab) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if !tab.isPrivate && !tab.urlString.isEmpty {
            recentlyClosed.insert(TabRecord(id: tab.id, spaceID: tab.spaceID, url: tab.urlString, title: tab.title, pinned: false), at: 0)
            if recentlyClosed.count > 20 { recentlyClosed.removeLast() }
        }
        let wasActive = tab.id == activeID
        tab.sleep()
        tabs.remove(at: i)
        try? FileManager.default.removeItem(at: thumbURL(tab.id))
        downloads.resetCandidates(tab: tab.id)
        if wasActive {
            let sameSpace = tabs.filter { $0.spaceID == tab.spaceID }
            if let next = sameSpace.last ?? tabs.last { select(next) } else { _ = newTab() }
        }
        saveTabs()
    }

    func closeOthers(_ keep: BrowserTab) {
        for t in tabs where t.id != keep.id && t.spaceID == keep.spaceID && !t.pinned { close(t) }
    }

    func closeAll(in spaceID: UUID) {
        for t in tabs where t.spaceID == spaceID && !t.pinned { close(t) }
        if tabs.filter({ $0.spaceID == spaceID }).isEmpty { _ = newTab(spaceID: spaceID) }
    }

    func reopenClosed() {
        guard !recentlyClosed.isEmpty else { return }
        let r = recentlyClosed.removeFirst()
        if let u = URL(string: r.url) { newTab(url: u, spaceID: r.spaceID) }
    }

    func duplicate(_ tab: BrowserTab) {
        if let u = tab.webView?.url ?? URL(string: tab.urlString) { newTab(url: u, spaceID: tab.spaceID) }
    }

    func togglePin(_ tab: BrowserTab) {
        tab.pinned.toggle()
        saveTabs()
        objectWillChange.send()
    }

    func move(_ tab: BrowserTab, to space: Space) {
        guard tab.spaceID != space.id else { return }
        let u = tab.webView?.url ?? URL(string: tab.urlString)
        close(tab)
        newTab(url: u, spaceID: space.id)
    }

    func switchSpace(_ space: Space) {
        activeSpaceID = space.id
        if let t = tabs.last(where: { $0.spaceID == space.id }) { select(t) } else { _ = newTab(spaceID: space.id) }
    }

    func deleteSpace(_ space: Space) {
        for t in tabs.filter({ $0.spaceID == space.id }) { t.sleep(); tabs.removeAll { $0.id == t.id } }
        configs[space.id] = nil
        controllers[space.id] = nil
        WKWebsiteDataStore.remove(forIdentifier: space.id) { _ in }
        store.removeSpace(space.id)
        if activeSpaceID == space.id { switchSpace(store.defaultSpace) }
        saveTabs()
    }

    /// Ferme tous les onglets privés et oublie leur session.
    func endPrivateSession() {
        for sp in store.spaces where sp.isPrivate {
            for t in tabs.filter({ $0.spaceID == sp.id }) { t.sleep(); tabs.removeAll { $0.id == t.id } }
            configs[sp.id] = nil
            controllers[sp.id] = nil
            if activeSpaceID == sp.id { switchSpace(store.defaultSpace) }
        }
        showToast("Session privée effacée")
    }

    /// Met en veille les onglets les plus anciens au-delà de maxLive pour économiser la mémoire.
    private func trimLiveTabs() {
        let live = tabs.filter { $0.webView != nil && $0.id != activeID && !$0.isLoading }
        let total = tabs.filter { $0.webView != nil }.count
        guard total > maxLive else { return }
        let extra = total - maxLive
        for t in live.sorted(by: { $0.lastActive < $1.lastActive }).prefix(extra) {
            captureSnapshot(t)
            t.sleep()
        }
    }

    // MARK: - Sauvegarde des onglets et miniatures

    private func saveTabs() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.writeTabs() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }

    private func writeTabs() {
        let recs = tabs.filter { !$0.isPrivate }.map {
            TabRecord(id: $0.id, spaceID: $0.spaceID, url: $0.webView?.url?.absoluteString ?? $0.pendingURL?.absoluteString ?? $0.urlString,
                      title: $0.title, pinned: $0.pinned)
        }
        JSONFile.save(TabsFile(tabs: recs, active: activeID, space: activeSpaceID), name: "tabs.json")
    }

    private func restoreTabs() {
        if let f = JSONFile.load("tabs.json", as: TabsFile.self) {
            for r in f.tabs {
                guard let sp = store.space(r.spaceID) else { continue }
                let t = BrowserTab(id: r.id, spaceID: sp.id, url: r.url, title: r.title, pinned: r.pinned, isPrivate: false, desktop: Prefs.desktopDefault)
                t.snapshot = UIImage(contentsOfFile: thumbURL(r.id).path)
                tabs.append(t)
            }
            if let a = f.active, let t = tabs.first(where: { $0.id == a }) { select(t); return }
            if let t = tabs.first { select(t); return }
        }
        _ = newTab()
    }

    private func thumbURL(_ id: UUID) -> URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(id.uuidString + ".jpg")
    }

    func captureSnapshot(_ tab: BrowserTab, completion: (() -> Void)? = nil) {
        guard let wv = tab.webView, !tab.isBlank else { completion?(); return }
        let cfg = WKSnapshotConfiguration()
        cfg.snapshotWidth = 360
        wv.takeSnapshot(with: cfg) { [weak self, weak tab] img, _ in
            guard let self = self, let tab = tab, let img = img else { completion?(); return }
            tab.snapshot = img
            if !tab.isPrivate, let d = img.jpegData(compressionQuality: 0.6) {
                try? d.write(to: self.thumbURL(tab.id), options: .atomic)
            }
            completion?()
        }
    }

    // MARK: - Défilement : les barres se cachent

    private func handleScroll(_ tab: BrowserTab, _ y: CGFloat) {
        guard tab.id == activeID else { return }
        let last = lastY[tab.id] ?? y
        lastY[tab.id] = y
        guard Prefs.autoHide, Date().timeIntervalSince(lastToggle) > 0.5 else { return }
        let dy = y - last
        if y < 40 {
            if chromeHidden { chromeHidden = false; lastToggle = Date() }
        } else if dy > 20 && !chromeHidden && y > 140 {
            chromeHidden = true; lastToggle = Date()
        } else if dy < -16 && chromeHidden {
            chromeHidden = false; lastToggle = Date()
        }
    }

    // MARK: - Outils de page

    func isShieldOn(for host: String) -> Bool { !Prefs.shieldOff.contains(host) }

    func toggleShield(_ tab: BrowserTab) {
        let h = SiteInfo.host(tab.urlString)
        let bare = h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
        guard !bare.isEmpty else { return }
        var list = Prefs.shieldOff
        if let i = list.firstIndex(of: bare) {
            list.remove(at: i)
            showToast("Bouclier activé pour \(bare)")
        } else {
            list.append(bare)
            showToast("Bouclier coupé pour \(bare)")
        }
        Prefs.shieldOff = list
        adblock.rebuild()
        // La page est rechargée quand les nouvelles règles sont prêtes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak tab] in tab?.webView?.reload() }
    }

    func isDark(_ tab: BrowserTab) -> Bool {
        let h = SiteInfo.host(tab.urlString)
        return Prefs.darkSites.contains(h)
    }

    func toggleDark(_ tab: BrowserTab) {
        let h = SiteInfo.host(tab.urlString)
        guard !h.isEmpty else { return }
        var list = Prefs.darkSites
        let on: Bool
        if let i = list.firstIndex(of: h) { list.remove(at: i); on = false } else { list.append(h); on = true }
        Prefs.darkSites = list
        rebuildAllScripts()
        tab.webView?.evaluateJavaScript(PageScripts.dark.replacingOccurrences(of: "__ON__", with: on ? "true" : "false"), completionHandler: nil)
        showToast(on ? "Mode sombre activé sur ce site" : "Mode sombre désactivé")
    }

    func readerMode(_ tab: BrowserTab) {
        tab.webView?.evaluateJavaScript(PageScripts.reader) { [weak self] r, _ in
            if (r as? String) == "none" { self?.showToast("Aucun article détecté sur cette page") }
        }
    }

    func cleanPage(_ tab: BrowserTab) {
        tab.webView?.evaluateJavaScript(PageScripts.cleaner.replacingOccurrences(of: "__KIND__", with: "clean")) { [weak self] r, _ in
            let n = Int(r as? String ?? "0") ?? 0
            self?.showToast(n > 0 ? "\(n) élément(s) gênant(s) retiré(s)" : "Rien à nettoyer")
        }
    }

    func unlockSelection(_ tab: BrowserTab) {
        tab.webView?.evaluateJavaScript(PageScripts.cleaner.replacingOccurrences(of: "__KIND__", with: "unlock"), completionHandler: nil)
        showToast("Sélection et copie débloquées")
    }

    func changeTextSize(_ tab: BrowserTab, by delta: Int) {
        tab.textScale = max(60, min(220, tab.textScale + delta))
        applyTextScale(tab)
        showToast("Texte à \(tab.textScale) %")
    }

    private func applyTextScale(_ tab: BrowserTab) {
        tab.webView?.evaluateJavaScript("document.documentElement.style.webkitTextSizeAdjust='\(tab.textScale)%';", completionHandler: nil)
    }

    func findInPage(_ tab: BrowserTab) {
        tab.webView?.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    func toggleDesktop(_ tab: BrowserTab) {
        tab.desktop.toggle()
        tab.webView?.customUserAgent = tab.desktop ? Self.desktopUA : nil
        tab.webView?.reload()
        showToast(tab.desktop ? "Version ordinateur" : "Version mobile")
    }

    func toggleBookmark(_ tab: BrowserTab) {
        let u = tab.webView?.url?.absoluteString ?? tab.urlString
        guard !u.isEmpty else { return }
        let was = store.isBookmarked(u)
        store.toggleBookmark(title: tab.title, url: u)
        showToast(was ? "Favori retiré" : "Ajouté aux favoris")
        objectWillChange.send()
    }

    func sharePage(_ tab: BrowserTab) {
        if let u = tab.webView?.url ?? URL(string: tab.urlString) { UIKitBridge.share([u]) }
    }

    func copyLink(_ tab: BrowserTab) {
        UIPasteboard.general.string = tab.webView?.url?.absoluteString ?? tab.urlString
        showToast("Lien copié")
    }

    func sharePDF(_ tab: BrowserTab) {
        guard let wv = tab.webView else { return }
        wv.createPDF(configuration: WKPDFConfiguration()) { [weak self] result in
            switch result {
            case .success(let data):
                let name = DownloadManager.cleanName(tab.displayTitle) + ".pdf"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
                do { try data.write(to: url, options: .atomic); UIKitBridge.share([url]) }
                catch { self?.showToast("PDF impossible") }
            case .failure:
                self?.showToast("PDF impossible")
            }
        }
    }

    func screenshotToPhotos(_ tab: BrowserTab) {
        guard let wv = tab.webView else { return }
        wv.takeSnapshot(with: WKSnapshotConfiguration()) { [weak self] img, _ in
            guard let img = img, let data = img.pngData() else { self?.showToast("Capture impossible"); return }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("capture-\(UUID().uuidString).png")
            do { try data.write(to: url) } catch { return }
            Task { @MainActor in
                do { try await TransferModel.saveToPhotos(url); self?.showToast("Capture ajoutée à Photos") }
                catch { self?.showToast("Photos : \(error.localizedDescription)") }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    func clearBrowsingData() {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: Date(timeIntervalSince1970: 0)) { }
        showToast("Cookies et cache effacés")
    }

    // MARK: - Messages des pages (caméra virtuelle, téléchargeur)

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let frame = message.frameInfo
        let wv = message.webView
        let body = message.body as? [String: Any] ?? [:]

        if message.name == VCamConfig.handlerName {
            let cmd = body["cmd"] as? String ?? ""
            if cmd == "need" {
                guard VCamConfig.current().enabled else { return }
                vcamFrame = frame
                vcamWebView = wv
                if !streaming, let w = wv { Task { @MainActor in await self.streamVideo(to: frame, in: w) } }
            } else if cmd == "state" {
                vcamState.zoom = (body["zoom"] as? NSNumber)?.doubleValue ?? 1
                vcamState.x = (body["x"] as? NSNumber)?.doubleValue ?? 0
                vcamState.y = (body["y"] as? NSNumber)?.doubleValue ?? 0
                vcamState.fit = body["fit"] as? String ?? "fit"
                persistTransform()
            }
            return
        }

        if message.name == MediaConfig.handlerName {
            let t = body["t"] as? String ?? ""
            if t == "cand" {
                guard let kindRaw = body["kind"] as? String, let kind = MediaKind(rawValue: kindRaw),
                      let url = body["url"] as? String, let w = wv, let tab = self.tab(for: w) else { return }
                let cand = MediaCandidate(
                    id: tab.id.uuidString + "|" + kindRaw + "|" + url, kind: kind, url: url,
                    title: body["title"] as? String ?? "",
                    page: body["page"] as? String ?? "",
                    size: (body["size"] as? NSNumber)?.intValue,
                    ref: body["ref"] as? String,
                    drm: body["drm"] as? Bool ?? false,
                    live: body["live"] as? Bool ?? false,
                    capture: body["capture"] as? Bool ?? false,
                    frame: frame, tab: tab.id)
                downloads.upsert(cand)
            } else if t == "chunk" {
                guard let job = body["job"] as? String, let track = body["track"] as? String,
                      let b64 = body["b64"] as? String else { return }
                downloads.receiveChunk(job: job, track: track, mime: body["mime"] as? String ?? "",
                                       index: (body["i"] as? NSNumber)?.intValue ?? 0, b64: b64)
            }
        }
    }

    private func streamVideo(to frame: WKFrameInfo, in webView: WKWebView) async {
        guard let handle = try? FileHandle(forReadingFrom: VCamStore.fileURL) else { return }
        streaming = true
        defer {
            streaming = false
            try? handle.close()
        }
        let chunk = 512 * 1024
        var index = 0
        while true {
            let data = handle.readData(ofLength: chunk)
            let last = data.count < chunk
            do {
                _ = try await webView.callAsyncJavaScript(
                    "window[fn](i, d, l); return 1;",
                    arguments: ["fn": VCamConfig.callbackName, "i": index, "d": data.base64EncodedString(), "l": last],
                    in: frame, contentWorld: .page)
            } catch {
                break
            }
            index += 1
            if last { break }
        }
    }

    func importVideo(_ item: PhotosPickerItem, quality: Int) async {
        vcamBusy = true
        vcamProgress = 0
        defer { vcamBusy = false }
        do {
            guard let picked = try await item.loadTransferable(type: PickedFile.self) else { throw UploadError.unreadable }
            defer { try? FileManager.default.removeItem(at: picked.url.deletingLastPathComponent()) }
            try await VCamStore.export(source: picked.url, height: quality) { [weak self] p in
                Task { @MainActor in self?.vcamProgress = p }
            }
            vcamInfo = await VCamStore.describe()
        } catch {
            vcamInfo = "Échec : \(error.localizedDescription)"
        }
    }

    func removeVideo() {
        VCamStore.remove()
        UserDefaults.standard.set(false, forKey: "vcamEnabled")
        vcamInfo = "Aucune vidéo choisie."
    }

    // MARK: - Commandes de la caméra virtuelle

    private func persistTransform() {
        let d = UserDefaults.standard
        d.set(vcamState.fit, forKey: "vcamFit")
        d.set(vcamState.zoom, forKey: "vcamZoom")
        d.set(vcamState.x, forKey: "vcamX")
        d.set(vcamState.y, forKey: "vcamY")
    }

    private func vcamCall(_ body: String, _ args: [String: Any] = [:]) {
        guard let frame = vcamFrame, let wv = vcamWebView else { return }
        var a = args
        a["api"] = VCamConfig.apiName
        wv.callAsyncJavaScript(body, arguments: a, in: frame, in: .page) { _ in }
    }

    func vcamRestart() { vcamCall("window[api].restart();") }
    func vcamToggle() { vcamCall("window[api].toggle();") }
    func vcamSeek(_ t: Double) { vcamCall("window[api].seek(t);", ["t": t]) }
    func vcamPreview(_ on: Bool) {
        vcamState.preview = on
        vcamCall("window[api].preview(on);", ["on": on])
    }
    func vcamSetLoop(_ on: Bool) {
        vcamState.loop = on
        UserDefaults.standard.set(on, forKey: "vcamLoop")
        vcamCall("window[api].setLoop(b);", ["b": on])
    }
    func vcamSet(fit: String? = nil, zoom: Double? = nil, x: Double? = nil, y: Double? = nil) {
        var o: [String: Any] = [:]
        if let fit = fit { vcamState.fit = fit; o["fit"] = fit }
        if let zoom = zoom { vcamState.zoom = zoom; o["zoom"] = zoom }
        if let x = x { vcamState.x = x; o["x"] = x }
        if let y = y { vcamState.y = y; o["y"] = y }
        persistTransform()
        vcamCall("window[api].set(o);", ["o": o])
    }

    func startVCamPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.pollVCam() }
        }
    }

    func stopVCamPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func pollVCam() async {
        guard let frame = vcamFrame, let wv = vcamWebView, !vcamSeeking else { return }
        guard let r = try? await wv.callAsyncJavaScript("return window[api].state();",
                                                        arguments: ["api": VCamConfig.apiName],
                                                        in: frame, contentWorld: .page),
              let d = r as? [String: Any] else { return }
        func num(_ k: String) -> Double { (d[k] as? NSNumber)?.doubleValue ?? 0 }
        var s = vcamState
        s.ready = d["ready"] as? Bool ?? false
        s.t = num("t"); s.d = num("d")
        s.paused = d["paused"] as? Bool ?? true
        s.loop = d["loop"] as? Bool ?? s.loop
        s.preview = d["preview"] as? Bool ?? false
        s.zoom = num("zoom"); s.x = num("x"); s.y = num("y")
        s.fit = d["fit"] as? String ?? "fit"
        if s != vcamState { vcamState = s }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        let tab = self.tab(for: webView)
        preferences.preferredContentMode = (tab?.desktop ?? false) ? .desktop : .mobile
        guard let url = navigationAction.request.url else { decisionHandler(.allow, preferences); return }
        let scheme = url.scheme?.lowercased() ?? ""

        if !["http", "https", "about", "blob", "data", "file"].contains(scheme) {
            if navigationAction.targetFrame?.isMainFrame ?? true { UIApplication.shared.open(url) }
            decisionHandler(.cancel, preferences)
            return
        }
        if scheme == "http", Prefs.httpsUpgrade, navigationAction.targetFrame?.isMainFrame ?? true,
           let host = url.host, !SiteInfo.isLocalHost(host), !httpFallback.contains(host) {
            var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            comps?.scheme = "https"
            if let up = comps?.url {
                upgraded[ObjectIdentifier(webView)] = url
                decisionHandler(.cancel, preferences)
                DispatchQueue.main.async { webView.load(URLRequest(url: up)) }
                return
            }
        }
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences)
            return
        }
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let h = navigationResponse.response as? HTTPURLResponse,
           (h.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased().contains("attachment") {
            decisionHandler(.download)
            return
        }
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let t = tab(for: webView) {
            downloads.resetCandidates(tab: t.id)
            t.failed = false
            lastY[t.id] = 0
        }
        if webView === vcamWebView {
            vcamFrame = nil
            vcamState.ready = false
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let t = tab(for: webView), let u = webView.url?.absoluteString { t.urlString = u }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
        upgraded[ObjectIdentifier(webView)] = nil
        guard let tab = self.tab(for: webView) else { return }
        if !tab.failed, let u = webView.url?.absoluteString, !tab.isPrivate {
            store.record(title: webView.title ?? "", url: u)
        }
        if tab.textScale != 100 { applyTextScale(tab) }
        if tab.id == activeID {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self, weak tab] in
                if let t = tab, t.id == self?.activeID { self?.captureSnapshot(t) }
            }
        }
        saveTabs()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain, ns.code != NSURLErrorCancelled else { return }
        // HTTPS impossible : on retombe sur HTTP pour ce site.
        if let original = upgraded[ObjectIdentifier(webView)] {
            upgraded[ObjectIdentifier(webView)] = nil
            if let h = original.host { httpFallback.insert(h) }
            webView.load(URLRequest(url: original))
            return
        }
        guard let tab = self.tab(for: webView) else { return }
        tab.failed = true
        let failing = (ns.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        let msg = ns.localizedDescription
        let html = BrowserModel.errorPage(message: msg, url: failing?.absoluteString ?? "")
        webView.loadHTMLString(html, baseURL: failing)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    static func errorPage(message: String, url: String) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        return """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1"><style>
        body{font-family:-apple-system,sans-serif;background:#0d0f14;color:#e8e8ee;display:flex;min-height:100vh;align-items:center;justify-content:center;margin:0;padding:24px;text-align:center}
        .c{max-width:420px}h1{font-size:22px;margin:0 0 8px}p{opacity:.7;line-height:1.5;word-break:break-word}
        a{display:inline-block;margin-top:18px;background:#3b82f6;color:#fff;padding:12px 22px;border-radius:14px;text-decoration:none;font-weight:600}
        .e{font-size:54px}
        </style></head><body><div class="c"><div class="e">🌐</div><h1>Impossible d'ouvrir la page</h1>
        <p>\(esc(message))</p><p>\(esc(url))</p><a href="javascript:location.reload()">Réessayer</a></div></body></html>
        """
    }

    // MARK: - WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let name = DownloadManager.cleanName((suggestedFilename as NSString).deletingPathExtension)
        let ext = (suggestedFilename as NSString).pathExtension
        let dest = TransferModel.uniqueURL(in: DownloadManager.folder, name: ext.isEmpty ? name : "\(name).\(ext)")
        downloadDest[ObjectIdentifier(download)] = dest
        showToast("Téléchargement : \(dest.lastPathComponent)")
        completionHandler(dest)
    }

    func downloadDidFinish(_ download: WKDownload) {
        if let dest = downloadDest[ObjectIdentifier(download)] {
            downloads.addFinished(title: dest.lastPathComponent, file: dest)
            showToast("Téléchargé : \(dest.lastPathComponent)")
        }
        downloadDest[ObjectIdentifier(download)] = nil
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadDest[ObjectIdentifier(download)] = nil
        showToast("Téléchargement échoué")
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        if let src = tab(for: webView), let u = navigationAction.request.url, u.absoluteString != "about:blank" {
            newTab(url: u, spaceID: src.spaceID)
        }
        return nil
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let t = tab(for: webView) { close(t) }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: frame.request.url?.host ?? "", message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        if !UIKitBridge.present(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: frame.request.url?.host ?? "", message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        if !UIKitBridge.present(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: frame.request.url?.host ?? "", message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { [weak a] _ in completionHandler(a?.textFields?.first?.text) })
        if !UIKitBridge.present(a) { completionHandler(nil) }
    }

    func webView(_ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let link = elementInfo.linkURL else { completionHandler(nil); return }
        let spaceID = tab(for: webView)?.spaceID
        let cfg = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(title: link.host ?? "", children: [
                UIAction(title: "Ouvrir", image: UIImage(systemName: "arrow.up.right.square")) { _ in
                    Task { @MainActor in self?.go(link) }
                },
                UIAction(title: "Ouvrir dans un nouvel onglet", image: UIImage(systemName: "plus.square.on.square")) { _ in
                    Task { @MainActor in self?.newTab(url: link, spaceID: spaceID) }
                },
                UIAction(title: "Ouvrir en arrière-plan", image: UIImage(systemName: "square.stack")) { _ in
                    Task { @MainActor in
                        self?.newTab(url: link, spaceID: spaceID, activate: false)
                        self?.showToast("Onglet ouvert en arrière-plan")
                    }
                },
                UIAction(title: "Copier le lien", image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = link.absoluteString
                },
                UIAction(title: "Partager", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    Task { @MainActor in UIKitBridge.share([link]) }
                }
            ])
        }
        completionHandler(cfg)
    }
}
