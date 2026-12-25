import AVFoundation

public enum OpenResult: Equatable, Sendable {
    case ready(URL)
    case needsConversion
}

public enum MediaOpener {
    /// Dice si macOS puede leer el vídeo tal cual.
    public static func inspect(_ url: URL) async throws -> OpenResult {
        guard FileManager.default.fileExists(atPath: url.path) else { throw MediaError.sourceMissing }
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.load(.tracks), !tracks.isEmpty else { return .needsConversion }
        let video = tracks.filter { $0.mediaType == .video }
        if video.isEmpty { throw MediaError.noVideo }
        for track in tracks where track.mediaType == .video || track.mediaType == .audio {
            guard (try? await track.load(.isDecodable)) == true else { return .needsConversion }
        }
        // Hay formatos que se reproducen pero no se pueden cortar ni exportar.
        guard let (composable, exportable) = try? await asset.load(.isComposable, .isExportable), composable, exportable else {
            return .needsConversion
        }
        return .ready(url)
    }
}
