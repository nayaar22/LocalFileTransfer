import SwiftUI
import PhotosUI

struct ContentView: View {
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "8443"
    @AppStorage("token") private var token = ""
    @AppStorage("fingerprint") private var fingerprint = ""

    @StateObject private var model = TransferModel()
    @State private var selection: [PhotosPickerItem] = []

    private var portNumber: Int { Int(port) ?? 8443 }
    private var isPaired: Bool { !fingerprint.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                Section("Mon PC") {
                    TextField("Adresse IP du PC (ex. 192.168.1.20)", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Port", text: $port)
                        .keyboardType(.numberPad)
                    SecureField("Code d'accès (affiché sur le PC)", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(isPaired ? "Ré-associer ce PC" : "Associer ce PC") {
                        Task { await model.startPairing(host: host, port: portNumber) }
                    }
                    .disabled(host.isEmpty || token.isEmpty || model.isBusy)
                    if isPaired {
                        Label("PC associé", systemImage: "checkmark.shield.fill")
                            .foregroundStyle(.green)
                    }
                }

                if let fp = model.pendingFingerprint {
                    Section("Vérifie l'empreinte du PC") {
                        Text(grouped(fp))
                            .font(.system(.footnote, design: .monospaced))
                            .textSelection(.enabled)
                        Text("Elle doit être identique à celle affichée dans la fenêtre du récepteur sur le PC.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button("Identique, associer") {
                            Task {
                                if await model.confirmPairing(fingerprint: fp, host: host,
                                                              port: portNumber, token: token) {
                                    fingerprint = fp
                                }
                                model.pendingFingerprint = nil
                            }
                        }
                        Button("Annuler", role: .cancel) { model.pendingFingerprint = nil }
                    }
                }

                Section("Envoi") {
                    PhotosPicker(selection: $selection,
                                 matching: .any(of: [.images, .videos]),
                                 preferredItemEncoding: .current) {
                        Label("Choisir des photos / vidéos", systemImage: "photo.on.rectangle")
                    }
                    if !selection.isEmpty {
                        Text("\(selection.count) élément(s) sélectionné(s)")
                    }
                    Button {
                        let items = selection
                        Task {
                            await model.send(items: items, host: host, port: portNumber,
                                             token: token, fingerprint: fingerprint)
                            selection = []
                        }
                    } label: {
                        Label("Envoyer vers le PC", systemImage: "paperplane.fill")
                    }
                    .disabled(selection.isEmpty || !isPaired || model.isBusy)

                    if model.isBusy || model.overall > 0 {
                        ProgressView(value: model.overall)
                    }
                    if !model.status.isEmpty {
                        Text(model.status).font(.footnote)
                    }
                }

                Section {
                    Text("Garde l'app ouverte pendant l'envoi. iPhone et PC doivent être sur le même Wi-Fi.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Vers PC")
        }
    }

    private func grouped(_ s: String) -> String {
        let chars = Array(s)
        return stride(from: 0, to: chars.count, by: 4)
            .map { String(chars[$0..<min($0 + 4, chars.count)]) }
            .joined(separator: " ")
    }
}
