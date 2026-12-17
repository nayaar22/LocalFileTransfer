import SwiftUI
import PhotosUI
import Photos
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

func groupedFingerprint(_ s: String) -> String {
    let chars = Array(s)
    return stride(from: 0, to: chars.count, by: 4)
        .map { String(chars[$0..<min($0 + 4, chars.count)]) }
        .joined(separator: " ")
}

@MainActor
final class TransferModel: ObservableObject {
    @Published var isBusy = false
    @Published var overall = 0.0
    @Published var status = ""
    @Published var pendingFingerprint: String?
    @Published var remoteFiles: [RemoteFile] = []

    private let uploader = Uploader()
    private let downloader = Downloader()

    // MARK: - Utilitaires

    func resetIfIdle() {
        if !isBusy {
            overall = 0
            status = ""
        }
    }

    private func begin() {
        isBusy = true
        overall = 0
        UIApplication.shared.isIdleTimerDisabled = true
    }

    private func end() {
        isBusy = false
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func message(for error: Error) -> String {
        if let e = error as? UploadError { return e.errorDescription ?? "Erreur." }
        return error.localizedDescription
    }

    // MARK: - Association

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

    // MARK: - Envoi (photos / vidéos)

    func send(items: [PhotosPickerItem], host: String, port: Int, token: String,
              fingerprint: String, options: SendOptions = SendOptions()) async {
        guard !items.isEmpty else { return }
        begin()
        defer { end() }
        uploader.pinnedFingerprint = fingerprint

        var ok = 0
        var failed = 0
        var lastError = ""
        var shrunk = 0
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
                var uploadURL = file.url
                var converted: URL?
                if options.needsImageWork {
                    status = "Optimisation de l'image \(index + 1)/\(items.count)…"
                    let src = file.url
                    let prepared = try await Task.detached(priority: .userInitiated) {
                        try ImageConverter.prepare(of: src, options: options)
                    }.value
                    if let p = prepared {
                        uploadURL = p.url
                        converted = p.url
                        if p.shrunk { shrunk += 1 }
                    }
                }
                defer {
                    if let c = converted { try? FileManager.default.removeItem(at: c.deletingLastPathComponent()) }
                }
                try await uploader.upload(fileURL: uploadURL, host: host, port: port, token: token)
                ok += 1
            } catch {
                failed += 1
                lastError = message(for: error)
            }
            overall = Double(index + 1) / total
        }
        status = summary(ok: ok, failed: failed, lastError: lastError, verb: "envoyé(s)")
                + shrinkNote(shrunk, options)
    }

    // MARK: - Envoi (fichiers de tout type)

    func sendFiles(urls: [URL], host: String, port: Int, token: String,
                   fingerprint: String, options: SendOptions = SendOptions()) async {
        guard !urls.isEmpty else { return }
        begin()
        defer { end() }
        uploader.pinnedFingerprint = fingerprint

        var ok = 0
        var failed = 0
        var lastError = ""
        var shrunk = 0
        let total = Double(urls.count)

        for (index, url) in urls.enumerated() {
            status = "Envoi \(index + 1)/\(urls.count) : \(url.lastPathComponent)"
            uploader.onProgress = { [weak self] p in
                Task { @MainActor in self?.overall = (Double(index) + p) / total }
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
                if isDir { throw UploadError.folder }
                var uploadURL = url
                var converted: URL?
                if options.needsImageWork {
                    status = "Optimisation de l'image \(index + 1)/\(urls.count)…"
                    let src = url
                    let prepared = try await Task.detached(priority: .userInitiated) {
                        try ImageConverter.prepare(of: src, options: options)
                    }.value
                    if let p = prepared {
                        uploadURL = p.url
                        converted = p.url
                        if p.shrunk { shrunk += 1 }
                    }
                }
                defer {
                    if let c = converted { try? FileManager.default.removeItem(at: c.deletingLastPathComponent()) }
                }
                try await uploader.upload(fileURL: uploadURL, host: host, port: port, token: token)
                ok += 1
            } catch {
                failed += 1
                lastError = message(for: error)
            }
            overall = Double(index + 1) / total
        }
        status = summary(ok: ok, failed: failed, lastError: lastError, verb: "envoyé(s)")
                + shrinkNote(shrunk, options)
    }

    private func shrinkNote(_ n: Int, _ options: SendOptions) -> String {
        n > 0 ? " — \(n) image(s) réduite(s) sous \(String(format: "%.1f", options.maxMB)) Mo" : ""
    }

    private func summary(ok: Int, failed: Int, lastError: String, verb: String) -> String {
        failed == 0
            ? "Terminé : \(ok) fichier(s) \(verb) ✓"
            : "Terminé : \(ok) \(verb), \(failed) échec(s). Dernière erreur : \(lastError)"
    }

    // MARK: - Réception (PC -> iPhone)

    func refresh(host: String, port: Int, token: String, fingerprint: String) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        uploader.pinnedFingerprint = fingerprint
        do {
            remoteFiles = try await uploader.listFiles(host: host, port: port, token: token)
            status = remoteFiles.isEmpty
                ? "Aucun fichier dans le dossier « Pour_iPhone » du PC."
                : "\(remoteFiles.count) fichier(s) disponible(s)."
        } catch {
            status = (error as? UploadError)?.errorDescription
                ?? "Connexion impossible : PC éteint, mauvaise IP, pare-feu ou récepteur non lancé."
        }
    }

    func receive(files: [RemoteFile], host: String, port: Int, token: String,
                 fingerprint: String, toPhotos: Bool) async {
        guard !files.isEmpty else { return }
        begin()
        defer { end() }
        downloader.pinnedFingerprint = fingerprint

        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        var ok = 0
        var failed = 0
        var inPhotos = 0
        var lastError = ""
        let total = Double(files.count)

        for (index, file) in files.enumerated() {
            status = "Réception \(index + 1)/\(files.count) : \(file.name)"
            downloader.onProgress = { [weak self] p in
                Task { @MainActor in self?.overall = (Double(index) + p) / total }
            }
            let dest = Self.uniqueURL(in: docs, name: (file.name as NSString).lastPathComponent)
            do {
                try await downloader.download(host: host, port: port, token: token,
                                              name: file.name, to: dest)
                ok += 1
                if toPhotos && Self.isMedia(dest) {
                    do {
                        try await Self.saveToPhotos(dest)
                        try? FileManager.default.removeItem(at: dest)
                        inPhotos += 1
                    } catch {
                        // Échec Photos : le fichier reste disponible dans l'app Fichiers.
                    }
                }
            } catch {
                failed += 1
                lastError = message(for: error)
            }
            overall = Double(index + 1) / total
        }

        var text = "Terminé : \(ok) reçu(s)"
        if inPhotos > 0 { text += " (dont \(inPhotos) dans Photos)" }
        text += failed == 0 ? " ✓" : ", \(failed) échec(s). Dernière erreur : \(lastError)"
        status = text
    }

    static func uniqueURL(in dir: URL, name: String) -> URL {
        let clean = name.isEmpty ? "fichier" : name
        var candidate = dir.appendingPathComponent(clean)
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let newName = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            candidate = dir.appendingPathComponent(newName)
            n += 1
        }
        return candidate
    }

    static func isMedia(_ url: URL) -> Bool {
        let media = ["jpg", "jpeg", "png", "heic", "heif", "gif", "tiff", "bmp", "mov", "mp4", "m4v"]
        return media.contains(url.pathExtension.lowercased())
    }

    static func saveToPhotos(_ url: URL) async throws {
        let access = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard access == .authorized || access == .limited else { throw UploadError.photosDenied }
        let video = ["mov", "mp4", "m4v"].contains(url.pathExtension.lowercased())
        try await PHPhotoLibrary.shared().performChanges {
            if video {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } else {
                _ = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: url)
            }
        }
    }
}
