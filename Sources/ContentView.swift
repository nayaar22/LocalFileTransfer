import SwiftUI

/// Permet au navigateur (qui masque la barre d'onglets de l'app) de revenir aux autres écrans.
final class AppRouter: ObservableObject {
    @Published var tab = 0
}

struct ContentView: View {
    @StateObject private var model = TransferModel()
    @StateObject private var router = AppRouter()

    var body: some View {
        TabView(selection: $router.tab) {
            SendView()
                .tabItem { Label("Envoyer", systemImage: "arrow.up.circle.fill") }
                .tag(0)
            ReceiveView()
                .tabItem { Label("Recevoir", systemImage: "arrow.down.circle.fill") }
                .tag(1)
            BrowserView()
                .tabItem { Label("Navigateur", systemImage: "safari") }
                .tag(2)
            SettingsView()
                .tabItem { Label("Réglages", systemImage: "gearshape.fill") }
                .tag(3)
        }
        .environmentObject(model)
        .environmentObject(router)
    }
}

/// Barre de progression + message d'état partagés par les onglets.
struct StatusSection: View {
    @EnvironmentObject var model: TransferModel

    var body: some View {
        if model.isBusy || model.overall > 0 || !model.status.isEmpty {
            Section {
                if model.isBusy || model.overall > 0 {
                    ProgressView(value: model.overall)
                }
                if !model.status.isEmpty {
                    Text(model.status).font(.footnote)
                }
            }
        }
    }
}
