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

    private func rebuildScripts() {
        userContent.removeAllUserScripts()
        // Lecteur "plein cadre" (monde isolé, après chargement)
        userContent.addUserScript(WKUserScript(source: BrowserScript.source,
                                               injectionTime: .atDocumentEnd,
                                               forMainFrameOnly: false,
                                               in: .defaultClient))
        // Caméra virtuelle (monde de la page, avant le script du site)
        let state = VCamConfig.current()
        if state.enabled {
            userContent.addUserScript(WKUserScript(source: VirtualCamScript.source(config: state.config),
                                                   injectionTime: .atDocumentStart,
                                                   forMainFrameOnly: false,
                                                   in: .page))
        }
        appliedKey = (state.enabled ? "on" : "off") + state.config.key
    }

    /// À appeler quand les réglages de la caméra virtuelle ont pu changer.
    func applyVirtualCamIfChanged() {
        let state = VCamConfig.current()
        let key = (state.enabled ? "on" : "off") + state.config.key
        guard key != appliedKey else { return }
        rebuildScripts()
        if webView.url != nil { webView.reload() }
    }

    // MARK: - Envoi de la vidéo à la page (par morceaux)

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == VCamConfig.handlerName,
              VCamConfig.current().enabled, !streaming else { return }
        let frame = message.frameInfo
        Task { @MainActor in await self.streamVideo(to: frame) }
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
