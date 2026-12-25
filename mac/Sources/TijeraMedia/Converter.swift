import AVFoundation
import CryptoKit
import Foundation
import Synchronization

/// Convierte los formatos que macOS no abre. Es un FFmpeg aparte que solo se descarga si hace falta.
public struct Converter: Sendable {
    public static let downloadBytes = 16_654_912
    static let downloadURL = URL(string: "https://github.com/Yoseeep/Video-Editor/releases/download/converter-1/ffmpeg-macos-arm64")!
    static let sha256 = "10321eb7b933e3e4c504d8b2e6da82fe8329db6d968df9852d5205a5e92686c0"

    let binary: URL

    public init(binary: URL) {
        self.binary = binary
    }

    /// El conversor ya descargado, si existe y no está alterado.
    public static func installed(in folder: URL) -> Converter? {
        let binary = folder.appending(path: "ffmpeg")
        return isGenuine(binary) ? Converter(binary: binary) : nil
    }

    public static func install(into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Converter {
        try await install(into: folder, from: downloadURL, progress: progress)
    }

    static func install(into folder: URL, from url: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> Converter {
        if let ready = installed(in: folder) { return ready }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let downloaded: URL
        do {
            downloaded = try await session.download(from: url, delegate: DownloadProgress(report: progress)).0
        } catch {
            try Task.checkCancellation()
            throw MediaError.downloadFailed
        }
        defer { try? FileManager.default.removeItem(at: downloaded) }
        guard isGenuine(downloaded) else { throw MediaError.downloadFailed }
        let binary = folder.appending(path: "ffmpeg")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: binary)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: downloaded.path)
            try FileManager.default.moveItem(at: downloaded, to: binary)
        } catch {
            throw MediaError.cannotWrite
        }
        return Converter(binary: binary)
    }

    /// Crea en `folder` una copia que macOS puede leer. Si basta con cambiar el contenedor, la imagen no se toca.
    public func convert(_ source: URL, into folder: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Convertir un vídeo")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let output = folder.appending(path: "convertido-\(UUID().uuidString).mov")
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: output) } }

        let info = try await run(["-i", "file:" + source.path], onProgress: { _ in }).errors
        let duration = Self.duration(in: info)
        let report: @Sendable (Double) -> Void = { seconds in
            if let duration, duration > 0 { progress(min(seconds / duration, 1)) }
        }
        let copyVideo = info.contains(/Video: (h264|hevc|prores)/), copyAudio = !info.contains("Audio:") || info.contains(/Audio: aac/)
        let attempts: [(video: Bool, audio: Bool)] = copyVideo ? [(true, copyAudio), (false, false)] : [(false, copyAudio), (false, false)]

        var lastError = ""
        for attempt in attempts {
            let video = attempt.video
                ? ["-c:v", "copy"] + (info.contains("Video: hevc") ? ["-tag:v", "hvc1"] : [])
                : ["-c:v", "hevc_videotoolbox", "-allow_sw", "1", "-q:v", "70", "-tag:v", "hvc1"]
            let audio = attempt.audio ? ["-c:a", "copy"] : ["-c:a", "aac", "-b:a", "192k"]
            let result = try await run(["-y", "-i", "file:" + source.path, "-map", "0:v:0", "-map", "0:a?", "-sn", "-dn"]
                + video + audio + ["-fps_mode", "passthrough", "-f", "mov", "file:" + output.path], onProgress: report)
            if result.status == 0, case .ready? = try? await MediaOpener.inspect(output) {
                finished = true
                return output
            }
            lastError = result.errors
        }
        throw MediaError.conversionFailed(Self.summary(of: lastError.isEmpty ? info : lastError))
    }

    private static func isGenuine(_ file: URL) -> Bool {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() == sha256
    }

    private static func duration(in info: String) -> Double? {
        guard let match = info.firstMatch(of: /Duration: (\d+):(\d+):([\d.]+)/),
              let hours = Double(match.1), let minutes = Double(match.2), let seconds = Double(match.3) else { return nil }
        return hours * 3_600 + minutes * 60 + seconds
    }

    private static func summary(of errors: String) -> String {
        errors.split(separator: "\n").last.map(String.init) ?? "FFmpeg"
    }

    /// Los argumentos se pasan como lista: el nombre del archivo nunca llega a un intérprete de comandos.
    private func run(_ arguments: [String], onProgress: @escaping @Sendable (Double) -> Void) async throws -> (status: Int32, errors: String) {
        let process = Process()
        process.executableURL = binary
        process.arguments = ["-hide_banner", "-nostdin", "-nostats", "-progress", "pipe:1"] + arguments
        let output = Pipe(), errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        let collected = Mutex(Data())
        nonisolated(unsafe) let running = process
        let status = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
                let readers = DispatchGroup()
                func read(_ pipe: Pipe, _ handle: @escaping @Sendable (Data) -> Void) {
                    readers.enter()
                    pipe.fileHandleForReading.readabilityHandler = { file in
                        let data = file.availableData
                        if data.isEmpty { file.readabilityHandler = nil; readers.leave() } else { handle(data) }
                    }
                }
                read(output) { data in
                    if let text = String(data: data, encoding: .utf8), let match = text.matches(of: /out_time_us=(\d+)/).last,
                       let time = Double(match.1) { onProgress(time / 1_000_000) }
                }
                read(errors) { data in collected.withLock { $0.append(data) } }
                running.terminationHandler = { process in
                    let status = process.terminationStatus
                    readers.notify(queue: .global()) { continuation.resume(returning: status) }
                }
                do {
                    try Task.checkCancellation()
                    try running.run()
                    if Task.isCancelled { running.terminate() }
                } catch {
                    output.fileHandleForReading.readabilityHandler = nil
                    errors.fileHandleForReading.readabilityHandler = nil
                    continuation.resume(throwing: error is CancellationError ? error : MediaError.conversionFailed(error.localizedDescription))
                }
            }
        } onCancel: {
            if running.isRunning { running.terminate() }
        }
        try Task.checkCancellation()
        return (status, collected.withLock { String(decoding: $0, as: UTF8.self) })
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
