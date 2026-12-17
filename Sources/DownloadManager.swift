import Foundation
import WebKit
import SwiftUI

struct DownloadJob: Identifiable {
    enum Status { case running, done, failed }
    let id = UUID()
    var title: String
    var status: Status = .running
    var progress: Double = 0
    var detail: String = "Préparation…"
    var fileURL: URL?
}

struct HLSChoice: Identifiable {
    let id = UUID()
    var candidate: MediaCandidate
    var master: HLSMaster
}

@MainActor
final class DownloadManager: ObservableObject {
    @Published var candidates: [MediaCandidate] = []
    @Published var jobs: [DownloadJob] = []
    @Published var choice: HLSChoice?

    weak var webView: WKWebView?
    var userAgent = ""
    @Published var activeTabID: UUID?

    /// Médias de l'onglet affiché.
    var visibleCandidates: [MediaCandidate] { candidates.filter { $0.tab == activeTabID } }

    private var tasks: [UUID: Task<Void, Never>] = [:]

    private struct Capture {
        var dir: URL
        var counts: [String: Int] = [:]
        var mimes: [String: String] = [:]
        var lastActivity = Date()
    }
    private var captures: [String: Capture] = [:]

    static var folder: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Téléchargements", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private var autoPhotos: Bool { UserDefaults.standard.object(forKey: "dlAutoPhotos") as? Bool ?? true }

    // MARK: - Médias repérés

    func upsert(_ c: MediaCandidate) {
        if let i = candidates.firstIndex(where: { $0.id == c.id }) {
            candidates[i] = c
        } else {
            candidates.append(c)
        }
    }

    func resetCandidates() { candidates.removeAll() }

    func resetCandidates(tab: UUID) { candidates.removeAll { $0.tab == tab } }

    /// Fichier téléchargé par le navigateur lui-même (pièce jointe, PDF…).
    func addFinished(title: String, file: URL) {
        var job = DownloadJob(title: title)
        job.status = .done
        job.progress = 1
        job.fileURL = file
        job.detail = "Enregistré dans Téléchargements"
        jobs.insert(job, at: 0)
    }

    func cancel(_ id: UUID) {
        tasks[id]?.cancel()
        tasks[id] = nil
    }

    /// Reconvertit un fichier déjà téléchargé en MP4 H.264 compatible Photos, puis l'ajoute à Photos.
    func repairForPhotos(_ id: UUID) {
        guard let i = jobs.firstIndex(where: { $0.id == id }), let src = jobs[i].fileURL else { return }
        update(id) { $0.status = .running; $0.progress = 0.3; $0.detail = "Reconversion en MP4 compatible Photos…" }
        let t = Task { [weak self] in
            guard let self else { return }
            let base = src.deletingPathExtension().lastPathComponent
            let dest = TransferModel.uniqueURL(in: Self.folder, name: base + "-photos.mp4")
            guard await Muxer.exportValidated(video: src, audio: nil, to: dest) != nil else {
                self.update(id) {
                    $0.status = .done
                    $0.progress = 1
                    $0.detail = "Reconversion impossible : iOS ne lit pas ce fichier. Il reste partageable vers le PC."
                }
                self.tasks[id] = nil
                return
            }
            try? await self.finish(id, dest)
        }
        tasks[id] = t
    }

    func clearFinished() { jobs.removeAll { $0.status != .running } }

    private func update(_ id: UUID, _ change: (inout DownloadJob) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[i])
    }

    private func fail(_ id: UUID, _ error: Error) {
        let msg: String
        if let e = error as? DLError { msg = e.errorDescription ?? "Erreur." }
        else if (error as? URLError)?.code == .cancelled { msg = "Annulé." }
        else { msg = error.localizedDescription }
        update(id) { $0.status = .failed; $0.detail = msg }
        tasks[id] = nil
    }

    private func headers(for c: MediaCandidate) -> DLHeaders {
        DLHeaders(referer: c.page, userAgent: userAgent)
    }

    private func syncCookies() async {
        guard let store = webView?.configuration.websiteDataStore.httpCookieStore else { return }
        let cookies = await withCheckedContinuation { (k: CheckedContinuation<[HTTPCookie], Never>) in
            store.getAllCookies { k.resume(returning: $0) }
        }
        for c in cookies { HTTPCookieStorage.shared.setCookie(c) }
    }

    static func cleanName(_ s: String) -> String {
        let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " ._-"))
        var out = String(String.UnicodeScalarView(s.unicodeScalars.filter { allowed.contains($0) }))
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: " ."))
        if out.count > 60 { out = String(out.prefix(60)) }
        return out.isEmpty ? "video" : out
    }

    // MARK: - Démarrer

    func start(_ c: MediaCandidate) {
        let title = c.title.isEmpty ? c.displayName : c.title
        var job = DownloadJob(title: title)
        if c.drm { job.status = .failed; job.detail = DLError.drm.errorDescription ?? ""; jobs.insert(job, at: 0); return }
        if c.live { job.status = .failed; job.detail = DLError.live.errorDescription ?? ""; jobs.insert(job, at: 0); return }
        jobs.insert(job, at: 0)
        let id = job.id

        let t = Task { [weak self] in
            guard let self else { return }
            await self.syncCookies()
            do {
                switch c.kind {
                case .hls: try await self.prepareHLS(c, job: id)
                case .file: try await self.downloadFile(c, job: id)
                case .blob, .mse: try await self.capture(c, job: id)
                case .dash:
                    throw DLError.unsupported("Flux DASH : active « Capture avancée » dans les réglages, recharge la page, lance la vidéo depuis le début puis réessaie.")
                }
            } catch {
                self.fail(id, error)
            }
        }
        tasks[id] = t
    }

    // MARK: - Fichier direct

    private func downloadFile(_ c: MediaCandidate, job id: UUID) async throws {
        guard let url = URL(string: c.url) else { throw DLError.empty }
        update(id) { $0.detail = "Téléchargement…" }
        let fetcher = FileFetcher { [weak self] p, bytes in
            Task { @MainActor in
                self?.update(id) {
                    $0.progress = p
                    $0.detail = String(format: "%.1f Mo", Double(bytes) / 1_000_000)
                }
            }
        }
        let (tmp, resp) = try await fetcher.fetch(url, headers: headers(for: c))
        defer { try? FileManager.default.removeItem(at: tmp) }

        var name = resp.suggestedFilename ?? url.lastPathComponent
        if name.isEmpty { name = "video" }
        var ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty || ext.count > 5 {
            let m = (resp.mimeType ?? "").lowercased()
            ext = ["video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm", "audio/mpeg": "mp3",
                   "audio/mp4": "m4a", "audio/aac": "aac", "image/jpeg": "jpg", "image/png": "png",
                   "image/webp": "webp", "image/gif": "gif"][m] ?? "bin"
        }
        let base = Self.cleanName((name as NSString).deletingPathExtension)
        let dest = TransferModel.uniqueURL(in: Self.folder, name: "\(base).\(ext)")
        try FileManager.default.moveItem(at: tmp, to: dest)
        try await finish(id, dest)
    }

    // MARK: - HLS

    private func prepareHLS(_ c: MediaCandidate, job id: UUID) async throws {
        guard let url = URL(string: c.url) else { throw DLError.empty }
        let text = try await HLSFetch.text(url, headers: headers(for: c))
        guard let parsed = HLSParser.parse(text: text, base: url) else {
            throw DLError.unsupported("Liste de lecture HLS illisible.")
        }
        switch parsed {
        case .master(let m):
            guard !m.variants.isEmpty else { throw DLError.empty }
            if m.variants.count == 1 {
                try await runHLS(c, variant: m.variants[0], master: m, job: id)
            } else {
                // L'utilisateur choisit la qualité ; cette tâche-ci se termine.
                update(id) { $0.status = .failed; $0.detail = "Choisis une qualité…" }
                jobs.removeAll { $0.id == id }
                tasks[id] = nil
                choice = HLSChoice(candidate: c, master: m)
            }
        case .media(let media):
            try await runHLSMedia(c, video: media, audio: nil, job: id)
        }
    }

    func chooseVariant(_ ch: HLSChoice, _ v: HLSVariant) {
        choice = nil
        let title = ch.candidate.title.isEmpty ? ch.candidate.displayName : ch.candidate.title
        let job = DownloadJob(title: title)
        jobs.insert(job, at: 0)
        let id = job.id
        tasks[id] = Task { [weak self] in
            guard let self else { return }
            await self.syncCookies()
            do { try await self.runHLS(ch.candidate, variant: v, master: ch.master, job: id) }
            catch { self.fail(id, error) }
        }
    }

    private func runHLS(_ c: MediaCandidate, variant: HLSVariant, master: HLSMaster, job id: UUID) async throws {
        let h = headers(for: c)
        let vText = try await HLSFetch.text(variant.url, headers: h)
        guard case .media(let vm)? = HLSParser.parse(text: vText, base: variant.url) else {
            throw DLError.unsupported("Liste de lecture HLS illisible.")
        }
        var audioMedia: HLSMedia?
        if let g = variant.audioGroup {
            let group = master.audios.filter { $0.group == g && $0.url != nil }
            if let a = group.first(where: { $0.isDefault }) ?? group.first, let au = a.url {
                let aText = try await HLSFetch.text(au, headers: h)
                if case .media(let am)? = HLSParser.parse(text: aText, base: au) { audioMedia = am }
            }
        }
        try await runHLSMedia(c, video: vm, audio: audioMedia, job: id)
    }

    private func runHLSMedia(_ c: MediaCandidate, video: HLSMedia, audio: HLSMedia?, job id: UUID) async throws {
        if video.protected || (audio?.protected ?? false) { throw DLError.drm }
        if !video.ended { throw DLError.live }
        if video.segments.isEmpty { throw DLError.empty }

        let h = headers(for: c)
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("hls-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: work) }
        let name = Self.cleanName(c.title.isEmpty ? c.displayName : c.title)

        let report: @Sendable (Double) -> Void = { [weak self] p in
            Task { @MainActor in
                self?.update(id) { $0.progress = p; $0.detail = String(format: "Téléchargement… %.0f %%", p * 100) }
            }
        }
        let vShare = audio == nil ? 0.85 : 0.6
        update(id) { $0.detail = "Téléchargement… (\(video.segments.count) morceaux)" }
        let vf = try await HLSDownloader.fetchSegments(video, dir: work, tag: "v", headers: h,
                                                       progressBase: 0, progressSpan: vShare, report: report)
        var af: HLSDownloader.Fetched?
        if let a = audio {
            af = try await HLSDownloader.fetchSegments(a, dir: work, tag: "a", headers: h,
                                                       progressBase: vShare, progressSpan: 0.25, report: report)
        }

        update(id) { $0.progress = 0.9; $0.detail = "Assemblage et conversion…" }
        let vOut = try await Task.detached { try HLSDownloader.assemble(vf, to: work.appendingPathComponent("video")) }.value
        var aOut: URL?
        if let af {
            aOut = try await Task.detached { try HLSDownloader.assemble(af, to: work.appendingPathComponent("audio")) }.value.url
        }

        try Task.checkCancellation()
        let dest: URL
        if vOut.container == .ts {
            // Conversion impossible : on livre le flux brut.
            dest = TransferModel.uniqueURL(in: Self.folder, name: name + ".ts")
            try FileManager.default.moveItem(at: vOut.url, to: dest)
            update(id) { $0.detail = "Converti en .ts brut (lisible sur PC avec VLC)." }
        } else if vOut.container == .aac && aOut == nil {
            dest = TransferModel.uniqueURL(in: Self.folder, name: name + ".m4a")
            if await Muxer.exportValidated(video: nil, audio: vOut.url, to: dest) == nil {
                let raw = TransferModel.uniqueURL(in: Self.folder, name: name + ".aac")
                try FileManager.default.moveItem(at: vOut.url, to: raw)
                try await finish(id, raw, photos: false)
                return
            }
        } else {
            let hasVideo = await Muxer.hasVideo(vOut.url)
            let ext = hasVideo ? "mp4" : "m4a"
            dest = TransferModel.uniqueURL(in: Self.folder, name: "\(name).\(ext)")
            let note = hasVideo
                ? await Muxer.exportValidated(video: vOut.url, audio: aOut, to: dest)
                : await Muxer.exportValidated(video: nil, audio: vOut.url, to: dest)
            guard let note else {
                // Illisible par iOS : on garde le fichier brut dans Téléchargements, sans l'envoyer dans Photos.
                let raw = TransferModel.uniqueURL(in: Self.folder, name: "\(name)-brut.mp4")
                let kindName = vOut.container == .fmp4 ? (vOut.transmuxed ? "ts→mp4" : "fmp4") : "autre"
                let why = Muxer.lastFailure + " [" + Diag.describe(vOut.url, kind: kindName) + (HLSDownloader.classicNote.isEmpty ? "" : " ; " + HLSDownloader.classicNote) + (MP4Fix.lastReport.isEmpty ? "" : " ; " + MP4Fix.lastReport) + "]"
                try FileManager.default.moveItem(at: vOut.url, to: raw)
                update(id) { $0.detail = "iOS ne sait pas lire ce format : fichier brut gardé (à essayer sur PC avec VLC). Détail : " + why }
                try await finish(id, raw, photos: false, keepDetail: true)
                return
            }
            if !note.isEmpty { update(id) { $0.detail = "Converti" + note + (MP4Fix.lastReport.isEmpty ? "" : " [" + MP4Fix.lastReport + "]") } }
        }
        try await finish(id, dest)
    }

    // MARK: - Capture depuis la page (blob / lecteur MSE)

    func receiveChunk(job: String, track: String, mime: String, index: Int, b64: String) {
        guard var cap = captures[job], let data = Data(base64Encoded: b64) else { return }
        let file = cap.dir.appendingPathComponent("\(track).bin")
        if !FileManager.default.fileExists(atPath: file.path) {
            FileManager.default.createFile(atPath: file.path, contents: nil)
        }
        if let fh = try? FileHandle(forWritingTo: file) {
            _ = try? fh.seekToEnd()
            fh.write(data)
            try? fh.close()
        }
        cap.counts[track, default: 0] += 1
        cap.mimes[track] = mime
        cap.lastActivity = Date()
        captures[job] = cap
    }

    private func capture(_ c: MediaCandidate, job id: UUID) async throws {
        guard let wv = webView, let frame = c.frame, let ref = c.ref else {
            throw DLError.page("La vidéo n'est plus dans la page. Recharge la page et réessaie.")
        }
        let key = UUID().uuidString
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cap-" + key)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        captures[key] = Capture(dir: dir)
        defer {
            captures[key] = nil
            try? FileManager.default.removeItem(at: dir)
        }
        update(id) { $0.detail = "Récupération depuis la page…" }

        let result = try await wv.callAsyncJavaScript(
            "return await window[api].grab(ref, job);",
            arguments: ["api": MediaConfig.apiName, "ref": ref, "job": key],
            in: frame, contentWorld: .page)
        guard let dict = result as? [String: Any] else { throw DLError.page("Réponse inattendue de la page.") }

        if let e = dict["error"] as? String {
            switch e {
            case "live": throw DLError.live
            case "drm": throw DLError.drm
            case "off": throw DLError.page("Active « Capture avancée » dans les réglages du téléchargeur, recharge la page et lance la vidéo depuis le début.")
            case "norec": throw DLError.page("Rien n'a été enregistré : recharge la page avec la capture avancée activée, puis lance la vidéo depuis le début.")
            case "gone": throw DLError.page("La vidéo n'est plus dans la page.")
            default: throw DLError.page("Échec côté page : \(dict["message"] as? String ?? e)")
            }
        }
        guard let tracks = dict["tracks"] as? [[String: Any]], !tracks.isEmpty else { throw DLError.empty }

        // Les morceaux arrivent par messages : on attend qu'ils soient tous là.
        var expected: [String: Int] = [:]
        for t in tracks { if let n = t["track"] as? String, let cnt = (t["count"] as? NSNumber)?.intValue { expected[n] = cnt } }
        while true {
            try Task.checkCancellation()
            guard let cap = captures[key] else { break }
            if expected.allSatisfy({ (cap.counts[$0.key] ?? 0) >= $0.value }) { break }
            if Date().timeIntervalSince(cap.lastActivity) > 20 { throw DLError.page("Transfert depuis la page interrompu.") }
            try await Task.sleep(nanoseconds: 150_000_000)
        }

        let name = Self.cleanName(c.title.isEmpty ? c.displayName : c.title)
        let mimes = captures[key]?.mimes ?? [:]
        var vFile: URL?, aFile: URL?
        var onlyMime = ""
        for t in tracks {
            guard let n = t["track"] as? String else { continue }
            let f = dir.appendingPathComponent("\(n).bin")
            let m = (mimes[n] ?? (t["mime"] as? String) ?? "").lowercased()
            onlyMime = m
            if m.hasPrefix("audio") { aFile = f } else { vFile = f }
        }

        let dest: URL
        if onlyMime.contains("webm") || onlyMime.contains("matroska") {
            dest = TransferModel.uniqueURL(in: Self.folder, name: name + ".webm")
            if let f = vFile ?? aFile { try FileManager.default.moveItem(at: f, to: dest) }
            update(id) { $0.detail = "Format WebM : lisible sur PC (VLC), pas dans Photos." }
        } else {
            let vmp4 = vFile.map { $0.deletingPathExtension().appendingPathExtension("mp4") }
            let amp4 = aFile.map { $0.deletingPathExtension().appendingPathExtension("m4a") }
            if let v = vFile, let t = vmp4 { try FileManager.default.moveItem(at: v, to: t) }
            if let a = aFile, let t = amp4 { try FileManager.default.moveItem(at: a, to: t) }
            if vmp4 != nil {
                dest = TransferModel.uniqueURL(in: Self.folder, name: name + ".mp4")
                if await Muxer.exportValidated(video: vmp4, audio: amp4, to: dest) == nil {
                    throw DLError.convert("iOS ne peut pas lire cette vidéo (format de la page).")
                }
            } else if let a = amp4 {
                dest = TransferModel.uniqueURL(in: Self.folder, name: name + ".m4a")
                if await Muxer.exportValidated(video: nil, audio: a, to: dest) == nil {
                    throw DLError.convert("iOS ne peut pas lire cet audio.")
                }
            } else { throw DLError.empty }
        }

        let partial = dict["partial"] as? Bool ?? false
        let cov = (dict["coverage"] as? NSNumber)?.doubleValue ?? 1
        if partial || cov < 0.97 {
            update(id) { $0.detail = String(format: "Capture partielle (~%.0f %%) : lance la vidéo depuis le début et laisse-la se charger en entier.", cov * 100) }
            try await finish(id, dest, keepDetail: true)
        } else {
            try await finish(id, dest)
        }
    }

    // MARK: - Fin

    private func finish(_ id: UUID, _ file: URL, photos: Bool = true, keepDetail: Bool = false) async throws {
        var note = ""
        if photos && autoPhotos && TransferModel.isMedia(file) && ["mp4", "mov", "m4v", "jpg", "jpeg", "png", "heic", "gif"].contains(file.pathExtension.lowercased()) {
            do { try await TransferModel.saveToPhotos(file); note = " • ajouté à Photos" }
            catch { note = " • Photos : \(error.localizedDescription)" }
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int) ?? 0
        update(id) {
            $0.status = .done
            $0.progress = 1
            $0.fileURL = file
            let base = String(format: "%.1f Mo", Double(size) / 1_000_000)
            $0.detail = keepDetail ? $0.detail + " (" + base + ")" + note : base + note + " • dossier Téléchargements"
        }
        tasks[id] = nil
    }
}
