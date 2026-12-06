import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct SendView: View {
    @EnvironmentObject var model: TransferModel
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "8443"
    @AppStorage("token") private var token = ""
    @AppStorage("fingerprint") private var fingerprint = ""

    @State private var selection: [PhotosPickerItem] = []
    @State private var showImporter = false

    private var portNumber: Int { Int(port) ?? 8443 }
    private var isPaired: Bool { !fingerprint.isEmpty }

    var body: some View {
        NavigationStack {
            Form {
                if !isPaired {
                    Section {
                        Text("Associe d'abord ton PC dans l'onglet Réglages.")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Photos et vidéos") {
                    PhotosPicker(selection: $selection,
                                 matching: .any(of: [.images, .videos]),
                                 preferredItemEncoding: .current) {
                        Label("Choisir des photos / vidéos", systemImage: "photo.on.rectangle")
                    }
                    if !selection.isEmpty {
                        Text("\(selection.count) élément(s) sélectionné(s)")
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
                        .disabled(!isPaired || model.isBusy)
                    }
                }

                Section("Fichiers (tous types)") {
                    Button {
                        showImporter = true
                    } label: {
                        Label("Choisir des fichiers et envoyer", systemImage: "doc.on.doc")
                    }
                    .disabled(!isPaired || model.isBusy)
                    Text("Documents, PDF, archives, musique… depuis Fichiers, iCloud Drive, etc. Les dossiers ne sont pas pris en charge (utilise un .zip).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                StatusSection()
            }
            .navigationTitle("Envoyer")
            .onAppear { model.resetIfIdle() }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result, !urls.isEmpty {
                    Task {
                        await model.sendFiles(urls: urls, host: host, port: portNumber,
                                              token: token, fingerprint: fingerprint)
                    }
                }
            }
        }
    }
}
