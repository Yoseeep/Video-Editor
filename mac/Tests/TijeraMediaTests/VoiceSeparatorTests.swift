import AVFoundation
import Foundation
import Synchronization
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

    /// Todo al ambiente: para lo que no depende del modelo, que en el Mac de pruebas va despacio.
    private struct AllBackground: Sorter {
        func weigh(_ spectrum: [Float], isCancelled: () -> Bool) -> [[Float]] {
            [[Float](repeating: 0, count: spectrum.count / 2), [Float](repeating: 1, count: spectrum.count / 2)]
        }
    }

    /// Todo a la música.
    private struct AllMusic: Sorter {
        func weigh(_ spectrum: [Float], isCancelled: () -> Bool) -> [[Float]] {
            [[Float](repeating: 1, count: spectrum.count / 2), [Float](repeating: 0, count: spectrum.count / 2)]
        }
    }

    private func separate(_ asset: AVAsset, into folder: URL) async throws -> (voice: [[Float]], background: [Float]) {
        let id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        let found = try await VoiceSeparator.separate(asset, trackID: id, into: folder, sorter: { AllBackground() }) { _ in }
        #expect(found == [.voice(id), .background(id)])
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["voz-\(id).m4a", "ambiente-\(id).m4a"])
        return (try Sounds.read(folder.appending(path: "voz-\(id).m4a")), try await Sounds.heard(in: AVURLAsset(url: folder.appending(path: "ambiente-\(id).m4a"))))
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
        }
        let missing = scene.clean.count - background.count, shift = lag(scene.mixed[0], background, from: scene.pause.lowerBound)
        // Al pasar de 44,1 a 48 kHz se pierde el último tercio de milisegundo.
        #expect(abs(missing) < 48)
        #expect(abs(shift) <= 1)
        #expect(abs(Sounds.level(background[scene.pause]) - Sounds.level(scene.mixed[0][scene.pause])) < 1.5)
    }

    /// La música puede ir solo por el lado derecho.
    @Test func musicOnOneSideCounts() async throws {
        let folder = try FixtureMaker.folder(), url = try FixtureMaker.folder().appending(path: "derecha.wav"), tone = Sounds.tone(1_000, 4)
        try Sounds.write([[Float](repeating: 0, count: tone.count), tone], to: url)
        let asset = AVURLAsset(url: url), id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        #expect(try await VoiceSeparator.separate(asset, trackID: id, into: folder, sorter: { AllMusic() }) { _ in } == [.voice(id), .music(id), .background(id)])
    }

    /// Medio segundo de música no da para una pista, pero no se pierde: se queda en el ambiente.
    @Test func briefMusicStaysInTheAmbience() async throws {
        let folder = try FixtureMaker.folder(), url = try FixtureMaker.folder().appending(path: "breve.wav")
        try Sounds.write([[Float](repeating: 0, count: 48_000) + Sounds.tone(1_000, 0.5) + [Float](repeating: 0, count: 96_000)], to: url)
        let asset = AVURLAsset(url: url), id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        #expect(try await VoiceSeparator.separate(asset, trackID: id, into: folder, sorter: { AllMusic() }) { _ in } == [.voice(id), .background(id)])
        let ambience = try await Sounds.heard(in: AVURLAsset(url: folder.appending(path: "ambiente-\(id).m4a")))
        #expect(Sounds.tone(1_000, in: ambience, 1.1, 1.4) > -14)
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

    /// Lo demás de la separación tampoco acumula memoria, dure lo que dure el vídeo.
    @Test func memoryStaysFlat() async throws {
        let asset = AVURLAsset(url: try await FixtureMaker.video(duration: 180)), used = Mutex<[Double]>([])
        let id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        _ = try await VoiceSeparator.separate(asset, trackID: id, into: FixtureMaker.folder(), sorter: { AllBackground() }) { value in
            if value > 0.2, value < 1 { used.withLock { $0.append(megabytesInUse()) } }
        }
        let all = used.withLock { $0 }, third = all.count / 3
        print("MEMORIA resto", stride(from: 0, to: all.count, by: max(all.count / 12, 1)).map { Int(all[$0]) })
        #expect(third > 0 && all.suffix(third).max()! - all.prefix(third).max()! < 30)
    }

    @Test func cancellingLeavesNoFiles() async throws {
        let url = try await FixtureMaker.video(duration: 600), folder = try FixtureMaker.folder()
        let started = AsyncStream.makeStream(of: Void.self)
        let id = try #require(try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first).trackID
        let task = Task { try await VoiceSeparator.separate(AVURLAsset(url: url), trackID: id, into: folder, sorter: { AllBackground() }) { _ in started.continuation.yield() } }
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
        await #expect(throws: MediaError.diskFull) { try await VoiceSeparator.separate(asset, trackID: id, into: disk, sorter: { AllBackground() }) { _ in } }
        #expect(try !FileManager.default.contentsOfDirectory(atPath: disk.path).contains { $0.hasSuffix(".m4a") })
    }

    @Test func videoWithoutAudioExplainsWhy() async throws {
        let asset = AVURLAsset(url: try await FixtureMaker.video(duration: 1, silences: nil))
        await #expect(throws: MediaError.noAudio) { try await VoiceSeparator.separate(asset, trackID: 2, into: FixtureMaker.folder(), sorter: { AllBackground() }) { _ in } }
    }
}
