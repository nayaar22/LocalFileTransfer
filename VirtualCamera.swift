import Foundation
import AVFoundation

enum VCamError: LocalizedError {
    case exportFailed
    var errorDescription: String? { "La conversion de la vidéo a échoué." }
}

/// Réglages envoyés au script injecté dans les pages.
struct VCamConfig: Codable {
    var handler: String
    var fn: String
    var api: String
    var text: String
    var corner: String
    var mirror: Bool
    var audio: String
    var label: String
    // Cadrage et lecture : modifiables en direct (ne déclenchent pas de rechargement de la page)
    var fit: String
    var zoom: Double
    var x: Double
    var y: Double
    var loop: Bool

    // Noms aléatoires à chaque lancement : une page web ne peut pas les deviner.
    static let handlerName = "vc_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    static let callbackName = "__vc_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    static let apiName = "__va_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    static let defaultText = "Vidéo enregistrée"

    /// Le bandeau ne peut pas être supprimé : un texte vide revient au texte par défaut.
    static func sanitize(_ t: String) -> String {
        let trimmed = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultText : String(trimmed.prefix(40))
    }

    static func current() -> (enabled: Bool, config: VCamConfig) {
        let d = UserDefaults.standard
        let enabled = d.bool(forKey: "vcamEnabled") && VCamStore.hasVideo
        let cfg = VCamConfig(handler: handlerName,
                             fn: callbackName,
                             api: apiName,
                             text: sanitize(d.string(forKey: "vcamText") ?? ""),
                             corner: d.string(forKey: "vcamCorner") ?? "tl",
                             mirror: d.bool(forKey: "vcamMirror"),
                             audio: d.string(forKey: "vcamAudio") ?? "mic",
                             label: "Caméra virtuelle",
                             fit: d.string(forKey: "vcamFit") ?? "fit",
                             zoom: d.object(forKey: "vcamZoom") as? Double ?? 1.0,
                             x: d.object(forKey: "vcamX") as? Double ?? 0.0,
                             y: d.object(forKey: "vcamY") as? Double ?? 0.0,
                             loop: d.object(forKey: "vcamLoop") as? Bool ?? true)
        return (enabled, cfg)
    }

    /// Clé des réglages "statiques" : si elle change, la page doit être rechargée.
    /// (le cadrage et la lecture sont réglés en direct et n'en font pas partie)
    var key: String {
        [handler, fn, api, text, corner, String(mirror), audio, label].joined(separator: "|")
    }
}

enum VCamStore {
    static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appendingPathComponent("vcam.mp4")
    }

    static var hasVideo: Bool { FileManager.default.fileExists(atPath: fileURL.path) }

    static func remove() { try? FileManager.default.removeItem(at: fileURL) }

    /// Convertit la vidéo choisie en MP4 (H.264, SDR) à la taille voulue : plus léger et compatible partout.
    static func export(source: URL, height: Int, progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: source)
        let preset: String
        switch height {
        case 480: preset = AVAssetExportPreset640x480
        case 1080: preset = AVAssetExportPreset1920x1080
        default: preset = AVAssetExportPreset1280x720
        }
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw VCamError.exportFailed
        }
        let dest = fileURL
        try? FileManager.default.removeItem(at: dest)
        session.outputURL = dest
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        let poll = Task {
            while !Task.isCancelled {
                progress(Double(session.progress))
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        poll.cancel()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: dest)
            throw session.error ?? VCamError.exportFailed
        }
    }

    static func describe() async -> String {
        guard hasVideo else { return "Aucune vidéo choisie." }
        let asset = AVURLAsset(url: fileURL)
        let dur = (try? await asset.load(.duration)).map { CMTimeGetSeconds($0) } ?? 0
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? Int) ?? 0
        let mm = Int(dur) / 60, ss = Int(dur) % 60
        return String(format: "Vidéo prête : %d:%02d • %.0f Mo", mm, ss, Double(size) / 1_000_000)
    }
}
