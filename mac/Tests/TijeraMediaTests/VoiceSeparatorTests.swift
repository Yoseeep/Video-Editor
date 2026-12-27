import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

@Suite(.serialized, .timeLimit(.minutes(4))) struct VoiceSeparatorTests {
    /// Frase, dos segundos de pausa y otra frase, con ruido 12 dB por debajo de la voz.
    private struct Scene {
        let clean: [Float], mixed: [[Float]], pause: Range<Int>, url: URL

        init(channels: Int = 1) throws {
            let first = try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido."), second = try Sounds.say("Por la tarde fuimos al mercado y compramos pan.")
            let gap = [Float](repeating: 0, count: 96_000)
            let clean = first + gap + second + gap
            self.clean = clean
            pause = first.count + 24_000 ..< first.count + 90_000
            let voice = Sounds.level(first)
            mixed = (0..<channels).map { _ in
                var last: Float = 0
                let noise = clean.map { _ in last = 0.9 * last + Float.random(in: -1...1); return last }
                let gain = Float(pow(10, (voice - 12 - Sounds.level(noise)) / 20))
                return zip(clean, noise).map { $0 + $1 * gain }
            }
            url = try FixtureMaker.folder().appending(path: "mezcla.wav")
            try Sounds.write(mixed, to: url)
        }
    }

    private func separate(_ asset: AVAsset, into folder: URL) async throws -> (voice: [[Float]], background: [[Float]]) {
        let id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        try await VoiceSeparator.separate(asset, trackID: id, into: folder) { _ in }
        return (try Sounds.read(folder.appending(path: "voz-\(id).m4a")), try Sounds.read(folder.appending(path: "fondo-sin-voz-\(id).m4a")))
    }

    private func lag(_ a: [Float], _ b: [Float], from: Int) -> Int {
        (-600...600).map { shift in (shift, stride(from: from, to: from + 24_000, by: 3).reduce(0.0) { $0 + Double(a[$1] * b[$1 + shift]) }) }.max { $0.1 < $1.1 }!.0
    }

    @Test(arguments: [1, 2]) func removesNoiseAndKeepsTheVoiceInPlace(channels: Int) async throws {
        let scene = try Scene(channels: channels)
        let (voice, background) = try await separate(AVURLAsset(url: scene.url), into: FixtureMaker.folder())
        #expect(voice.count == channels && voice[0].count == scene.clean.count)
        for channel in 0..<channels {
            #expect(Sounds.level(scene.mixed[channel][scene.pause]) - Sounds.level(voice[channel][scene.pause]) > 15)
            #expect(abs(lag(scene.clean, voice[channel], from: 24_000)) <= 1)
            #expect(abs(lag(scene.clean, voice[channel], from: scene.pause.upperBound + 24_000)) <= 1)
            // Sin nadie hablando, el fondo es el sonido original.
            #expect(abs(Sounds.level(background[channel][scene.pause]) - Sounds.level(scene.mixed[channel][scene.pause])) < 1.5)
            #expect(abs(lag(scene.mixed[channel], background[channel], from: scene.pause.lowerBound)) <= 1)
        }
    }

    /// En una habitación con eco, el aislador deja la voz en el fondo unos 10 dB por debajo.
    @Test func voiceDoesNotLeakIntoTheBackground() async throws {
        let dry = try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido.") + [Float](repeating: 0, count: 72_000)
        let room = dry.indices.map { index in
            dry[index] + [1_900, 3_700, 6_100, 9_500, 14_000].enumerated().reduce(Float(0)) { sum, echo in
                index < echo.element ? sum : sum + dry[index - echo.element] * 0.35 * pow(0.7, Float(echo.offset))
            }
        }
        let url = try FixtureMaker.folder().appending(path: "eco.wav")
        try Sounds.write([room], to: url)
        let (_, background) = try await separate(AVURLAsset(url: url), into: FixtureMaker.folder())
        #expect(background[0].count == room.count)
        #expect(Sounds.level(room) - Sounds.level(background[0]) > 20, "\(Sounds.level(room) - Sounds.level(background[0]))")
    }

    @Test func trackStartingLateKeepsItsPlace() async throws {
        let scene = try Scene()
        let asset = AVURLAsset(url: scene.url)
        defer { withExtendedLifetime(asset) {} }
        let source = try #require(try await asset.loadTracks(withMediaType: .audio).first)
        let composition = AVMutableComposition()
        let track = try #require(composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(try await source.load(.timeRange), of: source, at: CMTime(value: 1, timescale: 1))
        let (voice, _) = try await separate(composition, into: FixtureMaker.folder())
        #expect(voice[0].count == scene.clean.count + 48_000)
        #expect(Sounds.level(voice[0][0..<40_000]) < -60)
        #expect(abs(lag([Float](repeating: 0, count: 48_000) + scene.clean, voice[0], from: 72_000)) <= 1)
    }

    @Test func cancellingLeavesNoFiles() async throws {
        let url = try await FixtureMaker.video(duration: 600), folder = try FixtureMaker.folder()
        let started = AsyncStream.makeStream(of: Void.self)
        let id = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first).trackID
        let task = Task { try await VoiceSeparator.separate(AVURLAsset(url: url), trackID: id, into: folder) { _ in started.continuation.yield() } }
        for await _ in started.stream { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func fullDiskIsExplained() async throws {
        let place = try FixtureMaker.folder(), image = place.appending(path: "lleno.dmg"), disk = place.appending(path: "disco")
        func run(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/hdiutil")
            process.arguments = arguments
            try process.run()
            process.waitUntilExit()
        }
        try run(["create", "-size", "1m", "-fs", "HFS+", "-volname", "lleno", image.path])
        try run(["attach", image.path, "-nobrowse", "-mountpoint", disk.path])
        defer { try? run(["detach", disk.path, "-force"]) }
        let asset = AVURLAsset(url: try await FixtureMaker.video(duration: 120))
        let id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        await #expect(throws: MediaError.diskFull) { try await VoiceSeparator.separate(asset, trackID: id, into: disk) { _ in } }
        #expect(try !FileManager.default.contentsOfDirectory(atPath: disk.path).contains { $0.hasSuffix(".m4a") })
    }

    @Test func videoWithoutAudioExplainsWhy() async throws {
        let asset = AVURLAsset(url: try await FixtureMaker.video(duration: 1, silences: nil))
        await #expect(throws: MediaError.noAudio) { try await VoiceSeparator.separate(asset, trackID: 2, into: FixtureMaker.folder()) { _ in } }
    }
}
