import AVFoundation
import TijeraCore

/// El vídeo ya cortado. Lo usan tanto la vista previa como la exportación.
public struct EditedMedia {
    public let composition: AVMutableComposition
    public let audioMix: AVAudioMix
}

public enum CompositionBuilder {
    private static let fade = 0.005

    public static func build(from asset: AVAsset, map: CutMap) async throws -> EditedMedia {
        guard !map.kept.isEmpty else { throw MediaError.nothingLeft }
        let video = try await TrackSelection.tracks(of: asset, .video)
        guard !video.isEmpty else { throw MediaError.noVideo }
        let audio = try await TrackSelection.tracks(of: asset, .audio)

        let kept = map.kept.map { CMTimeRange(start: time($0.start), end: time($0.end)) }
        let composition = AVMutableComposition()
        for track in video { _ = try await add(track, .video, kept: kept, to: composition) }
        var parameters: [AVAudioMixInputParameters] = []
        for track in audio {
            guard let added = try await add(track, .audio, kept: kept, to: composition) else { continue }
            parameters.append(fades(for: added, kept: kept))
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = parameters
        return EditedMedia(composition: composition, audioMix: mix)
    }

    private static func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 90_000)
    }

    private static func add(_ source: AVAssetTrack, _ type: AVMediaType, kept: [CMTimeRange],
                            to composition: AVMutableComposition) async throws -> AVMutableCompositionTrack? {
        guard let track = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let (available, transform) = try await source.load(.timeRange, .preferredTransform)
        track.preferredTransform = transform
        var position = CMTime.zero
        for range in kept {
            // La pista puede empezar después o acabar antes que el vídeo: se respeta el hueco.
            let part = range.intersection(available)
            if part.duration > .zero {
                try track.insertTimeRange(part, of: source, at: position + (part.start - range.start))
            }
            position = position + range.duration
        }
        return track
    }

    /// Fundidos muy cortos en cada unión, para que no suene un chasquido.
    private static func fades(for track: AVCompositionTrack, kept: [CMTimeRange]) -> AVAudioMixInputParameters {
        let parameters = AVMutableAudioMixInputParameters(track: track)
        var join = CMTime.zero
        for (before, after) in zip(kept, kept.dropFirst()) {
            join = join + before.duration
            let out = time(min(fade, before.duration.seconds / 2)), into = time(min(fade, after.duration.seconds / 2))
            if out > .zero { parameters.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: join - out, duration: out)) }
            if into > .zero { parameters.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: join, duration: into)) }
        }
        return parameters
    }
}
