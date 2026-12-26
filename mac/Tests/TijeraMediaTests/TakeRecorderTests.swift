import AVFoundation
import Foundation
import Testing
@testable import TijeraMedia

@Suite struct TakeRecorderTests {
    /// Dos segundos en silencio salvo un tono de 0,1 s que empieza en `at`.
    private func beep(at time: Double, rate: Double) -> [Float] {
        (0..<Int(2 * rate)).map { index in
            let now = Double(index) / rate
            return now >= time && now < time + 0.1 ? 0.5 * Float(sin(2 * .pi * 1_000 * now)) : 0
        }
    }

    private func firstSound(in file: URL) throws -> Double {
        let samples = try Sounds.read(file)[0]
        return Double(try #require(samples.firstIndex { abs($0) > 0.2 })) / 48_000
    }

    @Test(arguments: [16_000.0, 44_100, 48_000]) func takeKeepsItsSpeedAndPlace(rate: Double) throws {
        let file = try FixtureMaker.folder().appending(path: "toma.m4a"), microphone = FakeMicrophone(beep(at: 0.8, rate: rate), rate: rate)
        let recorder = TakeRecorder(microphone: microphone)
        try recorder.start()
        // El vídeo echa a andar 0,3 s después de empezar a grabar.
        let length = try recorder.finish(from: 100.3, to: file)
        #expect(abs(length - 1.7) < 0.001 && !microphone.isRunning)
        #expect(abs(try firstSound(in: file) - 0.5) < 0.01)
        #expect(abs(Double(try Sounds.read(file)[0].count) / 48_000 - 1.7) < 0.03)
    }

    @Test func slowMicrophoneDoesNotMoveTheVoiceForward() throws {
        let file = try FixtureMaker.folder().appending(path: "toma.m4a"), recorder = TakeRecorder(microphone: FakeMicrophone(beep(at: 0.2, rate: 48_000)))
        try recorder.start()
        #expect(abs(try recorder.finish(from: 99.5, to: file) - 2.5) < 0.001)
        #expect(abs(try firstSound(in: file) - 0.7) < 0.01)
    }

    @Test func cancellingLeavesNoFile() throws {
        let microphone = FakeMicrophone(beep(at: 0, rate: 48_000)), recorder = TakeRecorder(microphone: microphone)
        try recorder.start()
        recorder.cancel()
        #expect(!microphone.isRunning)
        let file = try FixtureMaker.folder().appending(path: "toma.m4a")
        #expect(throws: MediaError.recordingFailed("")) { _ = try recorder.finish(from: 100, to: file) }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func unpluggingTheMicrophoneIsExplained() throws {
        let recorder = TakeRecorder(microphone: FakeMicrophone(beep(at: 0, rate: 48_000), isUnplugged: true))
        try recorder.start()
        #expect(recorder.isLost)
        let file = try FixtureMaker.folder().appending(path: "toma.m4a")
        #expect(throws: MediaError.noMicrophone) { _ = try recorder.finish(from: 100, to: file) }
    }

    @Test func gainIsLimited() {
        #expect(abs(matchingGain(take: -30, voice: -24) - 1.995) < 0.01)
        #expect(abs(matchingGain(take: -60, voice: -10) - 3.98) < 0.01 && abs(matchingGain(take: 0, voice: -40) - 0.251) < 0.001)
    }
}
