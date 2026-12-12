import SwiftUI

struct ContentView: View {
    @StateObject private var model = TransferModel()

    var body: some View {
        TabView {
            SendView()
                .tabItem { Label("Envoyer", systemImage: "arrow.up.circle.fill") }
            ReceiveView()
                .tabItem { Label("Recevoir", systemImage: "arrow.down.circle.fill") }
            BrowserView()
                .tabItem { Label("Navigateur", systemImage: "safari") }
            SettingsView()
                .tabItem { Label("Réglages", systemImage: "gearshape.fill") }
        }
        .environmentObject(model)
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
