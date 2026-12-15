import SwiftUI
import WebKit

struct WebContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Bouton de téléchargement avec le nombre de médias détectés.
struct DownloadButton: View {
    @ObservedObject var manager: DownloadManager
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "arrow.down.circle")
                    .font(.title3)
                    .padding(4)
                let n = manager.candidates.filter { !$0.drm }.count
                if n > 0 {
                    Text("\(min(n, 99))")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .background(Color.red)
                        .clipShape(Capsule())
                }
            }
        }
    }
}

struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @FocusState private var addressFocused: Bool
    @AppStorage("vcamEnabled") private var vcamOn = false
    @State private var showVCam = false
    @State private var showDownloads = false
    @State private var showPanel = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                TextField("Adresse ou recherche", text: $model.addressText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.webSearch)
                    .submitLabel(.go)
                    .focused($addressFocused)
                    .onSubmit {
                        model.load(model.addressText)
                        addressFocused = false
                    }
                    .padding(8)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                if model.isLoading {
                    ProgressView()
                }
                DownloadButton(manager: model.downloads) { showDownloads = true }
                if vcamOn {
                    Button { showPanel.toggle() } label: {
                        Label("Cam. virtuelle", systemImage: "film")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(showPanel ? Color.orange : Color.orange.opacity(0.75))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            WebContainer(webView: model.webView)
                .overlay(alignment: .bottom) {
                    if showPanel && vcamOn {
                        VCamPanel(model: model).padding(.bottom, 6)
                    }
                }

            HStack(spacing: 28) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!model.canGoBack)
                Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!model.canGoForward)
                Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
                Menu {
                    Button { showDownloads = true } label: {
                        Label("Téléchargeur…", systemImage: "arrow.down.circle")
                    }
                    Button { showVCam = true } label: {
                        Label("Caméra virtuelle…", systemImage: "film")
                    }
                    Toggle("Version ordinateur", isOn: Binding(
                        get: { model.desktopMode },
                        set: { model.setDesktop($0) }))
                    Button("Effacer les données de navigation", role: .destructive) {
                        model.clearData()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
            .font(.title3)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
        }
        .onAppear { model.startIfNeeded() }
        .onChange(of: showPanel) { _, on in
            if on { model.startVCamPolling() } else { model.stopVCamPolling() }
        }
        .onDisappear { model.stopVCamPolling() }
        .sheet(isPresented: $showVCam, onDismiss: { model.applyVirtualCamIfChanged() }) {
            VirtualCameraView(model: model)
        }
        .sheet(isPresented: $showDownloads, onDismiss: { model.applyVirtualCamIfChanged() }) {
            DownloadsView(manager: model.downloads)
        }
    }
}
