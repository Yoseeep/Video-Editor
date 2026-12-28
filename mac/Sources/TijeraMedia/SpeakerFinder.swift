import FluidAudio
import Foundation
import TijeraCore

/// Dice quién habla en cada momento, sin salir del Mac. Usa unos modelos que solo se descargan si se pide.
public enum SpeakerFinder {
    public static let downloadBytes = 21_000_000

    private static func folder(in models: URL) -> URL { models.appending(path: "Personas", directoryHint: .isDirectory) }

    public static func isInstalled(in models: URL) -> Bool {
        FileManager.default.fileExists(atPath: folder(in: models).path)
    }

    /// Los descarga aparte y los coloca al final: si se corta, no quedan a medias.
    public static func install(into models: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !isInstalled(in: models) else { return }
        let files = FileManager.default, draft = files.temporaryDirectory.appending(path: "tijera-personas-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: draft) }
        do {
            try files.createDirectory(at: draft, withIntermediateDirectories: true)
            _ = try await OfflineDiarizerModels.load(from: draft) { progress($0.fractionCompleted) }
        } catch {
            try Task.checkCancellation()
            throw MediaError.downloadFailed
        }
        try Task.checkCancellation()
        do {
            try files.createDirectory(at: models, withIntermediateDirectories: true)
            try files.moveItem(at: draft, to: folder(in: models))
        } catch {
            // Otra ventana puede haberlo descargado mientras tanto.
            guard isInstalled(in: models) else { throw MediaError.modelNotSaved }
        }
    }

    /// Lo ya dividido se conserva.
    public static func remove(from models: URL) throws {
        try FileManager.default.removeItem(at: folder(in: models))
        removeIfEmpty(models)
    }

    /// Los ratos de cada persona, tal como los da el modelo. Sin voz, ninguno.
    public static func turns(in voice: URL, models: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn] {
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Buscar quién habla")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        do {
            let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig())
            manager.initialize(models: try await OfflineDiarizerModels.load(from: folder(in: models)))
            let result = try await manager.process(voice) { done, total in if total > 0 { progress(Double(done) / Double(total)) } }
            try Task.checkCancellation()
            let names = result.segments.map(\.speakerId)
            return result.segments.map {
                SpeakerTurn(speaker: names.firstIndex(of: $0.speakerId)!, range: TimeRange(start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)))
            }
        } catch OfflineDiarizationError.noSpeechDetected {
            return []
        } catch {
            try Task.checkCancellation()
            throw MediaError.speakersFailed(error.localizedDescription)
        }
    }
}

/// Borra la carpeta de los modelos si ya no queda ninguno.
func removeIfEmpty(_ folder: URL) {
    if (try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.isEmpty == true { try? FileManager.default.removeItem(at: folder) }
}
