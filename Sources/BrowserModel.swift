import SwiftUI
import WebKit
import AVFoundation

final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView

    @Published var addressText = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var desktopMode = UserDefaults.standard.bool(forKey: "desktopMode")

    private var observers: [NSKeyValueObservation] = []
    private var started = false

    private static let desktopUA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

    override init() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.allowsPictureInPictureMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        // Le lecteur "plein cadre" est injecté dans toutes les pages et tous les cadres (iframes).
        let script = WKUserScript(source: BrowserScript.source,
                                  injectionTime: .atDocumentEnd,
                                  forMainFrameOnly: false,
                                  in: .defaultClient)
        cfg.userContentController.addUserScript(script)

        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.customUserAgent = desktopMode ? Self.desktopUA : nil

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
    }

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

    /// Les liens qui s'ouvrent dans un nouvel onglet s'ouvrent dans la même vue.
    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }

    /// Caméra / micro : l'iPhone demande toujours l'autorisation avant.
    func webView(_ webView: WKWebView,
                 requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo,
                 type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.prompt)
    }
}
