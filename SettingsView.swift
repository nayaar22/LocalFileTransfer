import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: TransferModel
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "8443"
    @AppStorage("token") private var token = ""
    @AppStorage("fingerprint") private var fingerprint = ""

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
                        Text(groupedFingerprint(fp))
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

                StatusSection()

                Section {
                    Text("Garde l'app ouverte pendant les transferts. iPhone et PC doivent être sur le même Wi-Fi.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Réglages")
        }
    }
}
