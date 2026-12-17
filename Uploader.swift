import Foundation
import CryptoKit
import Security

enum UploadError: LocalizedError {
    case badToken
    case locked
    case server(Int)
    case unreadable
    case photosDenied
    case folder
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .badToken: return "Code d'accès refusé par le PC."
        case .locked: return "PC verrouillé après trop d'essais ratés (10 min)."
        case .server(let c): return c == 404 ? "Fichier introuvable sur le PC." : "Erreur du PC (code \(c))."
        case .unreadable: return "Impossible de lire ce fichier."
        case .photosDenied: return "Accès à Photos refusé."
        case .folder: return "Les dossiers ne sont pas pris en charge (mets-les dans un .zip)."
        case .tooLarge: return "Impossible de réduire cette image sous la limite de taille."
        }
    }
}

struct RemoteFile: Codable, Identifiable, Hashable {
    let name: String
    let size: Int64
    var id: String { name }
}

/// Client HTTPS qui n'accepte QUE le certificat dont l'empreinte SHA-256 a été validée à l'association.
final class Uploader: NSObject, URLSessionTaskDelegate {
    /// nil = mode "capture" (utilisé uniquement pour l'association, sans envoyer le code d'accès)
    var pinnedFingerprint: String?
    private(set) var capturedFingerprint: String?
    var onProgress: ((Double) -> Void)?
    private var session: URLSession!

    override init() {
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 60 * 60 * 6
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let cert = chain.first else { return nil }
        let data = SecCertificateCopyData(cert) as Data
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func check(status: Int) throws {
        switch status {
        case 200: return
        case 401: throw UploadError.badToken
        case 429: throw UploadError.locked
        default: throw UploadError.server(status)
        }
    }

    // Vérification du certificat du PC
    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let fp = Uploader.fingerprint(of: trust) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        if let pinned = pinnedFingerprint {
            if fp == pinned {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
        } else {
            capturedFingerprint = fp
            completionHandler(.useCredential, URLCredential(trust: trust))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        onProgress?(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }

    private func url(_ host: String, _ port: Int, _ path: String) throws -> URL {
        guard let u = URL(string: "https://\(host):\(port)\(path)") else { throw URLError(.badURL) }
        return u
    }

    /// Étape d'association : récupère l'empreinte du certificat (aucun code d'accès envoyé).
    func fetchFingerprint(host: String, port: Int) async throws -> String {
        pinnedFingerprint = nil
        capturedFingerprint = nil
        let (_, resp) = try await session.data(from: try url(host, port, "/ping"))
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let fp = capturedFingerprint else { throw URLError(.badServerResponse) }
        return fp
    }

    /// Vérifie le code d'accès (une fois l'empreinte épinglée).
    func checkToken(host: String, port: Int, token: String) async throws {
        var req = URLRequest(url: try url(host, port, "/check"))
        req.setValue(token, forHTTPHeaderField: "X-Token")
        let (_, resp) = try await session.data(for: req)
        try Uploader.check(status: (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Liste des fichiers que le PC met à disposition de l'iPhone.
    func listFiles(host: String, port: Int, token: String) async throws -> [RemoteFile] {
        var req = URLRequest(url: try url(host, port, "/list"))
        req.setValue(token, forHTTPHeaderField: "X-Token")
        let (data, resp) = try await session.data(for: req)
        try Uploader.check(status: (resp as? HTTPURLResponse)?.statusCode ?? 0)
        return try JSONDecoder().decode([RemoteFile].self, from: data)
    }

    func upload(fileURL: URL, host: String, port: Int, token: String) async throws {
        var req = URLRequest(url: try url(host, port, "/upload"))
        req.httpMethod = "POST"
        req.setValue(token, forHTTPHeaderField: "X-Token")
        let name = fileURL.lastPathComponent
        req.setValue(name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "file",
                     forHTTPHeaderField: "X-Filename")
        req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        let (_, resp) = try await session.upload(for: req, fromFile: fileURL)
        try Uploader.check(status: (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
