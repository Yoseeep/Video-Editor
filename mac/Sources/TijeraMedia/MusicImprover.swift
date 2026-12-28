import AVFoundation
import CoreML
import TijeraCore

/// Vuelve a sacar la música con HTDemucs, que la distingue mejor cuando llega con eco. Es un modelo aparte, que solo se descarga si se pide.
public enum MusicImprover {
    public static let downloadBytes = 0
    static let downloadURL = URL(string: "https://github.com/Yoseeep/Video-Editor/releases/download/music-1/musica.zip")!
    static let sha256 = ""
    /// Si el modelo está ya en su sitio de descarga. Mientras no lo esté, la app no lo ofrece.
    public static var isPublished: Bool { !sha256.isEmpty }

    private static let name = "musica.mlmodelc"
    private static let chunk = 16_384

    // MARK: El modelo

    public static func isInstalled(in models: URL) -> Bool {
        FileManager.default.fileExists(atPath: models.appending(path: name).path)
    }

    public static func install(into models: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await install(into: models, from: downloadURL, sha256: sha256, progress: progress)
    }

    static func install(into models: URL, from url: URL, sha256: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !isInstalled(in: models) else { return }
        let zip = try await Download.file(from: url, sha256: sha256, progress: progress), files = FileManager.default
        let draft = files.temporaryDirectory.appending(path: "tijera-musica-\(UUID().uuidString)")
        defer { [zip, draft].forEach { try? files.removeItem(at: $0) } }
        do {
            try ditto(["-x", "-k", zip.path, draft.path])
            try files.createDirectory(at: models, withIntermediateDirectories: true)
            try files.moveItem(at: draft.appending(path: name), to: models.appending(path: name))
        } catch {
            // Otra ventana puede haberlo descargado mientras tanto.
            guard isInstalled(in: models) else { throw MediaError.modelNotSaved }
        }
    }

    /// Lo ya mejorado se conserva.
    public static func remove(from models: URL) throws {
        try FileManager.default.removeItem(at: models.appending(path: name))
        removeIfEmpty(models)
    }

    static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/ditto")
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw MediaError.cannotWrite }
    }

    // MARK: Mejorar

    /// Lo que ocuparán los dos archivos, como mucho.
    public static func estimatedBytes(duration: Double) -> Int {
        Int(duration) * TrackWriter.bitsPerChannel * 2 * 2 / 8
    }

    /// Escribe en `folder` la música y el ambiente mejorados, junto a los de antes. Devuelve `false`, y no deja nada, si no hay música.
    public static func improve(_ asset: AVAsset, trackID: CMPersistentTrackID, in folder: URL, models: URL,
                               progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        try await improve(asset, trackID: trackID, in: folder, network: {
            let model = try MLModel(contentsOf: models.appending(path: name))
            return { try run(model, $0, $1) }
        }, progress: progress)
    }

    static func improve(_ asset: AVAsset, trackID: CMPersistentTrackID, in folder: URL, network: @escaping @Sendable () throws -> MusicExtractor.Extract,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first(where: { $0.trackID == trackID }) else { throw MediaError.noAudio }
        let duration = try await asset.load(.duration).seconds
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, free < estimatedBytes(duration: duration) {
            throw MediaError.diskFull
        }
        let source = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription?.mChannelsPerFrame ?? 2, channels = min(max(source, 1), 2)
        nonisolated(unsafe) let original = try TrackReader(asset: asset, track: track, channels: channels, sampleRate: MusicExtractor.sampleRate)
        // Lo que no es voz: de ahí se quita la música nueva, así que la voz sigue fuera.
        var parts: [TrackReader] = []
        for source in [TrackSource.music(trackID), .background(trackID)] {
            let url = folder.appending(path: source.file!)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            let file = AVURLAsset(url: url)
            guard let track = try await file.loadTracks(withMediaType: .audio).first else { throw MediaError.separationFailed("") }
            parts.append(try TrackReader(asset: file, track: track, channels: channels, sampleRate: MusicExtractor.sampleRate))
        }
        nonisolated(unsafe) let rest = parts
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Mejorar la música")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        return try await onOwnQueue("musica") { isCancelled in
            let id = UUID().uuidString, sources = [TrackSource.fineMusic(trackID), .fineBackground(trackID)]
            let drafts = sources.map { folder.appending(path: "separando-\(id)-\($0.file!)") }
            defer { drafts.forEach { try? FileManager.default.removeItem(at: $0) } }
            do {
                guard try split(original, rest: rest, duration: duration, music: drafts[0], background: drafts[1], network: network(), isCancelled: isCancelled, progress: progress) else { return false }
                for (source, draft) in zip(sources, drafts) { _ = try FileManager.default.replaceItemAt(folder.appending(path: source.file!), withItemAt: draft) }
                return true
            } catch let error where !(error is CancellationError || error is MediaError) {
                throw MediaError.separationFailed(error.localizedDescription)
            }
        }
    }

    /// Dice si ha encontrado música.
    private static func split(_ original: TrackReader, rest: [TrackReader], duration: Double, music: URL, background: URL, network: @escaping MusicExtractor.Extract,
                              isCancelled: () -> Bool, progress: (Double) -> Void) throws -> Bool {
        let format = original.format, total = Int((duration * format.sampleRate).rounded())
        var extractor = MusicExtractor(channels: Int(format.channelCount), extract: network)
        let files = (music: try TrackWriter(music, format: format), background: try TrackWriter(background, format: format))
        var loudness = Loudness(), done = 0
        func write(_ found: [[Float]]) throws {
            guard let count = found.first?.count, count > 0 else { return }
            var left = found.map { $0.map { -$0 } }
            for part in rest {
                for (channel, samples) in part.read(count).enumerated() { for index in 0..<count { left[channel][index] += samples[index] } }
            }
            try files.music.write(found)
            try files.background.write(left)
            loudness.add(found)
        }
        while done < total {
            if isCancelled() { throw CancellationError() }
            let count = min(chunk, total - done)
            // Sin esto, lo que devuelve el modelo se acumularía hasta el final del vídeo.
            try autoreleasepool { try write(extractor.process(original.read(count))) }
            done += count
            progress(Double(done) / Double(total))
        }
        try autoreleasepool { try write(extractor.finish()) }
        for reader in [original] + rest { try reader.check() }
        try files.music.close(expecting: total)
        try files.background.close(expecting: total)
        return loudness.isHeard
    }

    private static func run(_ model: MLModel, _ spectrum: [Float], _ wave: [Float]) throws -> (spectrum: [Float], wave: [Float]) {
        let inputs = ["x": MLMultiArray(MLShapedArray(scalars: spectrum, shape: [1, 4, MusicExtractor.bins, MusicExtractor.frames])),
                      "xt": MLMultiArray(MLShapedArray(scalars: wave, shape: [1, 2, MusicExtractor.segment]))]
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
        guard let spectrum = result.featureValue(for: "spec")?.multiArrayValue, let wave = result.featureValue(for: "wave")?.multiArrayValue else {
            throw MediaError.separationFailed("")
        }
        return (MLShapedArray<Float>(spectrum).scalars, MLShapedArray<Float>(wave).scalars)
    }
}
