import SwiftUI
import WebKit

/// Un onglet. Sa page web n'est créée que lorsqu'on l'ouvre (onglets « en veille » = presque aucune mémoire).
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id: UUID
    var spaceID: UUID
    let isPrivate: Bool

    @Published var title: String
    @Published var urlString: String
    @Published var isLoading = false
    @Published var progress = 0.0
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var pinned: Bool
    @Published var snapshot: UIImage?
    @Published var desktop: Bool
    @Published var failed = false
    @Published var textScale = 100

    var webView: WKWebView?
    var pendingURL: URL?
    var lastActive = Date()
    var onScroll: ((BrowserTab, CGFloat) -> Void)?
    private var observers: [NSKeyValueObservation] = []

    init(id: UUID = UUID(), spaceID: UUID, url: String, title: String, pinned: Bool, isPrivate: Bool, desktop: Bool) {
        self.id = id
        self.spaceID = spaceID
        self.urlString = url
        self.title = title
        self.pinned = pinned
        self.isPrivate = isPrivate
        self.desktop = desktop
        super.init()
        if let u = URL(string: url), !url.isEmpty { pendingURL = u }
    }

    var isBlank: Bool { urlString.isEmpty && pendingURL == nil && webView == nil }

    var host: String { SiteInfo.displayHost(urlString) }

    var displayTitle: String {
        if !title.isEmpty { return title }
        if !host.isEmpty { return host }
        return "Nouvel onglet"
    }

    func attach(_ wv: WKWebView) {
        webView = wv
        observers = [
            wv.observe(\.title) { [weak self] w, _ in
                let t = w.title ?? ""
                DispatchQueue.main.async { if !t.isEmpty { self?.title = t } }
            },
            wv.observe(\.url) { [weak self] w, _ in
                let u = w.url?.absoluteString
                DispatchQueue.main.async { if let u = u, !u.isEmpty { self?.urlString = u } }
            },
            wv.observe(\.estimatedProgress) { [weak self] w, _ in
                let p = w.estimatedProgress
                DispatchQueue.main.async { self?.progress = p }
            },
            wv.observe(\.isLoading) { [weak self] w, _ in
                let v = w.isLoading
                DispatchQueue.main.async { self?.isLoading = v }
            },
            wv.observe(\.canGoBack) { [weak self] w, _ in
                let v = w.canGoBack
                DispatchQueue.main.async { self?.canGoBack = v }
            },
            wv.observe(\.canGoForward) { [weak self] w, _ in
                let v = w.canGoForward
                DispatchQueue.main.async { self?.canGoForward = v }
            },
            wv.scrollView.observe(\.contentOffset) { [weak self] sv, _ in
                guard let self = self else { return }
                let y = sv.contentOffset.y
                DispatchQueue.main.async { self.onScroll?(self, y) }
            }
        ]
    }

    /// Libère la page (onglet en veille) en gardant son adresse pour la rouvrir.
    func sleep() {
        if let u = webView?.url { pendingURL = u }
        observers.removeAll()
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView = nil
        isLoading = false
        progress = 0
    }
}
