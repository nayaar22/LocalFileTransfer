import Foundation

/// Petit résumé technique d'un fichier vidéo, pour comprendre pourquoi iOS ne le lit pas.
enum Diag {
    static func describe(_ url: URL, kind: String) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "fichier illisible" }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 400_000)) ?? Data()
        let bytes = [UInt8](head)
        func has(_ s: String) -> Bool {
            let p = Array(s.utf8)
            guard bytes.count >= p.count else { return false }
            var i = 0
            let last = bytes.count - p.count
            while i <= last {
                if bytes[i] == p[0] && bytes[i + 1] == p[1] && bytes[i + 2] == p[2] && bytes[i + 3] == p[3] { return true }
                i += 1
            }
            return false
        }
        var found: [String] = []
        for t in ["ftyp", "moov", "moof", "sidx", "avc1", "avc3", "hvc1", "hev1", "av01", "vp09", "mp4a", "ec-3", "ac-3", "Opus", "encv", "enca", "sinf", "tenc", "pssh"] where has(t) {
            found.append(t)
        }
        let first = bytes.prefix(12).map { String(format: "%02x", $0) }.joined()
        let protected = has("encv") || has("enca") || has("sinf") || has("tenc") || has("pssh")
        var s = "type \(kind) ; boîtes : " + found.joined(separator: ",") + " ; début " + first
        if protected { s += " ; CONTENU CHIFFRÉ (DRM) : non pris en charge" }
        return s
    }
}
