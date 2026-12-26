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
        #expect(recorder.isLost())
        let file = try FixtureMaker.folder().appending(path: "toma.m4a")
        #expect(throws: MediaError.noMicrophone) { _ = try recorder.finish(from: 100, to: file) }
    }

    /// Los auriculares Bluetooth se reinician al abrirse, y a otra velocidad.
    @Test func restartingBeforeTheMarkIsNotAProblem() throws {
        let file = try FixtureMaker.folder().appending(path: "toma.m4a")
        let recorder = TakeRecorder(microphone: FakeMicrophone(beep(at: 0.8, rate: 16_000), rate: 16_000, restart: 101))
        try recorder.start()
        #expect(!recorder.isLost(since: 101.5) && recorder.isLost(since: 100.5))
        #expect(abs(try recorder.finish(from: 101.5, to: file) - 1.5) < 0.001)
        #expect(abs(try firstSound(in: file) - 0.3) < 0.01)
    }

    @Test func restartingInTheMiddleOfTheTakeSpoilsIt() throws {
        let recorder = TakeRecorder(microphone: FakeMicrophone(beep(at: 0, rate: 48_000), restart: 101))
        try recorder.start()
        let file = try FixtureMaker.folder().appending(path: "toma.m4a")
        #expect(throws: MediaError.noMicrophone) { _ = try recorder.finish(from: 100.5, to: file) }
    }

    /// Un canal y el otro ganan por turnos: cambiar de uno a otro a mitad dejaría chasquidos.
    @Test func oneChannelIsUsedForTheWholeTake() throws {
        let file = try FixtureMaker.folder().appending(path: "toma.m4a"), microphone = StereoMicrophone()
        let recorder = TakeRecorder(microphone: microphone)
        try recorder.start()
        _ = try recorder.finish(from: 100, to: file)
        let samples = try Sounds.read(file)[0]
        #expect(Sounds.tone(500, in: samples, 0.1, 0.9) > -14 && Sounds.tone(1_500, in: samples, 0.1, 0.9) < -50)
    }

    /// 500 Hz constante a la izquierda; a la derecha, 1500 Hz unas veces más fuerte y otras callado.
    private final class StereoMicrophone: Microphone {
        func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void, onInterrupted: @escaping @Sendable (Double?) -> Void) throws {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
            let left = Sounds.tone(500, 1), right = Sounds.tone(1_500, 1, amplitude: 0.3)
            for block in 0..<48 {
                let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000)!
                buffer.frameLength = 1_000
                for index in 0..<1_000 {
                    buffer.floatChannelData![0][index] = left[block * 1_000 + index]
                    buffer.floatChannelData![1][index] = block % 4 == 0 ? right[block * 1_000 + index] : 0
                }
                receive(buffer, 100 + Double(block) / 48)
            }
        }
        func stop() {}
    }

    @Test func gainIsLimited() {
        #expect(abs(matchingGain(take: -30, voice: -24) - 1.995) < 0.01)
        #expect(abs(matchingGain(take: -60, voice: -10) - 3.98) < 0.01 && abs(matchingGain(take: 0, voice: -40) - 0.251) < 0.001)
    }
}
