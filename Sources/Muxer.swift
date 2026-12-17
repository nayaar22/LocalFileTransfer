import Foundation
import AVFoundation
import UIKit

enum Muxer {
    /// Réécrit / assemble en .mp4 classique (sans ré-encodage) : vidéo + piste audio séparée éventuelle.
    static func export(video: URL?, audio: URL?, to dest: URL, reencode: Bool = false, preset: String? = nil, clip: Bool = false, withAudio: Bool = true) async throws {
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
            for t in try await a.loadTracks(withMediaType: .audio) where audio == nil && withAudio {
                if let c = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                    try c.insertTimeRange(CMTimeRange(start: .zero, duration: dur), of: t, at: .zero)
                    added = true
                }
            }
        }
        if let au = audio, withAudio {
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
            let e = session.error as NSError?
            var msg = e?.localizedDescription ?? "export échoué"
            if let e {
                msg += " [\(e.domain) \(e.code)"
                if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError { msg += ", cause \(u.domain) \(u.code)" }
                if let r = e.localizedFailureReason { msg += ", \(r)" }
                msg += "]"
            }
            throw DLError.convert(msg)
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

    /// Raisons des derniers échecs (affichées à l'utilisateur pour le diagnostic).
    static var lastFailure = ""

    /// Contrôle un fichier : niveau 2 = parfait, 1 = lisible mais avec une réserve, 0 = inutilisable.
    static func check(_ url: URL, needVideo: Bool) async -> (level: Int, why: String) {
        let a = AVURLAsset(url: url)
        guard let dur = try? await a.load(.duration), CMTimeGetSeconds(dur) > 0.5 else { return (0, "durée illisible") }
        guard (try? await a.load(.isPlayable)) == true else { return (0, "fichier non lisible par iOS") }
        if !needVideo {
            let audio = (try? await a.loadTracks(withMediaType: .audio)) ?? []
            return audio.isEmpty ? (0, "pas de piste son") : (2, "")
        }
        let vts = (try? await a.loadTracks(withMediaType: .video)) ?? []
        guard let vt = vts.first else { return (0, "pas de piste image") }
        if let size = try? await vt.load(.naturalSize), size.width < 2 || size.height < 2 { return (0, "taille d'image nulle") }
        let total = CMTimeGetSeconds(dur)
        let gen = AVAssetImageGenerator(asset: a)
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .positiveInfinity
        gen.requestedTimeToleranceAfter = .positiveInfinity
        guard (try? await gen.image(at: CMTime(seconds: min(total * 0.05, 1), preferredTimescale: 600))) != nil else {
            return (0, "première image illisible")
        }
        var perfect = true
        var why = ""
        if let vr = try? await vt.load(.timeRange), CMTimeGetSeconds(vr.duration) < total * 0.9 {
            perfect = false
            why += "image plus courte que le fichier ; "
        }
        for f in [0.5, 0.95] {
            let t = CMTime(seconds: max(0, total * f - 0.05), preferredTimescale: 600)
            if (try? await gen.image(at: t)) == nil {
                perfect = false
                why += "image à \(Int(f * 100)) % illisible ; "
            }
        }
        if !UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(url.path) {
            perfect = false
            why += "refusé par le test Photos ; "
        }
        return (perfect ? 2 : 1, why)
    }

    static func validate(_ url: URL, needVideo: Bool) async -> Bool {
        await check(url, needVideo: needVideo).level >= 1
    }

    /// Produit un MP4 propre (H.264 + AAC) pour Photos.
    /// On essaie plusieurs réglages, du plus propre au plus tolérant. Un fichier « lisible avec une réserve »
    /// est gardé comme solution de repli plutôt que de tout abandonner.
    /// Renvoie une note pour l'utilisateur, ou nil si aucun fichier lisible n'a pu être produit.
    static func exportValidated(video: URL?, audio: URL?, to dest: URL) async -> String? {
        lastFailure = ""
        let needVideo = video != nil
        if !needVideo {
            do {
                try await export(video: video, audio: audio, to: dest)
                let r = await check(dest, needVideo: false)
                if r.level >= 1 { return "" }
                lastFailure = "son : " + r.why
            } catch {
                lastFailure = "son : " + error.localizedDescription
            }
            try? FileManager.default.removeItem(at: dest)
            return nil
        }
        // Fichier déjà propre (MP4 classique) : inutile de le réencoder.
        if audio == nil, let v = video {
            let r0 = await check(v, needVideo: true)
            if r0.level == 2 {
                try? FileManager.default.removeItem(at: dest)
                if (try? FileManager.default.copyItem(at: v, to: dest)) != nil { return " (MP4 direct, sans perte)" }
            } else {
                lastFailure += "contrôle direct : " + r0.why + " ; "
            }
        }
        let noSound = " (SANS LE SON : la piste son n'a pas pu être convertie)"
        let attempts: [(String, String, String, Bool, Bool)] = [
            ("HQ", AVAssetExportPresetHighestQuality, " (converti pour Photos)", true, true),
            ("HQ", AVAssetExportPresetHighestQuality, " (converti pour Photos)", false, true),
            ("720p", AVAssetExportPreset1280x720, " (converti en 720p pour Photos)", false, true),
            ("direct", AVAssetExportPresetPassthrough, " (sans réencodage)", false, true),
            ("HQ muet", AVAssetExportPresetHighestQuality, noSound, false, false),
            ("direct muet", AVAssetExportPresetPassthrough, noSound, false, false)
        ]
        let spare = dest.deletingLastPathComponent().appendingPathComponent(".repli-" + UUID().uuidString + ".mp4")
        var spareNote: String?
        for (label, preset, note, clip, sound) in attempts {
            if Task.isCancelled { break }
            let tag = label + (clip ? "+coupe" : "")
            do {
                try await export(video: video, audio: audio, to: dest, preset: preset, clip: clip, withAudio: sound)
                let r = await check(dest, needVideo: true)
                if r.level == 2 {
                    try? FileManager.default.removeItem(at: spare)
                    return note
                }
                if r.level == 1 {
                    lastFailure += tag + " : " + r.why
                    if spareNote == nil, (try? FileManager.default.moveItem(at: dest, to: spare)) != nil {
                        spareNote = note + " (contrôle partiel)"
                    }
                } else {
                    lastFailure += tag + " : " + r.why + " ; "
                }
            } catch {
                lastFailure += tag + " : " + error.localizedDescription + " ; "
            }
            try? FileManager.default.removeItem(at: dest)
        }
        if let n = spareNote, (try? FileManager.default.moveItem(at: spare, to: dest)) != nil { return n }
        return nil
    }
}
