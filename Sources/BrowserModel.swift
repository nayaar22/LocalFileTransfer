import SwiftUI
import WebKit
import PhotosUI
import AVFoundation

final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    private let userContent: WKUserContentController

    @Published var addressText = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var desktopMode = UserDefaults.standard.bool(forKey: "desktopMode")

    // Caméra virtuelle
    @Published var vcamBusy = false
    @Published var vcamProgress = 0.0
    @Published var vcamInfo = ""

    // Contrôles de la caméra virtuelle (état lu dans la page)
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
    private var pollTimer: Timer?
    private var mobileUA = ""

    // Téléchargeur
    let downloads = DownloadManager()

    private var observers: [NSKeyValueObservation] = []
    private var started = false
    private var appliedKey = ""
    private var streaming = false

    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsPictureInPictureMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let uc = WKUserContentController()
        cfg.userContentController = uc
        userContent = uc

        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = desktopMode ? Self.desktopUA : nil

        userContent.add(self, name: VCamConfig.handlerName)
        userContent.add(self, name: MediaConfig.handlerName)
        Task { @MainActor in
            self.downloads.webView = self.webView
            if self.desktopMode { self.downloads.userAgent = Self.desktopUA }
            if let ua = try? await self.webView.evaluateJavaScript("navigator.userAgent") as? String {
                self.mobileUA = ua
                self.downloads.userAgent = self.desktopMode ? Self.desktopUA : ua
            }
        }
        rebuildScripts()
        try? AVAudioSession.sharedInstance().setCategory(.playback)

        observers = [
            webView.observe(\.canGoBack) { [weak self] wv, _ in
                let v = wv.canGoBack
                DispatchQueue.main.async { self?.canGoBack = v }
            },
            webView.observe(\.canGoForward) { [weak self] wv, _ in
                let v = wv.canGoForward
                DispatchQueue.main.async { self?.canGoForward = v }
            },
            webView.observe(\.isLoading) { [weak self] wv, _ in
                let v = wv.isLoading
                DispatchQueue.main.async { self?.isLoading = v }
            },
            webView.observe(\.url) { [weak self] wv, _ in
                let u = wv.url?.absoluteString
                DispatchQueue.main.async { if let u = u { self?.addressText = u } }
            }
        ]
        Task { @MainActor in self.vcamInfo = await VCamStore.describe() }
    }

    // MARK: - Scripts injectés

    private func currentKey() -> String {
        let state = VCamConfig.current()
        return (state.enabled ? "on" : "off") + state.config.key + "#" + MediaConfig.key
    }

    private func rebuildScripts() {
        userContent.removeAllUserScripts()
        // Lecteur "plein cadre" (monde isolé, après chargement)
        userContent.addUserScript(WKUserScript(source: BrowserScript.source,
                                               injectionTime: .atDocumentEnd,
                                               forMainFrameOnly: false,
                                               in: .defaultClient))
        // Détection des médias (monde de la page, pour voir les requêtes du lecteur)
        if MediaConfig.snifferEnabled {
            userContent.addUserScript(WKUserScript(source: MediaSnifferScript.source(config: MediaConfig.payload()),
                                                   injectionTime: .atDocumentStart,
                                                   forMainFrameOnly: false,
                                                   in: .page))
        }
        // Caméra virtuelle (monde de la page, avant le script du site)
        let state = VCamConfig.current()
        if state.enabled {
            userContent.addUserScript(WKUserScript(source: VirtualCamScript.source(config: state.config),
                                                   injectionTime: .atDocumentStart,
                                                   forMainFrameOnly: false,
                                                   in: .page))
        }
        appliedKey = currentKey()
    }

    /// À appeler quand les réglages (caméra virtuelle, téléchargeur) ont pu changer.
    func applyVirtualCamIfChanged() {
        guard currentKey() != appliedKey else { return }
        rebuildScripts()
        if webView.url != nil { webView.reload() }
    }

    // MARK: - Envoi de la vidéo à la page (par morceaux)

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        let frame = message.frameInfo
        let body = message.body as? [String: Any] ?? [:]

        if message.name == VCamConfig.handlerName {
            let cmd = body["cmd"] as? String ?? ""
            if cmd == "need" {
                guard VCamConfig.current().enabled else { return }
                Task { @MainActor in
                    self.vcamFrame = frame
                    if !self.streaming { await self.streamVideo(to: frame) }
                }
            } else if cmd == "state" {
                let z = (body["zoom"] as? NSNumber)?.doubleValue ?? 1
                let x = (body["x"] as? NSNumber)?.doubleValue ?? 0
                let y = (body["y"] as? NSNumber)?.doubleValue ?? 0
                let f = body["fit"] as? String ?? "fit"
                Task { @MainActor in
                    self.vcamState.zoom = z; self.vcamState.x = x; self.vcamState.y = y; self.vcamState.fit = f
                    self.persistTransform()
                }
            }
            return
        }

        if message.name == MediaConfig.handlerName {
            let t = body["t"] as? String ?? ""
            if t == "cand" {
                guard let kindRaw = body["kind"] as? String, let kind = MediaKind(rawValue: kindRaw),
                      let url = body["url"] as? String else { return }
                let cand = MediaCandidate(
                    id: kindRaw + "|" + url, kind: kind, url: url,
                    title: body["title"] as? String ?? "",
                    page: body["page"] as? String ?? "",
                    size: (body["size"] as? NSNumber)?.intValue,
                    ref: body["ref"] as? String,
                    drm: body["drm"] as? Bool ?? false,
                    live: body["live"] as? Bool ?? false,
                    capture: body["capture"] as? Bool ?? false,
                    frame: frame)
                Task { @MainActor in self.downloads.upsert(cand) }
            } else if t == "chunk" {
                guard let job = body["job"] as? String, let track = body["track"] as? String,
                      let b64 = body["b64"] as? String else { return }
                let mime = body["mime"] as? String ?? ""
                let i = (body["i"] as? NSNumber)?.intValue ?? 0
                Task { @MainActor in
                    self.downloads.receiveChunk(job: job, track: track, mime: mime, index: i, b64: b64)
                }
            }
        }
    }

    // MARK: - Commandes de la caméra virtuelle

    private func persistTransform() {
        let d = UserDefaults.standard
        d.set(vcamState.fit, forKey: "vcamFit")
        d.set(vcamState.zoom, forKey: "vcamZoom")
        d.set(vcamState.x, forKey: "vcamX")
        d.set(vcamState.y, forKey: "vcamY")
    }

    @MainActor
    private func vcamCall(_ body: String, _ args: [String: Any] = [:]) {
        guard let frame = vcamFrame else { return }
        var a = args
        a["api"] = VCamConfig.apiName
        webView.callAsyncJavaScript(body, arguments: a, in: frame, in: .page) { _ in }
    }

    @MainActor func vcamRestart() { vcamCall("window[api].restart();") }
    @MainActor func vcamToggle() { vcamCall("window[api].toggle();") }
    @MainActor func vcamSeek(_ t: Double) { vcamCall("window[api].seek(t);", ["t": t]) }
    @MainActor func vcamPreview(_ on: Bool) {
        vcamState.preview = on
        vcamCall("window[api].preview(on);", ["on": on])
    }
    @MainActor func vcamSetLoop(_ on: Bool) {
        vcamState.loop = on
        UserDefaults.standard.set(on, forKey: "vcamLoop")
        vcamCall("window[api].setLoop(b);", ["b": on])
    }
    @MainActor func vcamSet(fit: String? = nil, zoom: Double? = nil, x: Double? = nil, y: Double? = nil) {
        var o: [String: Any] = [:]
        if let fit { vcamState.fit = fit; o["fit"] = fit }
        if let zoom { vcamState.zoom = zoom; o["zoom"] = zoom }
        if let x { vcamState.x = x; o["x"] = x }
        if let y { vcamState.y = y; o["y"] = y }
        persistTransform()
        vcamCall("window[api].set(o);", ["o": o])
    }

    /// Relit l'état de lecture dans la page tant que le panneau est affiché.
    @MainActor
    func startVCamPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.pollVCam() }
        }
    }

    @MainActor
    func stopVCamPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    @MainActor
    private func pollVCam() async {
        guard let frame = vcamFrame, !vcamSeeking else { return }
        guard let r = try? await webView.callAsyncJavaScript("return window[api].state();",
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

    @MainActor
    private func streamVideo(to frame: WKFrameInfo) async {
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
                    arguments: ["fn": VCamConfig.callbackName, "i": index,
                                "d": data.base64EncodedString(), "l": last],
                    in: frame,
                    contentWorld: .page)
            } catch {
                break   // la page a changé : on arrête
            }
            index += 1
            if last { break }
        }
    }

    @MainActor
    func importVideo(_ item: PhotosPickerItem, quality: Int) async {
        vcamBusy = true
        vcamProgress = 0
        defer { vcamBusy = false }
        do {
            guard let picked = try await item.loadTransferable(type: PickedFile.self) else {
                throw UploadError.unreadable
            }
            defer { try? FileManager.default.removeItem(at: picked.url.deletingLastPathComponent()) }
            try await VCamStore.export(source: picked.url, height: quality) { [weak self] p in
                Task { @MainActor in self?.vcamProgress = p }
            }
            vcamInfo = await VCamStore.describe()
        } catch {
            vcamInfo = "Échec : \(error.localizedDescription)"
        }
    }

    @MainActor
    func removeVideo() {
        VCamStore.remove()
        UserDefaults.standard.set(false, forKey: "vcamEnabled")
        vcamInfo = "Aucune vidéo choisie."
    }

    // MARK: - Navigation

    func startIfNeeded() {
        guard !started else { return }
        started = true
        if let last = UserDefaults.standard.string(forKey: "lastURL"), !last.isEmpty {
            load(last)
        }
    }

    func load(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var s = t
        let lower = t.lowercased()
        if !(lower.hasPrefix("http://") || lower.hasPrefix("https://")) {
            if t.contains(".") && !t.contains(" ") {
                s = "https://" + t
            } else {
                let q = t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? t
                s = "https://duckduckgo.com/?q=" + q
            }
        }
        if let url = URL(string: s) {
            webView.load(URLRequest(url: url))
        }
    }

    func setDesktop(_ on: Bool) {
        desktopMode = on
        UserDefaults.standard.set(on, forKey: "desktopMode")
        webView.customUserAgent = on ? Self.desktopUA : nil
        downloads.userAgent = on ? Self.desktopUA : mobileUA
        webView.reload()
    }

    func clearData() {
        let store = WKWebsiteDataStore.default()
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                         modifiedSince: Date(timeIntervalSince1970: 0)) { }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = desktopMode ? .desktop : .mobile
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        Task { @MainActor in
            self.downloads.resetCandidates()
            self.vcamFrame = nil
            self.vcamState.ready = false
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let u = webView.url?.absoluteString {
            UserDefaults.standard.set(u, forKey: "lastURL")
        }
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }
}
