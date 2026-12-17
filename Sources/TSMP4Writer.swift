import Foundation
import JavaScriptCore

/// Convertit des segments MPEG-TS (H.264 + AAC) en un MP4 classique, sans réencodage, avec JavaScriptCore.
/// Contrairement au MP4 « fragmenté » de mux.js, le résultat est un fichier standard (tables d'échantillons,
/// durées exactes) que iOS et Photos lisent sans difficulté.
final class TSMP4Writer {
    private let ctx: JSContext
    private var failed: String?

    init() throws {
        guard let c = JSContext() else { throw DLError.convert("moteur JavaScript indisponible") }
        ctx = c
        c.exceptionHandler = { [weak self] _, e in self?.failed = e?.toString() }
        c.evaluateScript(TSMP4Script.source)
        if let f = failed { throw DLError.convert(f) }
        guard c.objectForKeyedSubscript("tsPush")?.isUndefined == false else {
            throw DLError.convert("convertisseur introuvable")
        }
        _ = c.evaluateScript("tsInit()")
    }

    private func call(_ name: String, _ args: [Any]) throws -> Data {
        failed = nil
        let r = ctx.objectForKeyedSubscript(name)?.call(withArguments: args)
        if let f = failed { throw DLError.convert(f) }
        guard let s = r?.toString() else { return Data() }
        if s.hasPrefix("ERR:") { throw DLError.convert(String(s.dropFirst(4))) }
        return Data(base64Encoded: s) ?? Data()
    }

    /// Boîte « ftyp » à écrire au début du fichier.
    func header() throws -> Data {
        try call("tsHeaderB64", [])
    }

    /// Octets de données (à ajouter dans « mdat ») pour un segment.
    func push(_ ts: Data) throws -> Data {
        try call("tsPush", [ts.base64EncodedString()])
    }

    /// Boîte « moov » ; `base` est la position, dans le fichier, du premier octet de données.
    func finish(base: Int) throws -> Data {
        try call("tsFinish", [base])
    }

    var info: String {
        ctx.evaluateScript("tsInfo()")?.toString() ?? ""
    }
}
