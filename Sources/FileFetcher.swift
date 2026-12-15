import Foundation

/// Téléchargement d'un fichier direct, avec progression et annulation.
final class FileFetcher: NSObject, URLSessionDownloadDelegate {
    private var session: URLSession?
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private let onProgress: (Double, Int64) -> Void
    private var lastReport = Date.distantPast

    init(onProgress: @escaping (Double, Int64) -> Void) {
        self.onProgress = onProgress
    }

    func fetch(_ url: URL, headers: DLHeaders) async throws -> (URL, URLResponse) {
        var req = URLRequest(url: url)
        req.timeoutInterval = 60
        headers.apply(to: &req)
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        session = s
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<(URL, URLResponse), Error>) in
                self.continuation = c
                s.downloadTask(with: req).resume()
            }
        } onCancel: {
            s.invalidateAndCancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        let now = Date()
        guard now.timeIntervalSince(lastReport) > 0.2 else { return }
        lastReport = now
        let p = totalBytesExpectedToWrite > 0 ? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) : 0
        onProgress(p, totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Le fichier temporaire disparaît à la fin de cette méthode : on le déplace tout de suite.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent("dl-" + UUID().uuidString)
        do {
            try FileManager.default.moveItem(at: location, to: keep)
            if let h = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
                try? FileManager.default.removeItem(at: keep)
                finish(.failure(DLError.http(h.statusCode)))
            } else if let r = downloadTask.response {
                finish(.success((keep, r)))
            } else {
                finish(.failure(DLError.empty))
            }
        } catch {
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = error {
            finish(.failure((e as? URLError)?.code == .cancelled ? DLError.cancelled : e))
        }
        session.finishTasksAndInvalidate()
    }

    private func finish(_ r: Result<(URL, URLResponse), Error>) {
        guard let c = continuation else { return }
        continuation = nil
        c.resume(with: r)
    }
}
