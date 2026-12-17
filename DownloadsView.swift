import SwiftUI

struct DownloadsView: View {
    @ObservedObject var manager: DownloadManager
    @Environment(\.dismiss) private var dismiss
    @AppStorage("dlSniffer") private var sniffer = true
    @AppStorage("dlMSE") private var mse = false
    @AppStorage("dlAutoPhotos") private var autoPhotos = true
    @AppStorage("dlAccepted") private var accepted = false
    @State private var askAccept = false
    @State private var pending: MediaCandidate?
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if !sniffer {
                        Text("La détection est désactivée (réglages ci-dessous).")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if manager.visibleCandidates.isEmpty {
                        Text("Rien détecté pour l'instant. Lance la lecture de la vidéo sur la page, puis reviens ici.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(manager.visibleCandidates) { c in
                        Button { tryStart(c) } label: { row(c) }
                            .buttonStyle(.plain)
                    }
                } header: { Text("Médias détectés sur la page") }

                if !manager.jobs.isEmpty {
                    Section {
                        ForEach(manager.jobs) { j in jobRow(j) }
                    } header: {
                        HStack {
                            Text("Téléchargements")
                            Spacer()
                            Button("Effacer la liste") { manager.clearFinished() }.font(.caption)
                        }
                    }
                }

                Section {
                    Toggle("Détecter les médias des pages", isOn: $sniffer)
                    Toggle("Ajouter les vidéos à Photos", isOn: $autoPhotos)
                    Toggle("Capture avancée (lecteurs sans lien direct)", isOn: $mse)
                    if mse {
                        Text("Recharge la page, lance la vidéo depuis le début et laisse-la se charger en entier avant de télécharger. Consomme de la mémoire (limite 250 Mo).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } header: { Text("Réglages") } footer: {
                    Text("Fonctionne pour les contenus accessibles librement : fichiers directs, flux HLS (y compris chiffrés AES standard) et lecteurs web. Les contenus protégés (DRM : Netflix, Disney+, etc.), les directs et les flux de caméras ne sont pas pris en charge. Ne télécharge que ce que tu as le droit de copier. Fichiers : app Fichiers > PhoneToPC > Téléchargements.")
                }
            }
            .navigationTitle("Téléchargeur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { dismiss() } } }
            .confirmationDialog("Choisis la qualité", isPresented: Binding(
                get: { manager.choice != nil }, set: { if !$0 { manager.choice = nil } }),
                                titleVisibility: .visible, presenting: manager.choice) { ch in
                ForEach(ch.master.variants) { v in
                    Button(v.label) { manager.chooseVariant(ch, v) }
                }
                Button("Annuler", role: .cancel) { manager.choice = nil }
            }
            .alert("Avant de télécharger", isPresented: $askAccept) {
                Button("Je comprends") {
                    accepted = true
                    if let c = pending { manager.start(c) }
                    pending = nil
                }
                Button("Annuler", role: .cancel) { pending = nil }
            } message: {
                Text("Télécharge uniquement des contenus libres d'accès dont tu as le droit de faire une copie (les tiens, libres de droits, ou pour un usage privé autorisé). Respecte les conditions des sites et le droit d'auteur.")
            }
        }
    }

    private func tryStart(_ c: MediaCandidate) {
        if accepted { manager.start(c) } else { pending = c; askAccept = true }
    }

    private func row(_ c: MediaCandidate) -> some View {
        HStack(spacing: 10) {
            Image(systemName: c.drm ? "lock.fill" : (c.live ? "dot.radiowaves.left.and.right" : "arrow.down.circle.fill"))
                .font(.title2)
                .foregroundStyle(c.drm || c.live ? Color.secondary : Color.accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.displayName).lineLimit(2).font(.subheadline)
                let extra = c.drm ? "protégé (DRM)" : (c.live ? "direct" : (c.size.map { String(format: "%.0f Mo", Double($0) / 1_000_000) } ?? ""))
                Text([c.kind.label, c.host, extra].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }

    private func jobRow(_ j: DownloadJob) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(j.title).font(.subheadline).lineLimit(1)
                Spacer()
                switch j.status {
                case .running:
                    Button { manager.cancel(j.id) } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.borderless)
                case .done:
                    if let u = j.fileURL {
                        if ["mp4", "mov", "m4v"].contains(u.pathExtension.lowercased()) {
                            Button { manager.repairForPhotos(j.id) } label: { Image(systemName: "wand.and.stars") }
                                .buttonStyle(.borderless)
                        }
                        ShareLink(item: u) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.borderless)
                    }
                case .failed:
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            if j.status == .running { ProgressView(value: j.progress) }
            Text(j.detail).font(.caption).foregroundStyle(j.status == .failed ? .orange : .secondary)
        }
    }
}
