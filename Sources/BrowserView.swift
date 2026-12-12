import SwiftUI
import WebKit

struct WebContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct BrowserView: View {
    @StateObject private var model = BrowserModel()
    @FocusState private var addressFocused: Bool
    @AppStorage("vcamEnabled") private var vcamOn = false
    @State private var showVCam = false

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
                if vcamOn {
                    Button { showVCam = true } label: {
                        Label("Cam. virtuelle", systemImage: "film")
                            .font(.caption.bold())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color.orange.opacity(0.9))
                            .foregroundStyle(.white)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            WebContainer(webView: model.webView)

            HStack(spacing: 28) {
                Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!model.canGoBack)
                Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!model.canGoForward)
                Button { model.webView.reload() } label: { Image(systemName: "arrow.clockwise") }
                Spacer()
                Menu {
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
        .sheet(isPresented: $showVCam, onDismiss: { model.applyVirtualCamIfChanged() }) {
            VirtualCameraView(model: model)
        }
    }
}
