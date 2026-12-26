import AVFoundation
import TijeraCore

/// Los cambios de sonido y la carpeta donde están la voz, el fondo y las tomas.
public struct Sound: Sendable {
    public var edit: AudioEdit
    public var folder: URL
    /// La única que se escucha. Solo tiene sentido en la vista previa.
    public var solo: TrackSource?

    public init(edit: AudioEdit, folder: URL, solo: TrackSource? = nil) {
        self.edit = edit
        self.folder = folder
        self.solo = solo
    }
}

/// El vídeo ya cortado. Lo usan tanto la vista previa como la exportación.
public struct EditedMedia {
    public let composition: AVMutableComposition
    public let audioMix: AVAudioMix
    fileprivate let lanes: [Lane]
    fileprivate let kept: [CMTimeRange]

    /// Los volúmenes de unos cambios que usan los mismos archivos. No hay que parar el vídeo para ponerlos.
    public func mix(_ edit: AudioEdit, solo: TrackSource? = nil) -> AVAudioMix {
        CompositionBuilder.mix(edit, solo: solo, lanes: lanes, kept: kept)
    }
}

/// Una pista de sonido del resultado: la propia pista o sus tomas.
private struct Lane {
    let track: AVCompositionTrack
    let source: TrackSource
    let isTakes: Bool
}

public enum CompositionBuilder {
    private static let fade = CMTime(value: 450, timescale: 90_000)

    /// Todas las pistas van siempre, y las que no deben sonar, calladas: así se cambian sin rehacer nada.
    public static func build(from asset: AVAsset, map: CutMap, sound: Sound? = nil) async throws -> EditedMedia {
        guard !map.kept.isEmpty else { throw MediaError.nothingLeft }
        let video = try await TrackSelection.tracks(of: asset, .video)
        guard !video.isEmpty else { throw MediaError.noVideo }
        let audio = try await TrackSelection.tracks(of: asset, .audio)

        let kept = map.kept.map { CMTimeRange(start: time($0.start), end: time($0.end)) }
        let composition = AVMutableComposition()
        for track in video { _ = try await add(track, .video, kept: kept, to: composition) }
        var lanes: [Lane] = []
        for track in audio {
            if let added = try await add(track, .audio, kept: kept, to: composition) {
                lanes.append(Lane(track: added, source: .original(track.trackID), isTakes: false))
            }
        }
        if let sound {
            for track in sound.edit.tracks {
                if let file = track.id.file {
                    let (asset, source) = try await self.track(in: file, of: sound.folder)
                    // Una pista deja de servir si su archivo se libera antes de usarla.
                    defer { withExtendedLifetime(asset) {} }
                    if let added = try await add(source, .audio, kept: kept, to: composition) {
                        lanes.append(Lane(track: added, source: track.id, isTakes: false))
                    }
                }
                if !track.takes.isEmpty, let added = try await add(track.takes, from: sound.folder, kept: kept, to: composition) {
                    lanes.append(Lane(track: added, source: track.id, isTakes: true))
                }
            }
        }
        let edit = sound?.edit ?? AudioEdit(originals: audio.map(\.trackID))
        return EditedMedia(composition: composition, audioMix: mix(edit, solo: sound?.solo, lanes: lanes, kept: kept), lanes: lanes, kept: kept)
    }

    /// Las pistas de sonido que se oirían en cualquier reproductor.
    public static func audioTracks(of asset: AVAsset) async throws -> [CMPersistentTrackID] {
        try await TrackSelection.tracks(of: asset, .audio).map(\.trackID)
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 90_000)
    }

    private static func track(in file: String, of folder: URL) async throws -> (AVAsset, AVAssetTrack) {
        let url = folder.appending(path: file)
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard FileManager.default.fileExists(atPath: url.path), let track = try await asset.loadTracks(withMediaType: .audio).first else {
            throw MediaError.sourceMissing
        }
        return (asset, track)
    }

    private static func add(_ source: AVAssetTrack, _ type: AVMediaType, kept: [CMTimeRange],
                            to composition: AVMutableComposition) async throws -> AVMutableCompositionTrack? {
        guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let (available, transform) = try await source.load(.timeRange, .preferredTransform)
        track.preferredTransform = transform
        // La pista puede empezar después o acabar antes que el vídeo: se respeta el hueco.
        for (part, position) in output(of: available, kept: kept) {
            try track.insertTimeRange(part, of: source, at: position)
        }
        return track
    }

    private static func add(_ takes: [Take], from folder: URL, kept: [CMTimeRange], to composition: AVMutableComposition) async throws -> AVMutableCompositionTrack? {
        guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        for take in takes {
            let (asset, source) = try await self.track(in: take.file, of: folder)
            defer { withExtendedLifetime(asset) {} }
            let available = try await source.load(.timeRange)
            let start = time(take.range.start), offset = time(take.offset)
            for (part, position) in output(of: CMTimeRange(start: start, end: time(take.range.end)), kept: kept) {
                let wanted = CMTimeRange(start: part.start - start + offset, duration: part.duration).intersection(available)
                if wanted.duration > .zero { try track.insertTimeRange(wanted, of: source, at: position) }
            }
        }
        return track
    }

    /// Lo que se conserva de un tramo del original, y en qué momento del resultado cae cada parte.
    private static func output(of range: CMTimeRange, kept: [CMTimeRange]) -> [(part: CMTimeRange, position: CMTime)] {
        var position = CMTime.zero
        var parts: [(CMTimeRange, CMTime)] = []
        for piece in kept {
            let part = piece.intersection(range)
            if part.duration > .zero { parts.append((part, position + (part.start - piece.start))) }
            position = position + piece.duration
        }
        return parts
    }

    // MARK: Volumen

    fileprivate static func mix(_ edit: AudioEdit, solo: TrackSource?, lanes: [Lane], kept: [CMTimeRange]) -> AVAudioMix {
        let audible = edit.audible(solo: solo)
        let end = kept.reduce(CMTime.zero) { $0 + $1.duration }
        let whole = TimeRange(start: 0, end: kept.last?.end.seconds ?? 0)
        let mix = AVMutableAudioMix()
        mix.inputParameters = lanes.map { lane in
            let parameters = AVMutableAudioMixInputParameters(track: lane.track)
            guard let track = audible.first(where: { $0.id == lane.source }) else {
                parameters.setVolume(0, at: .zero)
                return parameters
            }
            let parts: [(range: TimeRange, volume: Double)] = lane.isTakes
                ? track.takes.flatMap { take in track.audibleParts(of: take).map { ($0, track.volume * take.gain) } }
                : track.silent.reduce([whole]) { parts, gap in parts.flatMap { $0.removing(gap) } }.map { ($0, track.volume) }
            let pieces = parts.flatMap { part in
                output(of: CMTimeRange(start: time(part.range.start), end: time(part.range.end)), kept: kept)
                    .map { (range: CMTimeRange(start: $0.position, duration: $0.part.duration), volume: Float(part.volume)) }
            }
            setVolumes(pieces, until: end, on: parameters)
            return parameters
        }
        return mix
    }

    /// Fundidos muy cortos en cada borde, para que no suene un chasquido. Fuera de los tramos no suena nada.
    private static func setVolumes(_ pieces: [(range: CMTimeRange, volume: Float)], until end: CMTime, on parameters: AVMutableAudioMixInputParameters) {
        let pieces = pieces.filter { $0.range.duration.convertScale(90_000, method: .roundTowardZero).value >= 2 }
        guard let first = pieces.first else { return parameters.setVolume(0, at: .zero) }
        if first.range.start > .zero { parameters.setVolume(0, at: .zero) }
        for (range, volume) in pieces {
            let half = CMTime(value: range.duration.convertScale(90_000, method: .roundTowardZero).value / 2, timescale: 90_000)
            let length = min(fade, half)
            if range.start > .zero {
                parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: volume, timeRange: CMTimeRange(start: range.start, duration: length))
            } else {
                parameters.setVolume(volume, at: .zero)
            }
            if range.end < end {
                parameters.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0, timeRange: CMTimeRange(start: range.end - length, duration: length))
            }
        }
    }
}
