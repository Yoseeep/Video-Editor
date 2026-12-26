import AVFoundation
import CoreImage
import Synchronization
import TijeraCore

/// Los subtítulos de una exportación, en el tiempo del resultado.
public struct CaptionOutput: Sendable {
    public var captions: [ShownCaption]
    public var style: CaptionStyle
    /// Lo que ya se sabe de lo que hay detrás. Lo que falte se mira al exportar.
    public var backdrops: Backdrops
    /// Dibujados en la imagen.
    public var burnsIn: Bool
    /// En un `.srt` junto al vídeo.
    public var writesFile: Bool

    public init(captions: [ShownCaption], style: CaptionStyle, burnsIn: Bool, writesFile: Bool, backdrops: Backdrops = Backdrops()) {
        self.backdrops = backdrops
        self.captions = captions
        self.style = style
        self.burnsIn = burnsIn
        self.writesFile = writesFile
    }
}

public enum Exporter {
    /// El `.srt` que acompaña a un vídeo. Con el mismo nombre, los reproductores lo cargan solos.
    public static func captionFile(for video: URL) -> URL {
        video.deletingPathExtension().appendingPathExtension("srt")
    }

    /// Escribe el resultado en un temporal y solo lo mueve a su sitio cuando está completo.
    public static func export(_ asset: AVAsset, source: URL, map: CutMap, to destination: URL,
                              captions: CaptionOutput? = nil, replacesCaptionFile: Bool = false,
                              progress: @escaping @Sendable (Double) -> Void) async throws {
        guard !isSameFile(source, destination) else { throw MediaError.wouldOverwriteSource }
        let files = FileManager.default
        // Sin ningún subtítulo a la vista no hay nada que escribir ni dibujar.
        let captions = captions.flatMap { $0.captions.isEmpty ? nil : $0 }
        let captionFile = captions?.writesFile == true ? captionFile(for: destination) : nil
        if let captionFile, !replacesCaptionFile, files.fileExists(atPath: captionFile.path) { throw MediaError.captionFileExists }
        let edited = try await CompositionBuilder.build(from: asset, map: map)
        let overlay = if let captions, captions.burnsIn { try await burnIn(captions, on: edited.composition, from: asset, map: map) } else { nil as AVVideoComposition? }
        guard files.isWritableFile(atPath: destination.deletingLastPathComponent().path),
              let folder = try? files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        else { throw MediaError.cannotWrite }
        defer { try? files.removeItem(at: folder) }

        let preset = try await usesHEVC(asset) ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality
        // Sin esto, el Mac podría dormirse solo a mitad de una exportación larga.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Exportar un vídeo")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        // Nadie más los modifica mientras se exporta.
        nonisolated(unsafe) let (media, drawing) = (edited, overlay)
        let temporary: URL
        do {
            temporary = try await StallGuard.run(limit: .seconds(60), attempts: 2) { attempt in
                let file = folder.appending(path: "\(UUID().uuidString).mp4")
                try await write(media, drawing: drawing, preset: preset, to: file) { value in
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
        if let captionFile, let captions {
            do {
                let canvas = try await edited.composition.loadTracks(withMediaType: .video).first?.load(.naturalSize, .preferredTransform)
                let size = canvas.map { CGRect(origin: .zero, size: $0).applying($1).size } ?? .zero
                let draft = folder.appending(path: captionFile.lastPathComponent)
                try Data(SubRip.text(captions.captions, lineLength: CaptionRenderer.lineLength(for: size)).utf8).write(to: draft)
                _ = try files.replaceItemAt(captionFile, withItemAt: draft)
            } catch {
                throw MediaError.captionFileFailed
            }
        }
        progress(1)
    }

    /// Dibuja cada subtítulo sobre los fotogramas de su momento.
    private static func burnIn(_ output: CaptionOutput, on composition: AVComposition, from asset: AVAsset, map: CutMap) async throws -> AVVideoComposition {
        var output = output
        if output.style.adaptsColor {
            await output.backdrops.load(output.backdrops.missing(for: output.captions, map: map), from: asset)
            try Task.checkCancellation()
        }
        let drawings = CaptionDrawings(output, map: map)
        return try await AVMutableVideoComposition.videoComposition(with: composition) { request in
            let image = request.sourceImage
            if let drawing = drawings.image(at: request.compositionTime.seconds, on: image.extent) {
                request.finish(with: drawing.composited(over: image).cropped(to: image.extent), context: nil)
            } else {
                request.finish(with: image, context: nil)
            }
        }
    }

    private static func write(_ media: EditedMedia, drawing: AVVideoComposition?, preset: String, to file: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let created = AVAssetExportSession(asset: media.composition, presetName: preset) else { throw MediaError.exportFailed("") }
        created.audioMix = media.audioMix
        created.videoComposition = drawing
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

/// Los subtítulos dibujados. Cada uno se prepara una vez y sirve para todos sus fotogramas.
private final class CaptionDrawings: Sendable {
    private let output: CaptionOutput
    private let map: CutMap
    private let last = Mutex<(id: UUID, image: CIImage)?>(nil)

    init(_ output: CaptionOutput, map: CutMap) {
        self.map = map
        self.output = output
    }

    func image(at time: Double, on extent: CGRect) -> CIImage? {
        guard let caption = output.captions.caption(at: time) else { return nil }
        return last.withLock { last in
            if let last, last.id == caption.id { return last.image }
            let samples = output.style.adaptsColor ? output.backdrops.samples(for: caption, map: map) : []
            guard let drawn = CaptionRenderer.draw(caption.text, style: output.style, canvas: extent.size, over: samples) else { return nil }
            let image = CIImage(cgImage: drawn.image)
                .transformed(by: CGAffineTransform(translationX: extent.minX + drawn.frame.minX, y: extent.minY + drawn.frame.minY))
            last = (caption.id, image)
            return image
        }
    }
}
