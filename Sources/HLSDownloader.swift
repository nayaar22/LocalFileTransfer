import Foundation

/// Téléchargement et assemblage d'un flux HLS (non chiffré ou chiffré AES-128 standard).
enum HLSDownloader {
    private actor KeyCache {
        var store: [URL: Data] = [:]
        func key(_ u: URL, headers: DLHeaders) async throws -> Data {
            if let k = store[u] { return k }
            let k = try await HLSFetch.data(u, headers: headers)
            store[u] = k
            return k
        }
    }

    private actor Tally {
        var done = 0
        let total: Int
        init(total: Int) { self.total = total }
        func tick() -> Double { done += 1; return Double(done) / Double(max(total, 1)) }
    }

    enum Container { case ts, fmp4, aac }

    struct Fetched {
        var files: [URL]
        var initData: Data?
        var durations: [Double] = []
    }

    /// Télécharge (4 en parallèle), déchiffre si besoin, et écrit chaque segment dans `dir`.
    static func fetchSegments(_ media: HLSMedia, dir: URL, tag: String, headers: DLHeaders,
                              progressBase: Double, progressSpan: Double,
                              report: @escaping @Sendable (Double) -> Void) async throws -> Fetched {
        let segs = media.segments
        guard !segs.isEmpty else { throw DLError.empty }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var initData: Data?
        if let m = segs.first?.map {
            initData = try await HLSFetch.data(m.url, range: m.range, headers: headers)
        }

        let keys = KeyCache()
        let tally = Tally(total: segs.count)
        let files = segs.indices.map { dir.appendingPathComponent("\(tag)-\($0).seg") }

        let one: @Sendable (Int) async throws -> Void = { i in
            let seg = segs[i]
            var d = try await HLSFetch.data(seg.url, range: seg.range, headers: headers)
            if let k = seg.key {
                let kd = try await keys.key(k.uri, headers: headers)
                d = try HLSFetch.decrypt(d, key: kd, iv: k.iv ?? HLSParser.sequenceIV(seg.seq))
            }
            try d.write(to: files[i])
            let p = await tally.tick()
            report(progressBase + progressSpan * p)
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            var next = 0
            let width = min(4, segs.count)
            while next < width {
                let i = next
                group.addTask { try await one(i) }
                next += 1
            }
            while try await group.next() != nil {
                if next < segs.count {
                    let i = next
                    group.addTask { try await one(i) }
                    next += 1
                }
            }
        }
        return Fetched(files: files, initData: initData, durations: segs.map { $0.duration })
    }

    static func sniff(_ file: URL, hasInit: Bool) -> Container {
        guard let h = try? FileHandle(forReadingFrom: file) else { return .ts }
        defer { try? h.close() }
        let head = h.readData(ofLength: 12)
        if hasInit { return .fmp4 }
        if head.first == 0x47 { return .ts }
        if head.count >= 8, let s = String(data: head.subdata(in: 4..<8), encoding: .ascii),
           ["ftyp", "moof", "styp", "moov"].contains(s) { return .fmp4 }
        if head.count >= 3, String(data: head.prefix(3), encoding: .ascii) == "ID3" { return .aac }
        if head.count >= 2, head[0] == 0xFF, (head[1] & 0xF0) == 0xF0 { return .aac }
        return .ts
    }

    /// Raison de l'échec de la conversion classique (diagnostic).
    static var classicNote = ""

    /// Conversion TS → MP4 classique. Lance une erreur si le flux n'est pas du H.264 + AAC standard.
    static func assembleClassic(_ f: Fetched, to base: URL) throws -> URL {
        let fm = FileManager.default
        let out = base.appendingPathExtension("mp4")
        let w = try TSMP4Writer()
        let head = try w.header()
        fm.createFile(atPath: out.path, contents: nil)
        let h = try FileHandle(forWritingTo: out)
        do {
            h.write(head)
            h.write(Data(count: 16))            // en-tête « mdat » (complété à la fin)
            var payload = 0
            for file in f.files {
                let ts = try Data(contentsOf: file)
                let chunk = try w.push(ts)
                if !chunk.isEmpty { h.write(chunk); payload += chunk.count }
            }
            guard payload > 0 else { throw DLError.convert("aucune donnée vidéo reconnue") }
            let moov = try w.finish(base: head.count + 16)
            // « mdat » avec taille sur 64 bits
            var hdr = Data()
            hdr.append(contentsOf: [0, 0, 0, 1])
            hdr.append(contentsOf: Array("mdat".utf8))
            var big = UInt64(payload + 16).bigEndian
            hdr.append(Data(bytes: &big, count: 8))
            try h.seek(toOffset: UInt64(head.count))
            h.write(hdr)
            try h.seekToEnd()
            h.write(moov)
            try h.close()
            MP4Fix.lastReport = w.info
            return out
        } catch {
            try? h.close()
            try? fm.removeItem(at: out)
            throw error
        }
    }

    /// Assemble les segments en un seul fichier. Renvoie le fichier et son type.
    static func assemble(_ f: Fetched, to base: URL) throws -> (url: URL, container: Container, transmuxed: Bool) {
        let kind = sniff(f.files[0], hasInit: f.initData != nil)
        let fm = FileManager.default
        MP4Fix.lastReport = ""
        classicNote = ""

        func append(to handle: FileHandle, from url: URL) throws {
            let r = try FileHandle(forReadingFrom: url)
            defer { try? r.close() }
            while true {
                let chunk = r.readData(ofLength: 1_048_576)
                if chunk.isEmpty { break }
                handle.write(chunk)
            }
        }

        switch kind {
        case .ts:
            // Méthode 1 : MP4 classique (tables d'échantillons) — la plus compatible avec iOS et Photos.
            classicNote = ""
            do {
                let clean = try assembleClassic(f, to: base)
                return (clean, .fmp4, true)
            } catch {
                classicNote = "méthode classique : " + error.localizedDescription
            }
            // Méthode 2 (repli) : MP4 fragmenté via mux.js.
            let out = base.appendingPathExtension("mp4")
            fm.createFile(atPath: out.path, contents: nil)
            let h = try FileHandle(forWritingTo: out)
            do {
                let tm = try TSTransmuxer()
                var wrote = 0
                var position = 0.0
                for (i, file) in f.files.enumerated() {
                    let ts = try Data(contentsOf: file)
                    let mp4 = try tm.push(ts, at: position)
                    let d = i < f.durations.count ? f.durations[i] : 0
                    position += d > 0 ? d : 6
                    if !mp4.isEmpty { h.write(mp4); wrote += mp4.count }
                }
                try h.close()
                guard wrote > 0 else { throw DLError.convert("aucune donnée vidéo reconnue") }
                MP4Fix.fixDurations(out)
                return (out, .fmp4, true)
            } catch {
                // Repli : on garde le flux brut (.ts), lisible par VLC ou un PC.
                try? h.close()
                try? fm.removeItem(at: out)
                let raw = base.appendingPathExtension("ts")
                fm.createFile(atPath: raw.path, contents: nil)
                let rh = try FileHandle(forWritingTo: raw)
                for file in f.files { try append(to: rh, from: file) }
                try rh.close()
                return (raw, .ts, false)
            }
        case .fmp4:
            let out = base.appendingPathExtension("mp4")
            fm.createFile(atPath: out.path, contents: nil)
            let h = try FileHandle(forWritingTo: out)
            if let i = f.initData { h.write(i) }
            for file in f.files { try append(to: h, from: file) }
            try h.close()
            return (out, .fmp4, false)
        case .aac:
            let out = base.appendingPathExtension("aac")
            fm.createFile(atPath: out.path, contents: nil)
            let h = try FileHandle(forWritingTo: out)
            for file in f.files { try append(to: h, from: file) }
            try h.close()
            return (out, .aac, false)
        }
    }
}
