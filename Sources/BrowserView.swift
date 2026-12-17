import SwiftUI
import WebKit

/// État d'affichage des écrans du navigateur (feuilles ouvertes).
final class BrowserUI: ObservableObject {
    @Published var omnibox = false
    @Published var tabs = false
    @Published var history = false
    @Published var bookmarks = false
    @Published var settings = false
    @Published var downloads = false
    @Published var vcam = false
    @Published var vcamPanel = false
}

struct WebHost: UIViewRepresentable {
    let webView: WKWebView?
    let inset: CGFloat

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .clear
        v.clipsToBounds = true
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        guard let w = webView else {
            v.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        if w.superview !== v {
            v.subviews.forEach { $0.removeFromSuperview() }
            w.removeFromSuperview()
            w.frame = v.bounds
            w.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            v.addSubview(w)
        }
        if abs(w.scrollView.contentInset.bottom - inset) > 0.5 {
            w.scrollView.contentInset.bottom = inset
            w.scrollView.verticalScrollIndicatorInsets.bottom = inset
        }
    }
}

@MainActor
struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @StateObject private var ui = BrowserUI()
    @EnvironmentObject private var router: AppRouter
    @AppStorage("vcamEnabled") private var vcamOn = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Color(.systemBackground).ignoresSafeArea()
            if let tab = model.activeTab {
                TabContent(model: model, ui: ui, tab: tab)
                    .ignoresSafeArea(edges: .bottom)
                ChromeBar(model: model, ui: ui, tab: tab, vcamOn: vcamOn)
            }
            if let t = model.toast {
                Text(t)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThickMaterial, in: Capsule())
                    .shadow(radius: 6)
                    .padding(.bottom, 110)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: model.chromeHidden)
        .animation(.easeInOut(duration: 0.25), value: model.toast)
        .toolbar(.hidden, for: .tabBar)
        .onChange(of: ui.vcamPanel) { _, on in
            if on { model.startVCamPolling() } else { model.stopVCamPolling() }
        }
        .onDisappear { model.stopVCamPolling() }
        .fullScreenCover(isPresented: $ui.omnibox) { OmniboxView(model: model, store: model.store, ui: ui, router: router) }
        .fullScreenCover(isPresented: $ui.tabs) { TabSwitcherView(model: model, store: model.store, ui: ui) }
        .sheet(isPresented: $ui.history) { HistoryView(model: model, store: model.store) }
        .sheet(isPresented: $ui.bookmarks) { BookmarksView(model: model, store: model.store) }
        .sheet(isPresented: $ui.settings, onDismiss: { model.applyVirtualCamIfChanged() }) { BrowserSettingsView(model: model) }
        .sheet(isPresented: $ui.downloads, onDismiss: { model.applyVirtualCamIfChanged() }) { DownloadsView(manager: model.downloads) }
        .sheet(isPresented: $ui.vcam, onDismiss: { model.applyVirtualCamIfChanged() }) { VirtualCameraView(model: model) }
    }
}

/// Contenu de l'onglet : page d'accueil ou page web.
@MainActor
struct TabContent: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var ui: BrowserUI
    @ObservedObject var tab: BrowserTab

    var body: some View {
        if tab.isBlank {
            StartPageView(model: model, store: model.store, ui: ui, space: model.space(of: tab))
        } else {
            WebHost(webView: tab.webView, inset: model.chromeHidden ? 0 : 62)
        }
    }
}

/// Barre du bas : navigation, adresse, onglets, menu.
@MainActor
struct ChromeBar: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var ui: BrowserUI
    @ObservedObject var tab: BrowserTab
    let vcamOn: Bool

    var body: some View {
        if model.chromeHidden && !tab.isBlank {
            Button { model.chromeHidden = false } label: {
                Text(tab.host.isEmpty ? "Nova" : tab.host)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
            }
            .padding(.bottom, 6)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else {
            VStack(spacing: 6) {
                if ui.vcamPanel && vcamOn {
                    VCamPanel(model: model, onClose: { ui.vcamPanel = false })
                }
                if tab.isLoading {
                    ProgressView(value: max(tab.progress, 0.05))
                        .tint(model.space(of: tab).color)
                        .padding(.horizontal, 16)
                }
                HStack(spacing: 10) {
                    Button { tab.webView?.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!tab.canGoBack)
                    Button { tab.webView?.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!tab.canGoForward)
                    AddressPill(model: model, ui: ui, tab: tab)
                    TabsButton(model: model, ui: ui, tab: tab)
                    PageMenu(model: model, ui: ui, tab: tab, vcamOn: vcamOn)
                }
                .font(.title3)
                .padding(.horizontal, 12)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)
            .background(.ultraThinMaterial, ignoresSafeAreaEdges: .bottom)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

@MainActor
struct AddressPill: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var ui: BrowserUI
    @ObservedObject var tab: BrowserTab

    var body: some View {
        let host = SiteInfo.host(tab.urlString)
        let shieldOn = !host.isEmpty && model.isShieldOn(for: tab.host)
        HStack(spacing: 6) {
            if !tab.isBlank {
                Button { model.toggleShield(tab) } label: {
                    Image(systemName: shieldOn ? "shield.lefthalf.filled" : "shield.slash")
                        .font(.subheadline)
                        .foregroundStyle(shieldOn ? Color.green : Color.secondary)
                }
                .buttonStyle(.borderless)
            }
            Button { ui.omnibox = true } label: {
                HStack(spacing: 5) {
                    if !tab.isBlank {
                        Image(systemName: tab.urlString.hasPrefix("https") ? "lock.fill" : "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(tab.urlString.hasPrefix("https") ? Color.secondary : Color.orange)
                    }
                    Text(tab.isBlank ? "Rechercher ou saisir une adresse" : tab.host)
                        .font(.subheadline)
                        .lineLimit(1)
                        .foregroundStyle(tab.isBlank ? Color.secondary : Color.primary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !tab.isBlank {
                Button {
                    if tab.isLoading { tab.webView?.stopLoading() } else { tab.webView?.reload() }
                } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise").font(.subheadline)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(Color(.secondarySystemBackground), in: Capsule())
    }
}

@MainActor
struct TabsButton: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var ui: BrowserUI
    @ObservedObject var tab: BrowserTab

    var body: some View {
        Button {
            if let t = model.activeTab {
                model.captureSnapshot(t) { ui.tabs = true }
            } else {
                ui.tabs = true
            }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(model.space(of: tab).color, lineWidth: 2)
                    .frame(width: 25, height: 25)
                Text("\(model.tabs.filter { $0.spaceID == tab.spaceID }.count)")
                    .font(.caption2.bold())
            }
        }
        .contextMenu {
            Button { model.newTab() } label: { Label("Nouvel onglet", systemImage: "plus") }
            Button { model.close(tab) } label: { Label("Fermer cet onglet", systemImage: "xmark") }
            Button { model.reopenClosed() } label: { Label("Rouvrir l'onglet fermé", systemImage: "arrow.uturn.backward") }
                .disabled(model.recentlyClosed.isEmpty)
        }
    }
}

@MainActor
struct PageMenu: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var ui: BrowserUI
    @ObservedObject var tab: BrowserTab
    let vcamOn: Bool
    @EnvironmentObject private var router: AppRouter
    @AppStorage("bLocOn") private var locOn = false

    var body: some View {
        let hasPage = !tab.isBlank
        let url = tab.webView?.url?.absoluteString ?? tab.urlString
        let marked = model.store.isBookmarked(url)
        Menu {
            if hasPage {
                Button { model.toggleBookmark(tab) } label: {
                    Label(marked ? "Retirer des favoris" : "Ajouter aux favoris", systemImage: marked ? "star.slash" : "star")
                }
                Button { model.sharePage(tab) } label: { Label("Partager", systemImage: "square.and.arrow.up") }
                Button { model.findInPage(tab) } label: { Label("Rechercher dans la page", systemImage: "magnifyingglass") }
                Menu {
                    Button { model.readerMode(tab) } label: { Label("Mode lecture", systemImage: "doc.plaintext") }
                    Button { model.toggleDark(tab) } label: { Label(model.isDark(tab) ? "Mode sombre : activé" : "Mode sombre pour ce site", systemImage: "moon.fill") }
                    Button { model.cleanPage(tab) } label: { Label("Nettoyer la page", systemImage: "sparkles") }
                    Button { model.unlockSelection(tab) } label: { Label("Débloquer la copie", systemImage: "text.cursor") }
                    Button { model.changeTextSize(tab, by: 10) } label: { Label("Texte plus grand", systemImage: "textformat.size.larger") }
                    Button { model.changeTextSize(tab, by: -10) } label: { Label("Texte plus petit", systemImage: "textformat.size.smaller") }
                    Button { model.toggleDesktop(tab) } label: { Label(tab.desktop ? "Version mobile" : "Version ordinateur", systemImage: tab.desktop ? "iphone" : "desktopcomputer") }
                    Button { model.togglePin(tab) } label: { Label(tab.pinned ? "Désépingler l'onglet" : "Épingler l'onglet", systemImage: tab.pinned ? "pin.slash" : "pin") }
                    Button { model.copyLink(tab) } label: { Label("Copier le lien", systemImage: "link") }
                    Button { model.sharePDF(tab) } label: { Label("Page en PDF", systemImage: "doc.richtext") }
                    Button { model.screenshotToPhotos(tab) } label: { Label("Capture dans Photos", systemImage: "camera.viewfinder") }
                } label: { Label("Outils de la page", systemImage: "wrench.and.screwdriver") }
                Button { ui.downloads = true } label: { Label("Téléchargeur", systemImage: "arrow.down.circle") }
            }
            Button {
                locOn.toggle()
                model.applyVirtualCamIfChanged()
            } label: {
                Label(locOn ? "Localisation : \(Geo.placeName) (activée)" : "Localisation : désactivée", systemImage: locOn ? "location.fill" : "location.slash")
            }
            if vcamOn {
                Button { ui.vcamPanel.toggle() } label: {
                    Label(ui.vcamPanel ? "Masquer les commandes caméra" : "Commandes caméra virtuelle", systemImage: "film")
                }
            }
            Menu {
                Button { ui.vcam = true } label: { Label("Réglages caméra virtuelle", systemImage: "film.stack") }
                Button { ui.settings = true } label: { Label("Réglages du navigateur", systemImage: "slider.horizontal.3") }
                Button { ui.bookmarks = true } label: { Label("Favoris", systemImage: "star") }
                Button { ui.history = true } label: { Label("Historique", systemImage: "clock") }
                Button { router.tab = 0 } label: { Label("Retour à Envoyer / Recevoir", systemImage: "arrow.left.arrow.right") }
            } label: { Label("Navigateur", systemImage: "safari") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }
}
