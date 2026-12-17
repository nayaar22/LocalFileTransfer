import Foundation
import AVFoundation
import UIKit

enum Muxer {
    /// Réécrit / assemble en .mp4 classique (sans ré-encodage) : vidéo + piste audio séparée éventuelle.
    static func export(video: URL?, audio: URL?, to dest: URL, reencode: Bool = false, preset: String? = nil, clip: Bool = false) async throws {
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

        guard let session = AVAssetExportSession(asset: comp, presetName: preset ?? (reencode ? AVAssetExportPresetHighestQuality : AVAssetExportPresetPassthrough)) else {
            throw DLError.convert("export indisponible")
        }
        try? FileManager.default.removeItem(at: dest)
        session.outputURL = dest
        let isAudioOnly = video == nil
        session.outputFileType = isAudioOnly ? .m4a : .mp4
        session.shouldOptimizeForNetworkUse = true
        // Option : couper le son à la durée de l'image (sinon la dernière image reste figée pendant que le son continue).
        if clip, let v = video, let vd = await videoTrackDuration(v) {
            session.timeRange = CMTimeRange(start: .zero, duration: vd)
        }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { c.resume() }
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: dest)
            throw DLError.convert(session.error?.localizedDescription ?? "export échoué")
        }
    }

    /// Durée de la piste image seule, ou nil si on ne peut pas la lire.
    static func videoTrackDuration(_ url: URL) async -> CMTime? {
        let a = AVURLAsset(url: url)
        guard let tracks = try? await a.loadTracks(withMediaType: .video) else { return nil }
        var longest = CMTime.zero
        for t in tracks {
            if let r = try? await t.load(.timeRange), CMTimeCompare(r.duration, longest) > 0 { longest = r.duration }
        }
        guard let total = try? await a.load(.duration) else { return nil }
        guard CMTimeGetSeconds(longest) > 0.5, CMTimeCompare(longest, total) < 0 else { return nil }
        return longest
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
        let vt = ((try? await a.loadTracks(withMediaType: .video)) ?? [])[0]
        if let size = try? await vt.load(.naturalSize), size.width < 2 || size.height < 2 { return false }
        let total = CMTimeGetSeconds(dur)
        // La piste vidéo doit couvrir (presque) toute la durée annoncée : sinon Photos affiche une vignette grise.
        if let vr = try? await vt.load(.timeRange), CMTimeGetSeconds(vr.duration) < total * 0.9 { return false }
        let gen = AVAssetImageGenerator(asset: a)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        for f in [0.05, 0.5, 0.95] {
            let t = CMTime(seconds: max(0, total * f - 0.05), preferredTimescale: 600)
            guard (try? await gen.image(at: t)) != nil else { return false }
        }
        // Dernier filtre : le test d'iOS pour la photothèque.
        return UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(url.path)
    }

    /// Produit un MP4 propre (H.264 + AAC) que Photos accepte à coup sûr.
    /// Le simple « copier sans réencoder » passait la vérification d'iOS mais Photos affichait une vignette grise
    /// avec certains flux (décalages de temps, étiquettes de codec) : on ré-encode donc d'abord, comme le font
    /// les convertisseurs en ligne, et on ne garde le mode sans perte qu'en dernier recours.
    /// Renvoie une note pour l'utilisateur, ou nil si aucun fichier lisible n'a pu être produit.
    static func exportValidated(video: URL?, audio: URL?, to dest: URL) async -> String? {
        let needVideo = video != nil
        if !needVideo {
            // Audio seul : pas de souci de compatibilité avec Photos.
            do {
                try await export(video: video, audio: audio, to: dest)
                if await validate(dest, needVideo: false) { return "" }
            } catch {}
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
        let attempts: [(String, String, Bool)] = [
            (AVAssetExportPresetHighestQuality, " (converti pour Photos)", true),
            (AVAssetExportPresetHighestQuality, " (converti pour Photos)", false),
            (AVAssetExportPreset1280x720, " (converti en 720p pour Photos)", false),
            (AVAssetExportPresetPassthrough, " (sans réencodage)", false)
        ]
        for (preset, note, clip) in attempts {
            if Task.isCancelled { break }
            do {
                try await export(video: video, audio: audio, to: dest, preset: preset, clip: clip)
                if await validate(dest, needVideo: true) { return note }
            } catch {}
            try? FileManager.default.removeItem(at: dest)
        }
        return nil
    }
}
