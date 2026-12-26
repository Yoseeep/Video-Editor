import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

private func silences(in url: URL) async throws -> [TimeRange] {
    let envelope = try #require(try await AudioAnalyzer.envelope(of: AVURLAsset(url: url)) { _ in })
    var settings = SilenceSettings(thresholdDB: -40)
    settings.margin = 0
    return SilenceDetector.detect(in: envelope, settings: settings)
}

private func expect(_ found: [TimeRange], _ expected: [TimeRange]) {
    #expect(found.count == expected.count, "\(found)")
    for (a, b) in zip(found, expected) {
        #expect(abs(a.start - b.start) <= 0.05 && abs(a.end - b.end) <= 0.05, "\(a) \(b)")
    }
}

@Suite(.timeLimit(.minutes(4))) struct AudioAnalyzerTests {
    @Test func detectsKnownSilencesInRealFile() async throws {
        expect(try await silences(in: FixtureMaker.video(duration: 10, silences: [r(2, 3), r(6, 8)])), [r(2, 3), r(6, 8)])
    }

    @Test func mixesAllAudioTracks() async throws {
        let url = try await FixtureMaker.video(duration: 6, silences: [r(2, 5)], secondTrack: [r(0, 2), r(3, 6)])
        expect(try await silences(in: url), [r(3, 5)])
    }

    @Test func measuresOneTrackAlone() async throws {
        let asset = AVURLAsset(url: try await FixtureMaker.video(duration: 6, silences: [r(2, 5)], secondTrack: [r(0, 2)]))
        for (track, silence) in zip(try await asset.loadTracks(withMediaType: .audio), [r(2, 5), r(0, 2)]) {
            let envelope = try #require(try await AudioAnalyzer.envelope(of: asset, trackID: track.trackID) { _ in })
            var settings = SilenceSettings(thresholdDB: -40)
            settings.margin = 0
            expect(SilenceDetector.detect(in: envelope, settings: settings), [silence])
        }
    }

    @Test func noAudioReturnsNil() async throws {
        let url = try await FixtureMaker.video(duration: 1, silences: nil)
        #expect(try await AudioAnalyzer.envelope(of: AVURLAsset(url: url)) { _ in } == nil)
    }

    @Test func lateAudioStaysAligned() async throws {
        expect(try await silences(in: FixtureMaker.video(duration: 6, silences: [r(3, 4)], audioOffset: 1)), [r(0, 1), r(3, 4)])
    }

    @Test func cancelsPromptly() async throws {
        let url = try await FixtureMaker.video(duration: 600)
        let task = Task { try await AudioAnalyzer.envelope(of: AVURLAsset(url: url)) { _ in } }
        try await Task.sleep(for: .milliseconds(30))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test func thirtyMinutesUnderAMinute() async throws {
        let url = try await FixtureMaker.video(duration: 1_800, silences: [r(1_700, 1_702)])
        let start = ContinuousClock.now
        let found = try await silences(in: url)
        let elapsed = ContinuousClock.now - start
        print("MEDIDA análisis de 30 min: \(elapsed)")
        expect(found, [r(1_700, 1_702)])
        #expect(elapsed < .seconds(60))
    }
}
