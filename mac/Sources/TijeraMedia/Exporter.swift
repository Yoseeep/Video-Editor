import AVFoundation
import TijeraCore

public enum Exporter {
    /// Escribe el resultado en un temporal y solo lo mueve a su sitio cuando está completo.
    public static func export(_ asset: AVAsset, source: URL, map: CutMap, to destination: URL,
                              progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !isSameFile(source, destination) else { throw MediaError.wouldOverwriteSource }
        let edited = try await CompositionBuilder.build(from: asset, map: map)
        let files = FileManager.default
        guard files.isWritableFile(atPath: destination.deletingLastPathComponent().path),
              let folder = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        else { throw MediaError.cannotWrite }
        defer { try? files.removeItem(at: folder) }

        let preset = try await usesHEVC(asset) ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        // Sin esto, el Mac podría dormirse solo a mitad de una exportación larga.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Exportar un vídeo")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        // Nadie más los modifica mientras se exporta.
        nonisolated(unsafe) let media = edited
        let temporary: URL
        do {
            temporary = try await StallGuard.run(limit: .seconds(60), attempts: 2) { attempt in
                let file = folder.appending(path: "\(UUID().uuidString).mp4")
                try await write(media, preset: preset, to: file) { value in
                    // El tamaño escrito también cuenta: en vídeos largos el porcentaje puede tardar en cambiar.
                    attempt.alive(value + Double(bytes(in: folder)))
                    if attempt.isCurrent { progress(value) }
                }
                return file
            }
        } catch {
            try Task.checkCancellation()
            if error is MediaError { throw error }
            throw isOutOfSpace(error) ? MediaError.cannotWrite : MediaError.exportFailed(error is StallGuard.Stalled ? "" : error.localizedDescription)
        }
        try Task.checkCancellation()
        do {
            _ = try files.replaceItemAt(destination, withItemAt: temporary)
        } catch {
            throw MediaError.cannotWrite
        }
        progress(1)
    }

    private static func write(_ media: EditedMedia, preset: String, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let created = AVAssetExportSession(asset: media.composition, presetName: preset) else { throw MediaError.exportFailed("") }
        created.audioMix = media.audioMix
        // Solo se consulta su progreso mientras exporta, algo que la clase permite.
        nonisolated(unsafe) let session = created
        let monitor = Task {
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let value) = state { progress(value.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        try await session.export(to: file, as: .mp4)
    }

    private static func bytes(in folder: URL) -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.reduce(0) { $0 + (((try? FileManager.default.attributesOfItem(atPath: $1.path))?[.size] as? Int) ?? 0) }
    }

    private static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        if a.resolvingSymlinksInPath().standardizedFileURL == b.resolvingSymlinksInPath().standardizedFileURL { return true }
        func identifier(_ url: URL) -> (any NSObjectProtocol)? {
            try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        }
        guard let first = identifier(a), let second = identifier(b) else { return false }
        return first.isEqual(second)
    }

    private static func usesHEVC(_ asset: AVAsset) async throws -> Bool {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { return false }
        let (formats, characteristics) = try await track.load(.formatDescriptions, .mediaCharacteristics)
        return characteristics.contains(.containsHDRVideo) || formats.contains {
            [kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha, kCMVideoCodecType_DolbyVisionHEVC].contains(CMFormatDescriptionGetMediaSubType($0))
        }
    }

    private static func isOutOfSpace(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.code == AVError.diskFull.rawValue || error.code == NSFileWriteOutOfSpaceError
            || (error.userInfo[NSUnderlyingErrorKey] as? any Error).map(isOutOfSpace) ?? false
    }
}
