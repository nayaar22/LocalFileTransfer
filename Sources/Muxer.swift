import Foundation
import AVFoundation

enum Muxer {
    /// Réécrit / assemble en .mp4 classique (sans ré-encodage) : vidéo + piste audio séparée éventuelle.
    static func export(video: URL?, audio: URL?, to dest: URL, reencode: Bool = false) async throws {
        let comp = AVMutableComposition()
        var added = false

        if let v = video {
            let a = AVURLAsset(url: v)
            let dur = try await a.load(.duration)
            for t in try await a.loadTracks(withMediaType: .video) {
                if let c = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try c.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: t, at: .zero)
                    c.preferredTransform = try await t.load(.preferredTransform)
                    added = true
                }
            }
            for t in try await a.loadTracks(withMediaType: .audio) where audio == nil {
                if let c = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try c.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: t, at: .zero)
                    added = true
                }
            }
        }
        if let au = audio {
            let a = AVURLAsset(url: au)
            let dur = try await a.load(.duration)
            for t in try await a.loadTracks(withMediaType: .audio) {
                if let c = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try c.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: t, at: .zero)
                    added = true
                }
            }
        }
        guard added else { throw DLError.convert("aucune piste lisible") }

        guard let session = AVAssetExportSession(asset: comp, presetName: reencode ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough) else {
            throw DLError.convert("export indisponible")
        }
        try? FileManager.default.removeItem(at: dest)
        session.outputURL = dest
        let isAudioOnly = video == nil
        session.outputFileType = isAudioOnly ? .m4a : .mp4
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: dest)
            throw DLError.convert(session.error?.localizedDescription ?? "export échoué")
        }
    }

    static func hasVideo(_ url: URL) async -> Bool {
        let a = AVURLAsset(url: url)
        return ((try? await a.loadTracks(withMediaType: .video)) ?? []).isEmpty == false
    }

    /// Vérifie que le fichier est vraiment lisible (durée, piste, image décodable) avant de l'envoyer dans Photos.
    static func validate(_ url: URL, needVideo: Bool) async -> Bool {
        let a = AVURLAsset(url: url)
        guard let dur = try? await a.load(.duration), CMTimeGetSeconds(dur) > 0.5 else { return false }
        guard (try? await a.load(.isPlayable)) == true else { return false }
        if !needVideo { return ((try? await a.loadTracks(withMediaType: .audio)) ?? []).isEmpty == false }
        guard ((try? await a.loadTracks(withMediaType: .video)) ?? []).isEmpty == false else { return false }
        let gen = AVAssetImageGenerator(asset: a)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        let t = CMTime(seconds: min(1, CMTimeGetSeconds(dur) / 2), preferredTimescale: 600)
        return (try? await gen.image(at: t)) != nil
    }

    /// Passthrough d'abord ; si le résultat n'est pas lisible, ré-encodage H.264. Renvoie une note pour l'utilisateur,
    /// ou nil si aucun fichier lisible n'a pu être produit.
    static func exportValidated(video: URL?, audio: URL?, to dest: URL) async -> String? {
        let needVideo = video != nil
        do {
            try await export(video: video, audio: audio, to: dest)
            if await validate(dest, needVideo: needVideo) { return "" }
        } catch {}
        do {
            try await export(video: video, audio: audio, to: dest, reencode: true)
            if await validate(dest, needVideo: needVideo) { return " (ré-encodé)" }
        } catch {}
        try? FileManager.default.removeItem(at: dest)
        return nil
    }
}
