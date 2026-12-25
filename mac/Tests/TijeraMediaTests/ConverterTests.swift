import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

private func fixture(_ name: String) -> URL {
    URL(filePath: #filePath).appending(path: "../../../../shared/fixtures/video/\(name)").standardized
}

/// El conversor real, descargado una sola vez para todas las pruebas.
private let shared = Task { try await Converter.install(into: FixtureMaker.folder()) { _ in } }

/// El mismo vídeo en un `.mkv`, sin recodificar.
private func contents(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path)
}

@Suite(.timeLimit(.minutes(4))) struct ConverterTests {
    @Test(arguments: [AVFileType.mp4, .mov, .m4v]) func opensAppleFormatsDirectly(_ type: AVFileType) async throws {
        let source = AVURLAsset(url: try await FixtureMaker.video(duration: 1))
        let session = try #require(AVAssetExportSession(asset: source, presetName: AVAssetExportPresetHighestQuality))
        let ext = type == .mp4 ? "mp4" : type == .mov ? "mov" : "m4v"
        let url = try FixtureMaker.folder().appending(path: "a.\(ext)")
        try await session.export(to: url, as: type)
        #expect(try await MediaOpener.inspect(url) == .ready(url))
    }

    @Test(arguments: ["h264-aac.mkv", "h264-10bit-flac.mkv", "av1-opus.mkv", "vp9-opus.webm", "mpeg4-mp3.avi", "wmv2-wma.wmv", "flv1-mp3.flv"])
    func convertsAndKeepsContent(_ name: String) async throws {
        let source = fixture(name)
        #expect(try await MediaOpener.inspect(source) == .needsConversion)
        let folder = try FixtureMaker.folder()
        let result = try await shared.value.convert(source, into: folder) { _ in }
        #expect(try await MediaOpener.inspect(result) == .ready(result))
        let asset = AVURLAsset(url: result)
        #expect(abs(try await asset.load(.duration).seconds - 3) < 0.1)
        let envelope = try #require(try await AudioAnalyzer.envelope(of: asset) { _ in })
        let silences = SilenceDetector.detect(in: envelope, settings: .init(thresholdDB: -40))
        #expect(silences.count == 1)
        #expect(abs((silences.first?.start ?? 0) - 1.2) < 0.08 && abs((silences.first?.end ?? 0) - 1.8) < 0.08, "\(silences)")
        #expect(try contents(folder).count == 1)
    }

    /// Según la versión de macOS se abre directamente o hay que convertirlo; en ambos casos se tiene que poder cortar.
    @Test func transportStreamCanBeCut() async throws {
        var url = fixture("h264-aac.ts")
        if try await MediaOpener.inspect(url) == .needsConversion {
            url = try await shared.value.convert(url, into: FixtureMaker.folder()) { _ in }
        }
        let asset = AVURLAsset(url: url), output = try FixtureMaker.folder().appending(path: "a.mp4")
        let map = CutMap(duration: try await asset.load(.duration).seconds, cuts: [TimeRange(start: 1, end: 2)])
        try await Exporter.export(asset, source: url, map: map, to: output) { _ in }
        #expect(abs(try await AVURLAsset(url: output).load(.duration).seconds - 2) < 0.15)
    }

    @Test func remuxesH264WithoutReencoding() async throws {
        let result = try await shared.value.convert(fixture("h264-aac.mkv"), into: FixtureMaker.folder()) { _ in }
        let track = try #require(try await AVURLAsset(url: result).loadTracks(withMediaType: .video).first)
        let format = try #require(try await track.load(.formatDescriptions).first)
        #expect(CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_H264)
    }

    @Test func rejectsTamperedDownload() async throws {
        let folder = try FixtureMaker.folder(), fake = try FixtureMaker.folder().appending(path: "falso")
        try Data("otro programa".utf8).write(to: fake)
        await #expect(throws: MediaError.downloadFailed) {
            try await Converter.install(into: folder, from: fake) { _ in }
        }
        #expect(try contents(folder).isEmpty)
    }

    @Test func garbageFileGivesReadableError() async throws {
        let source = try FixtureMaker.folder().appending(path: "basura.mkv"), folder = try FixtureMaker.folder()
        try Data(repeating: 7, count: 10_000).write(to: source)
        await #expect { try await shared.value.convert(source, into: folder) { _ in } } throws: { error in
            if case MediaError.conversionFailed(let detail) = error { return !detail.isEmpty }
            return false
        }
        #expect(try contents(folder).isEmpty)
    }

    @Test func cancelStopsProcess() async throws {
        // Un vídeo largo que obliga a recodificar.
        let folder = try FixtureMaker.folder(), converter = try await shared.value
        let task = Task { try await converter.convert(fixture("av1-opus.mkv"), into: folder) { _ in } }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try contents(folder).isEmpty)
    }

    @Test func missingFileIsReported() async throws {
        await #expect(throws: MediaError.sourceMissing) { try await MediaOpener.inspect(URL(filePath: "/no/existe.mp4")) }
    }
}
