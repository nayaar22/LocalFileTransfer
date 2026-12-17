import Foundation
import Security

/// Télécharge un fichier depuis le PC (mêmes règles de sécurité : certificat épinglé obligatoire).
final class Downloader: NSObject, URLSessionDownloadDelegate {
    var pinnedFingerprint: String?
    var onProgress: ((Double) -> Void)?

    private var session: URLSession!
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var pendingError: Error?

    override init() {
        super.init()
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 120
        cfg.timeoutIntervalForResource = 60 * 60 * 6
        session = URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }

    func download(host: String, port: Int, token: String, name: String, to dest: URL) async throws {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.port = port
        comps.path = "/download"
        comps.percentEncodedQuery = "name=" + (name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        guard let url = comps.url else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.setValue(token, forHTTPHeaderField: "X-Token")
        destination = dest
        pendingError = nil
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            session.downloadTask(with: req).resume()
        }
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let fp = Uploader.fingerprint(of: trust),
              let pinned = pinnedFingerprint, fp == pinned else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            try Uploader.check(status: code)
            guard let dest = destination else { return }
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
        } catch {
            pendingError = error
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        onProgress?(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let c = continuation else { return }
        continuation = nil
        if let error = error {
            c.resume(throwing: error)
        } else if let pending = pendingError {
            c.resume(throwing: pending)
        } else {
            c.resume()
        }
    }
}
