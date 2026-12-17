import Foundation

struct HLSKey {
    var uri: URL
    var iv: Data?
}

struct HLSMap {
    var url: URL
    var range: ClosedRange<Int>?
}

struct HLSSegment {
    var url: URL
    var duration: Double
    var seq: Int
    var key: HLSKey?
    var map: HLSMap?
    var range: ClosedRange<Int>?
}

struct HLSVariant: Identifiable {
    var id: String { url.absoluteString }
    var url: URL
    var bandwidth: Int
    var resolution: String?
    var audioGroup: String?

    var label: String {
        var parts: [String] = []
        if let r = resolution, let h = r.split(separator: "x").last { parts.append("\(h)p") }
        if bandwidth > 0 { parts.append(String(format: "%.1f Mbit/s", Double(bandwidth) / 1_000_000)) }
        return parts.isEmpty ? "Qualité par défaut" : parts.joined(separator: " • ")
    }
}

struct HLSAudioTrack {
    var group: String
    var name: String
    var url: URL?
    var isDefault: Bool
}

struct HLSMaster {
    var variants: [HLSVariant]
    var audios: [HLSAudioTrack]
}

struct HLSMedia {
    var segments: [HLSSegment]
    var ended: Bool
    var protected: Bool      // chiffrement DRM (SAMPLE-AES, Widevine, FairPlay…) : refusé
    var totalDuration: Double { segments.reduce(0) { $0 + $1.duration } }
}

enum HLSParsed {
    case master(HLSMaster)
    case media(HLSMedia)
}

enum HLSParser {
    /// Lit `CLE=valeur,CLE2="valeur, avec virgule"`.
    static func attributes(_ s: String) -> [String: String] {
        var result: [String: String] = [:]
        var key = ""
        var value = ""
        var inKey = true
        var inQuotes = false
        func commit() {
            let k = key.trimmingCharacters(in: .whitespaces)
            if !k.isEmpty { result[k.uppercased()] = value }
            key = ""; value = ""; inKey = true
        }
        for ch in s {
            if inKey {
                if ch == "=" { inKey = false } else if ch == "," { commit() } else { key.append(ch) }
            } else if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                commit()
            } else {
                value.append(ch)
            }
        }
        commit()
        return result
    }

    static func parseRange(_ s: String) -> (length: Int, offset: Int?)? {
        let parts = s.split(separator: "@")
        guard let l = Int(parts[0]) else { return nil }
        return (l, parts.count > 1 ? Int(parts[1]) : nil)
    }

    static func parse(text: String, base: URL) -> HLSParsed? {
        let lines = text.replacingOccurrences(of: "\r", with: "")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard lines.first?.hasPrefix("#EXTM3U") == true else { return nil }

        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) {
            return .master(parseMaster(lines, base: base))
        }
        return .media(parseMedia(lines, base: base))
    }

    private static func parseMaster(_ lines: [String], base: URL) -> HLSMaster {
        var variants: [HLSVariant] = []
        var audios: [HLSAudioTrack] = []
        var pending: [String: String]?
        for line in lines {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                pending = attributes(String(line.dropFirst("#EXT-X-STREAM-INF:".count)))
            } else if line.hasPrefix("#EXT-X-MEDIA:") {
                let a = attributes(String(line.dropFirst("#EXT-X-MEDIA:".count)))
                if a["TYPE"] == "AUDIO" {
                    audios.append(HLSAudioTrack(
                        group: a["GROUP-ID"] ?? "",
                        name: a["NAME"] ?? "Audio",
                        url: a["URI"].flatMap { URL(string: $0, relativeTo: base)?.absoluteURL },
                        isDefault: a["DEFAULT"] == "YES"))
                }
            } else if !line.hasPrefix("#"), let a = pending {
                if let u = URL(string: line, relativeTo: base)?.absoluteURL {
                    variants.append(HLSVariant(url: u,
                                               bandwidth: Int(a["AVERAGE-BANDWIDTH"] ?? a["BANDWIDTH"] ?? "") ?? 0,
                                               resolution: a["RESOLUTION"],
                                               audioGroup: a["AUDIO"]))
                }
                pending = nil
            }
        }
        variants.sort { $0.bandwidth > $1.bandwidth }
        return HLSMaster(variants: variants, audios: audios)
    }

    private static func parseMedia(_ lines: [String], base: URL) -> HLSMedia {
        var segments: [HLSSegment] = []
        var seq = 0
        var key: HLSKey?
        var map: HLSMap?
        var ended = false
        var protected = false
        var duration = 0.0
        var range: ClosedRange<Int>?
        var pendingRange: (length: Int, offset: Int?)?
        var lastEnd: [String: Int] = [:]

        for line in lines {
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                seq = Int(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line.hasPrefix("#EXTINF:") {
                let v = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? ""
                duration = Double(v) ?? 0
            } else if line.hasPrefix("#EXT-X-BYTERANGE:") {
                pendingRange = parseRange(String(line.dropFirst("#EXT-X-BYTERANGE:".count)))
            } else if line.hasPrefix("#EXT-X-ENDLIST") {
                ended = true
            } else if line.hasPrefix("#EXT-X-KEY:") {
                let a = attributes(String(line.dropFirst("#EXT-X-KEY:".count)))
                let method = (a["METHOD"] ?? "NONE").uppercased()
                let format = (a["KEYFORMAT"] ?? "identity").lowercased()
                if method == "NONE" {
                    key = nil
                } else if method == "AES-128" && format == "identity", let u = a["URI"],
                          let ku = URL(string: u, relativeTo: base)?.absoluteURL {
                    key = HLSKey(uri: ku, iv: a["IV"].flatMap(parseIV))
                } else {
                    protected = true          // SAMPLE-AES, FairPlay, Widevine… : DRM
                    key = nil
                }
            } else if line.hasPrefix("#EXT-X-SESSION-KEY:") || line.hasPrefix("#EXT-X-MAP:") {
                if line.hasPrefix("#EXT-X-MAP:") {
                    let a = attributes(String(line.dropFirst("#EXT-X-MAP:".count)))
                    if let u = a["URI"], let mu = URL(string: u, relativeTo: base)?.absoluteURL {
                        var r: ClosedRange<Int>?
                        if let br = a["BYTERANGE"], let p = parseRange(br) {
                            let o = p.offset ?? 0
                            r = o...(o + p.length - 1)
                        }
                        map = HLSMap(url: mu, range: r)
                    }
                }
            } else if !line.hasPrefix("#") {
                guard let u = URL(string: line, relativeTo: base)?.absoluteURL else { continue }
                range = nil
                if let p = pendingRange {
                    let off = p.offset ?? (lastEnd[u.absoluteString] ?? 0)
                    range = off...(off + p.length - 1)
                    lastEnd[u.absoluteString] = off + p.length
                    pendingRange = nil
                }
                segments.append(HLSSegment(url: u, duration: duration, seq: seq, key: key, map: map, range: range))
                seq += 1
                duration = 0
            }
        }
        return HLSMedia(segments: segments, ended: ended, protected: protected)
    }

    /// IV écrit en hexadécimal (0x…) → 16 octets.
    static func parseIV(_ s: String) -> Data? {
        var h = s
        if h.lowercased().hasPrefix("0x") { h = String(h.dropFirst(2)) }
        if h.count % 2 == 1 { h = "0" + h }
        var bytes: [UInt8] = []
        var idx = h.startIndex
        while idx < h.endIndex {
            let next = h.index(idx, offsetBy: 2)
            guard let b = UInt8(h[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        guard bytes.count <= 16 else { return nil }
        return Data(repeating: 0, count: 16 - bytes.count) + Data(bytes)
    }

    /// Sans IV explicite, le vecteur est le numéro de séquence du segment sur 16 octets (grand-boutiste).
    static func sequenceIV(_ seq: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: 16)
        var v = UInt64(max(0, seq))
        var i = 15
        while v > 0 && i >= 8 {
            bytes[i] = UInt8(v & 0xFF)
            v >>= 8
            i -= 1
        }
        return Data(bytes)
    }
}
