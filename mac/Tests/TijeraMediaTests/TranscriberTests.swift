import AVFoundation
import Foundation
import Speech
import Testing
import TijeraCore
@testable import TijeraMedia

/// Los Mac de GitHub solo tienen el motor de dictado, que con voces sintéticas falla mucho: aquí se miden los tiempos y no el acierto.
@Suite(.serialized) struct TranscriberTests {
    private let spanish = Locale(identifier: "es-ES")

    /// Una voz sintética, colocada a partir de `offset`.
    private func speech(_ text: String, offset: Double = 0) async throws -> AVAsset {
        let file = try FixtureMaker.folder().appending(path: "voz.aiff")
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", "Mónica", "-o", file.path, text]
        try process.run()
        process.waitUntilExit()
        let source = AVURLAsset(url: file)
        let track = try #require(try await source.loadTracks(withMediaType: .audio).first)
        let composition = AVMutableComposition()
        let audio = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try audio.insertTimeRange(try await track.load(.timeRange), of: track, at: CMTime(seconds: offset, preferredTimescale: 600))
        return composition
    }

    @Test func spanishIsOffered() async {
        let languages = await Transcriber.languages().map { $0.identifier(.bcp47) }
        #expect(!languages.contains { $0.hasPrefix("ja") || $0.hasPrefix("zh") || $0.hasPrefix("yue") }, "sin espacios entre palabras aún no se pueden repartir")
        #expect(languages.contains("es-ES") && Set(languages).count == languages.count)
    }

    @Test func wordsHaveOrderedTimesAndPausesAreEmpty() async throws {
        let asset = try await speech("Hola, bienvenidos al canal. [[slnc 2500]] Hoy vamos a cortar los silencios.")
        let duration = try await asset.load(.duration).seconds
        let words = try await Transcriber.words(of: asset, language: spanish) { _ in }
        #expect(words.count > 4)
        #expect(zip(words, words.dropFirst()).allSatisfy { $0.range.end <= $1.range.start })
        #expect(words.allSatisfy { $0.range.start >= 0 && $0.range.duration > 0 && $0.range.end <= duration + 0.1 })
        #expect(zip(words, words.dropFirst()).contains { $1.range.start - $0.range.end > 1.2 }, "\(words)")
    }

    @Test func lateAudioKeepsItsTime() async throws {
        let words = try await Transcriber.words(of: try await speech("Hoy vamos a cortar los silencios.", offset: 3), language: spanish) { _ in }
        #expect(try #require(words.first).range.start > 2.8)
    }

    @Test func videoWithoutSpeechGivesNothing() async throws {
        let url = try await FixtureMaker.video(duration: 4, silences: [TimeRange(start: 0, end: 4)])
        #expect(try await Transcriber.words(of: AVURLAsset(url: url), language: spanish) { _ in }.isEmpty)
    }

    @Test func videoWithoutAudioExplainsWhy() async throws {
        let url = try await FixtureMaker.video(duration: 1, silences: nil)
        await #expect(throws: MediaError.noAudio) { try await Transcriber.words(of: AVURLAsset(url: url), language: spanish) { _ in } }
    }

    @Test func unknownLanguageExplainsWhy() async throws {
        let asset = try await speech("Hola")
        await #expect(throws: MediaError.languageUnavailable) { try await Transcriber.words(of: asset, language: Locale(identifier: "eu-ES")) { _ in } }
    }

    @Test func cancellingStops() async throws {
        let asset = try await speech(String(repeating: "Esta es una grabación bastante larga. ", count: 40))
        let task = Task { try await Transcriber.words(of: asset, language: spanish) { _ in } }
        try await Task.sleep(for: .seconds(1))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    private func text(_ runs: (String, Double?, Double?)...) -> AttributedString {
        runs.reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.0)
            if let start = run.1, let end = run.2 {
                piece.audioTimeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 1_000), end: CMTime(seconds: end, preferredTimescale: 1_000))
            }
            result += piece
        }
    }

    private func describe(_ words: [Word]) -> [String] {
        words.map { "\($0.text) \(($0.range.start * 100).rounded() / 100) \(($0.range.end * 100).rounded() / 100)" }
    }

    @Test func loosePunctuationJoinsTheWord() {
        let words = Transcriber.words(from: [text(("un ", 0, 0.2), ("vídeo", 0.2, 0.7), (". ", 0.7, 0.7), ("¿", 0.7, 0.7), ("Qué ", 1, 1.3)), text((". ", 1.3, 1.3), ("Ya", 1.5, 1.7))])
        #expect(describe(words) == ["un 0.0 0.2", "vídeo. 0.2 0.7", "¿Qué. 1.0 1.3", "Ya 1.5 1.7"])
    }

    @Test func severalWordsInOneRunShareItsTime() {
        #expect(describe(Transcriber.words(from: [text(("aa bb", 1, 2))])) == ["aa 1.0 1.4", "bb 1.6 2.0"])
    }

    @Test func textWithoutTimeIsNotLost() {
        #expect(describe(Transcriber.words(from: [text(("uno ", nil, nil), ("dos ", 1, 2), ("tres", nil, nil))])) == ["uno dos tres 1.0 2.0"])
    }
}
