import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

/// Copie temporaire du fichier choisi (sans recompression) pour pouvoir l'envoyer en flux.
struct PickedFile: Transferable {
    let url: URL

    static func copy(_ received: ReceivedTransferredFile) throws -> PickedFile {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(received.file.lastPathComponent)
        try FileManager.default.copyItem(at: received.file, to: dest)
        return PickedFile(url: dest)
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try PickedFile.copy(received)
        }
        FileRepresentation(importedContentType: .image) { received in
            try PickedFile.copy(received)
        }
    }
}

@MainActor
final class TransferModel: ObservableObject {
    @Published var isBusy = false
    @Published var overall = 0.0
    @Published var status = ""
    @Published var pendingFingerprint: String?

    private let uploader = Uploader()

    func startPairing(host: String, port: Int) async {
        isBusy = true
        defer { isBusy = false }
        status = "Connexion au PC…"
        do {
            pendingFingerprint = try await uploader.fetchFingerprint(host: host, port: port)
            status = "Compare l'empreinte avec l'écran du PC."
        } catch {
            pendingFingerprint = nil
            status = "Connexion impossible : PC éteint, mauvaise IP, pare-feu ou récepteur non lancé."
        }
    }

    func confirmPairing(fingerprint: String, host: String, port: Int, token: String) async -> Bool {
        isBusy = true
        defer { isBusy = false }
        uploader.pinnedFingerprint = fingerprint
        do {
            try await uploader.checkToken(host: host, port: port, token: token)
            status = "PC associé ✓"
            return true
        } catch {
            status = (error as? UploadError)?.errorDescription ?? "Échec de la vérification."
            return false
        }
    }

    func send(items: [PhotosPickerItem], host: String, port: Int, token: String, fingerprint: String) async {
        guard !items.isEmpty else { return }
        isBusy = true
        overall = 0
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            isBusy = false
            UIApplication.shared.isIdleTimerDisabled = false
        }
        uploader.pinnedFingerprint = fingerprint

        var ok = 0
        var failed = 0
        var lastError = ""
        let total = Double(items.count)

        for (index, item) in items.enumerated() {
            status = "Envoi \(index + 1)/\(items.count)…"
            uploader.onProgress = { [weak self] p in
                Task { @MainActor in self?.overall = (Double(index) + p) / total }
            }
            do {
                guard let file = try await item.loadTransferable(type: PickedFile.self) else {
                    throw UploadError.unreadable
                }
                defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
                try await uploader.upload(fileURL: file.url, host: host, port: port, token: token)
                ok += 1
            } catch {
                failed += 1
                lastError = (error as? UploadError)?.errorDescription ?? error.localizedDescription
            }
            overall = Double(index + 1) / total
        }

        status = failed == 0
            ? "Terminé : \(ok) fichier(s) envoyé(s) ✓"
            : "Terminé : \(ok) envoyé(s), \(failed) échec(s). Dernière erreur : \(lastError)"
    }
}
