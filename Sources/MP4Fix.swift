import Foundation

/// Répare les durées d'un MP4 fragmenté produit par mux.js.
/// mux.js écrit « 4 294 967 295 » (le maximum) comme durée du film et des pistes ; iOS le prend au pied de la lettre,
/// d'où des vidéos de plus de 13 heures, grises dans Photos. On relit les fragments, on calcule la vraie durée
/// de chaque piste et on réécrit les trois champs (mvhd, tkhd, mdhd) sur place.
enum MP4Fix {
    private struct Box {
        let type: String
        let payload: Int   // début du contenu
        let end: Int       // fin de la boîte
    }

    private struct Track {
        var timescale = 0
        var mdhdDur = -1   // position absolue du champ « durée » de mdhd
        var tkhdDur = -1   // idem pour tkhd
        var isVideo = false
        var isAudio = false
    }

    private static func u32(_ b: [UInt8], _ o: Int) -> Int {
        guard o >= 0, o + 4 <= b.count else { return 0 }
        return (Int(b[o]) << 24) | (Int(b[o + 1]) << 16) | (Int(b[o + 2]) << 8) | Int(b[o + 3])
    }

    private static func u64(_ b: [UInt8], _ o: Int) -> Int {
        (u32(b, o) << 32) | u32(b, o + 4)
    }

    private static func children(_ b: [UInt8], _ start: Int, _ end: Int) -> [Box] {
        var out: [Box] = []
        var p = start
        let limit = min(end, b.count)
        while p + 8 <= limit {
            let size = u32(b, p)
            if size < 8 { break }
            let type = String(decoding: b[(p + 4)..<(p + 8)], as: UTF8.self)
            out.append(Box(type: type, payload: p + 8, end: min(p + size, limit)))
            p += size
        }
        return out
    }

    private static func be32(_ v: Int) -> Data {
        let x = UInt32(truncatingIfNeeded: min(max(v, 0), 0xFFFF_FFFF))
        return Data([UInt8((x >> 24) & 255), UInt8((x >> 16) & 255), UInt8((x >> 8) & 255), UInt8(x & 255)])
    }

    /// Résumé de la dernière réparation (durées vidéo / audio), pour le diagnostic.
    static var lastReport = ""

    /// Renvoie la durée corrigée en secondes, ou nil si rien n'a été modifié.
    @discardableResult
    static func fixDurations(_ url: URL) -> Double? {
        lastReport = ""
        guard let h = try? FileHandle(forUpdating: url) else { return nil }
        defer { try? h.close() }
        guard let fileSize = try? h.seekToEnd() else { return nil }

        var mvhdDur = -1
        var tracks: [Int: Track] = [:]
        var ends: [Int: Int] = [:]
        var pos: UInt64 = 0

        while pos + 8 <= fileSize {
            do {
                try h.seek(toOffset: pos)
                guard let head = try h.read(upToCount: 8), head.count == 8 else { break }
                let hb = [UInt8](head)
                let size = u32(hb, 0)
                if size < 8 { break }
                let type = String(decoding: hb[4..<8], as: UTF8.self)
                if (type == "moov" || type == "moof") && size < 50_000_000 {
                    try h.seek(toOffset: pos)
                    guard let whole = try h.read(upToCount: size) else { break }
                    let b = [UInt8](whole)
                    if type == "moov" {
                        parseMoov(b, base: Int(pos), mvhdDur: &mvhdDur, tracks: &tracks)
                    } else {
                        parseMoof(b, ends: &ends)
                    }
                }
                pos += UInt64(size)
            } catch {
                break
            }
        }

        var movie = 0.0
        var vSec = 0.0
        var aSec = 0.0
        for (id, t) in tracks {
            guard let e = ends[id], t.timescale > 0 else { continue }
            let sec = Double(e) / Double(t.timescale)
            movie = max(movie, sec)
            if t.isVideo { vSec = max(vSec, sec) }
            if t.isAudio { aSec = max(aSec, sec) }
        }
        // La durée du film est celle de l'image : un son trop long ne doit pas rallonger la vidéo.
        if vSec > 0 { movie = vSec }
        guard movie > 0, mvhdDur >= 0 else { return nil }
        lastReport = String(format: "image %.0f s, son %.0f s", vSec, aSec)

        do {
            try h.seek(toOffset: UInt64(mvhdDur))
            try h.write(contentsOf: be32(Int((movie * 90000).rounded())))
            for (id, t) in tracks {
                guard let e = ends[id], t.timescale > 0 else { continue }
                if t.mdhdDur >= 0 {
                    try h.seek(toOffset: UInt64(t.mdhdDur))
                    try h.write(contentsOf: be32(e))
                }
                if t.tkhdDur >= 0 {
                    try h.seek(toOffset: UInt64(t.tkhdDur))
                    try h.write(contentsOf: be32(Int((Double(e) / Double(t.timescale) * 90000).rounded())))
                }
            }
        } catch {
            return nil
        }
        return movie
    }

    private static func parseMoov(_ b: [UInt8], base: Int, mvhdDur: inout Int, tracks: inout [Int: Track]) {
        for c in children(b, 8, b.count) {
            if c.type == "mvhd", c.payload < b.count, b[c.payload] == 0 {
                mvhdDur = base + c.payload + 16
            }
            guard c.type == "trak" else { continue }
            var id = -1
            var t = Track()
            for c2 in children(b, c.payload, c.end) {
                if c2.type == "tkhd", c2.payload < b.count, b[c2.payload] == 0 {
                    id = u32(b, c2.payload + 12)
                    t.tkhdDur = base + c2.payload + 20
                }
                if c2.type == "mdia" {
                    for c3 in children(b, c2.payload, c2.end) {
                        if c3.type == "mdhd", c3.payload < b.count, b[c3.payload] == 0 {
                            t.timescale = u32(b, c3.payload + 12)
                            t.mdhdDur = base + c3.payload + 16
                        }
                        if c3.type == "hdlr", c3.payload + 12 <= b.count {
                            let kind = String(decoding: b[(c3.payload + 8)..<(c3.payload + 12)], as: UTF8.self)
                            t.isVideo = (kind == "vide")
                            t.isAudio = (kind == "soun")
                        }
                    }
                }
            }
            if id >= 0 { tracks[id] = t }
        }
    }

    private static func parseMoof(_ b: [UInt8], ends: inout [Int: Int]) {
        for c in children(b, 8, b.count) where c.type == "traf" {
            var id = 0
            var base = 0
            var total = 0
            for c2 in children(b, c.payload, c.end) {
                let p = c2.payload
                if c2.type == "tfhd" { id = u32(b, p + 4) }
                if c2.type == "tfdt" { base = (p < b.count && b[p] == 1) ? u64(b, p + 4) : u32(b, p + 4) }
                if c2.type == "trun" {
                    let flags = u32(b, p) & 0xFF_FFFF
                    let count = u32(b, p + 4)
                    var q = p + 8
                    if flags & 0x1 != 0 { q += 4 }
                    if flags & 0x4 != 0 { q += 4 }
                    var fields = 0
                    for m in [0x100, 0x200, 0x400, 0x800] where flags & m != 0 { fields += 1 }
                    if flags & 0x100 != 0 && fields > 0 && count < 10_000_000 {
                        for i in 0..<count { total += u32(b, q + i * fields * 4) }
                    }
                }
            }
            ends[id] = max(ends[id] ?? 0, base + total)
        }
    }
}
