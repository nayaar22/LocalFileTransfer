import SwiftUI

struct ReceiveView: View {
    @EnvironmentObject var model: TransferModel
    @AppStorage("host") private var host = ""
    @AppStorage("port") private var port = "8443"
    @AppStorage("token") private var token = ""
    @AppStorage("fingerprint") private var fingerprint = ""
    @AppStorage("toPhotos") private var toPhotos = true

    @State private var selected = Set<String>()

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

                Section("Destination") {
                    Toggle("Photos et vidéos → app Photos", isOn: $toPhotos)
                    Text("Les autres fichiers (et les photos si l'option est coupée) arrivent dans Fichiers > Sur mon iPhone > Vers PC.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Disponible sur le PC") {
                    Button {
                        Task { await refresh() }
                    } label: {
                        Label("Actualiser la liste", systemImage: "arrow.clockwise")
                    }
                    .disabled(!isPaired || model.isBusy)

                    if !model.remoteFiles.isEmpty {
                        Button(selected.count == model.remoteFiles.count ? "Tout désélectionner" : "Tout sélectionner") {
                            if selected.count == model.remoteFiles.count {
                                selected.removeAll()
                            } else {
                                selected = Set(model.remoteFiles.map { $0.name })
                            }
                        }
                    }

                    ForEach(model.remoteFiles) { file in
                        Button {
                            if selected.contains(file.name) {
                                selected.remove(file.name)
                            } else {
                                selected.insert(file.name)
                            }
                        } label: {
                            HStack {
                                Image(systemName: selected.contains(file.name) ? "checkmark.circle.fill" : "circle")
                                VStack(alignment: .leading) {
                                    Text(file.name)
                                    Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                }

                if !model.remoteFiles.isEmpty {
                    Section {
                        Button {
                            let files = model.remoteFiles.filter { selected.contains($0.name) }
                            Task {
                                await model.receive(files: files, host: host, port: portNumber,
                                                    token: token, fingerprint: fingerprint,
                                                    toPhotos: toPhotos)
                                selected.removeAll()
                            }
                        } label: {
                            Label("Recevoir (\(selected.count))", systemImage: "arrow.down.circle.fill")
                        }
                        .disabled(selected.isEmpty || model.isBusy)
                    }
                }

                StatusSection()
            }
            .navigationTitle("Recevoir")
            .onAppear { model.resetIfIdle() }
            .task {
                if isPaired { await refresh() }
            }
        }
    }

    private func refresh() async {
        await model.refresh(host: host, port: portNumber, token: token, fingerprint: fingerprint)
        selected = selected.filter { name in model.remoteFiles.contains { $0.name == name } }
    }
}
