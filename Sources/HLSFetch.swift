import Foundation
import CommonCrypto
import JavaScriptCore

struct DLHeaders {
    var referer: String
    var userAgent: String

    func apply(to req: inout URLRequest) {
        if !referer.isEmpty {
            req.setValue(referer, forHTTPHeaderField: "Referer")
            if let u = URL(string: referer), let s = u.scheme, let h = u.host {
                req.setValue("\(s)://\(h)", forHTTPHeaderField: "Origin")
            }
        }
        if !userAgent.isEmpty { req.setValue(userAgent, forHTTPHeaderField: "User-Agent") }
    }
}

enum DLError: LocalizedError {
    case http(Int)
    case live
    case drm
    case empty
    case convert(String)
    case unsupported(String)
    case cancelled
    case page(String)

    var errorDescription: String? {
        switch self {
        case .http(let c): return "Le site a refusé (code \(c))."
        case .live: return "Direct en cours : ce n'est pas pris en charge."
        case .drm: return "Contenu protégé (DRM) : impossible, et ce n'est pas le but."
        case .empty: return "Rien à télécharger."
        case .convert(let m): return "Conversion impossible : \(m)"
        case .unsupported(let m): return m
        case .cancelled: return "Annulé."
        case .page(let m): return m
        }
    }
}

enum HLSFetch {
    static func data(_ url: URL, range: ClosedRange<Int>? = nil, headers: DLHeaders) async throws -> Data {
        var lastError: Error = DLError.empty
        for attempt in 0..<4 {
            try Task.checkCancellation()
            do {
                var req = URLRequest(url: url)
                req.timeoutInterval = 30
                headers.apply(to: &req)
                if let r = range { req.setValue("bytes=\(r.lowerBound)-\(r.upperBound)", forHTTPHeaderField: "Range") }
                let (d, resp) = try await URLSession.shared.data(for: req)
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                    if h.statusCode == 403 || h.statusCode == 401 || h.statusCode == 404 { throw DLError.http(h.statusCode) }
                    lastError = DLError.http(h.statusCode)
                } else {
                    return d
                }
            } catch is CancellationError {
                throw DLError.cancelled
            } catch let e as DLError {
                throw e
            } catch {
                lastError = error
            }
            try? await Task.sleep(nanoseconds: UInt64(400_000_000 * (attempt + 1)))
        }
        throw lastError
    }

    static func text(_ url: URL, headers: DLHeaders) async throws -> String {
        let d = try await data(url, headers: headers)
        return String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
    }

    /// AES-128 en mode CBC avec bourrage PKCS7 (le chiffrement HLS standard et public).
    static func decrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        guard key.count == 16, iv.count == 16 else { throw DLError.convert("clé de déchiffrement invalide") }
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { outPtr in
            data.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    iv.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES),
                                CCOptions(kCCOptionPKCS7Padding),
                                keyPtr.baseAddress, 16, ivPtr.baseAddress,
                                inPtr.baseAddress, data.count,
                                outPtr.baseAddress, outCount, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw DLError.convert("déchiffrement échoué (\(status))") }
        out.removeSubrange(moved..<out.count)
        return out
    }
}

/// Convertit des segments MPEG-TS en MP4 avec mux.js, exécuté dans JavaScriptCore (aucun réseau).
final class TSTransmuxer {
    private let ctx: JSContext
    private var failed: String?

    init() throws {
        guard let c = JSContext() else { throw DLError.convert("moteur JavaScript indisponible") }
        ctx = c
        c.exceptionHandler = { [weak self] _, e in self?.failed = e?.toString() }
        c.evaluateScript(MuxScript.source)
        if let f = failed { throw DLError.convert(f) }
        guard c.objectForKeyedSubscript("tmPushAt")?.isUndefined == false else {
            throw DLError.convert("convertisseur introuvable")
        }
    }

    func push(_ ts: Data, at seconds: Double) throws -> Data {
        failed = nil
        ctx.setObject("", forKeyedSubscript: "tmErr" as NSString)
        let r = ctx.objectForKeyedSubscript("tmPushAt")?.call(withArguments: [ts.base64EncodedString(), seconds])
        if let f = failed { throw DLError.convert(f) }
        let err = ctx.objectForKeyedSubscript("tmErr")?.toString() ?? ""
        if !err.isEmpty && err != "undefined" { throw DLError.convert(err) }
        guard let b64 = r?.toString(), let d = Data(base64Encoded: b64) else { return Data() }
        return d
    }
}
