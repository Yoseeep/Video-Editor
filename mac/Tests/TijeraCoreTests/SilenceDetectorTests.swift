import Foundation
import Testing
@testable import TijeraCore

func envelope(_ runs: [(Float, Double)]) -> LevelEnvelope {
    LevelEnvelope(windowDuration: 0.01, levels: runs.flatMap { level, seconds in
        [Float](repeating: level, count: Int((seconds / 0.01).rounded()))
    })
}

func expectRanges(_ found: [TimeRange], _ expected: [TimeRange], within tolerance: Double = 0.05, _ note: Comment? = nil) {
    #expect(found.count == expected.count, note)
    for (a, b) in zip(found, expected) {
        #expect(abs(a.start - b.start) <= tolerance && abs(a.end - b.end) <= tolerance, note)
    }
}

@Suite struct SilenceDetectorTests {
    @Test func quietMeansNobodySpeaks() {
        let take = LevelEnvelope(windowDuration: 0.5, levels: [-20, -18, -50, -46, -19])
        #expect(take.isQuiet(in: TimeRange(start: 1, end: 2)) && !take.isQuiet(in: TimeRange(start: 1, end: 2.5)))
        #expect(take.isQuiet(in: TimeRange(start: 9, end: 10)) && !take.isQuiet(in: TimeRange(start: 0, end: 1)))
    }

    @Test func speechLevelIgnoresPauses() throws {
        let envelope = LevelEnvelope(windowDuration: 1, levels: [-120, -20, -20, -70, -120, -30, -100, -100])
        #expect(abs(try #require(envelope.speechLevel(in: TimeRange(start: 0, end: 4))) + 20) < 0.01)
        #expect(abs(try #require(envelope.speechLevel(in: TimeRange(start: 5, end: 5.5))) + 30) < 0.01)
        #expect(envelope.speechLevel(in: TimeRange(start: 6, end: 20)) == nil && envelope.speechLevel(in: TimeRange(start: 30, end: 40)) == nil)
        #expect(envelope.speechLevel() != nil)
    }

    @Test func loudestOfTwoEnvelopes() {
        let a = LevelEnvelope(windowDuration: 0.01, levels: [-10, -50, -30]), b = LevelEnvelope(windowDuration: 0.01, levels: [-20, -20])
        #expect(a.loudest(b).levels == [-10, -20, -30] && b.loudest(a) == a.loudest(b))
    }

    @Test func findsPauseAndLeavesMargin() {
        let found = SilenceDetector.detect(in: envelope([(-20, 2), (-70, 1), (-20, 2)]), settings: .init(thresholdDB: -45))
        expectRanges(found, [TimeRange(start: 2.2, end: 2.8)])
    }

    @Test func ignoresPauseShorterThanMinimum() {
        #expect(SilenceDetector.detect(in: envelope([(-20, 2), (-70, 0.4), (-20, 2)]), settings: .init(thresholdDB: -45)).isEmpty)
    }

    @Test func noMarginAtFileEdges() {
        let found = SilenceDetector.detect(in: envelope([(-70, 1), (-20, 3), (-70, 1)]), settings: .init(thresholdDB: -45))
        expectRanges(found, [TimeRange(start: 0, end: 0.8), TimeRange(start: 4.2, end: 5)])
    }

    @Test func absoluteSilenceIgnoresThreshold() {
        let found = SilenceDetector.detect(in: envelope([(-20, 2), (-120, 1), (-20, 2)]), settings: .init(thresholdDB: -119))
        #expect(found.count == 1)
        let quiet = SilenceDetector.detect(in: envelope([(-20, 2), (-95, 1), (-20, 2)]), settings: .init(thresholdDB: -119))
        #expect(quiet.count == 1)
    }

    @Test func suggestionSeparatesNoiseFromVoice() {
        let sound = envelope([(-20, 4), (-50, 1), (-20, 4)])
        let threshold = SilenceDetector.suggestedThreshold(for: sound)
        #expect(threshold > -50 && threshold < -20)
        #expect(SilenceDetector.detect(in: sound, settings: .init(thresholdDB: threshold)).count == 1)
    }

    @Test func steadySoundHasNoSilences() {
        let steady = LevelEnvelope(windowDuration: 0.01, levels: (0..<1000).map { -30 + Float($0 % 3) - 1 })
        let threshold = SilenceDetector.suggestedThreshold(for: steady)
        #expect(SilenceDetector.detect(in: steady, settings: .init(thresholdDB: threshold)).isEmpty)
    }

    @Test func emptyEnvelopeHasNoSilences() {
        let empty = envelope([])
        let threshold = SilenceDetector.suggestedThreshold(for: empty)
        #expect(threshold.isFinite)
        #expect(SilenceDetector.detect(in: empty, settings: .init(thresholdDB: threshold)).isEmpty)
    }

    @Test func matchesSharedFixtures() throws {
        struct File: Decodable {
            struct Case: Decodable {
                let name: String, levels: [[Double]], thresholdDB: Float, minimumDuration: Double, margin: Double, expected: [[Double]]
            }
            let toleranceSeconds: Double, cases: [Case]
        }
        let url = URL(filePath: #filePath).appending(path: "../../../../shared/fixtures/silences.json").standardized
        let file = try JSONDecoder().decode(File.self, from: Data(contentsOf: url))
        #expect(file.cases.count >= 6)
        for item in file.cases {
            var settings = SilenceSettings(thresholdDB: item.thresholdDB)
            settings.minimumDuration = item.minimumDuration
            settings.margin = item.margin
            let found = SilenceDetector.detect(in: envelope(item.levels.map { (Float($0[0]), $0[1]) }), settings: settings)
            expectRanges(found, item.expected.map { TimeRange(start: $0[0], end: $0[1]) }, within: file.toleranceSeconds, "\(item.name)")
        }
    }
}
