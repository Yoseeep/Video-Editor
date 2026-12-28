import CryptoKit
import Foundation

/// Lo que la app descarga aparte, comprobado antes de usarlo.
enum Download {
    /// Un archivo temporal, que ha de borrar quien lo pide.
    static func file(from url: URL, sha256: String, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let downloaded: URL
        do {
            downloaded = try await session.download(from: url, delegate: DownloadProgress(report: progress)).0
        } catch {
            try Task.checkCancellation()
            throw MediaError.downloadFailed
        }
        guard isGenuine(downloaded, sha256: sha256) else {
            try? FileManager.default.removeItem(at: downloaded)
            throw MediaError.downloadFailed
        }
        return downloaded
    }

    static func isGenuine(_ file: URL, sha256: String) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }
}

private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, Sendable {
    let report: @Sendable (Double) -> Void
    init(report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
        if total > 0 { report(Double(written) / Double(total)) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}
