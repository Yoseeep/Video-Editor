import AVFoundation
import CryptoKit
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

@Suite(.serialized, .timeLimit(.minutes(4))) struct MusicImproverTests {
    /// Un tono grave hace de música y uno agudo de ambiente. Lo que hay en `folder` es un reparto malo: todo en el ambiente.
    private struct Scene {
        let folder: URL, asset: AVURLAsset, id: CMPersistentTrackID

        init(channels: Int = 1, count: Int = 480_000) async throws {
            let low = Sounds.tone(300, Double(count) / 48_000, amplitude: 0.1), high = Sounds.tone(6_000, Double(count) / 48_000, amplitude: 0.1)
            folder = try FixtureMaker.folder()
            let url = try FixtureMaker.folder().appending(path: "mezcla.wav"), mix = zip(low, high).map(+)
            try Sounds.write(Array(repeating: mix, count: channels), to: url)
            asset = AVURLAsset(url: url)
            id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
            try Sounds.write(Array(repeating: mix, count: channels), to: folder.appending(path: "ambiente-\(id).m4a"), compressed: true)
        }

        func heard(_ source: TrackSource) async throws -> [Float] {
            try await Sounds.heard(in: AVURLAsset(url: folder.appending(path: source.file!)))
        }
    }

    /// Una red que da por música lo que está por debajo de 2.700 Hz.
    private static func lowIsMusic(_ spectrum: [Float], _ wave: [Float]) -> (spectrum: [Float], wave: [Float]) {
        let frames = MusicExtractor.frames, bins = MusicExtractor.bins
        return (spectrum.enumerated().map { $0.offset / frames % bins < 250 ? $0.element : 0 }, wave.map { _ in 0 })
    }

    @Test(arguments: [1, 2]) func movesMusicOutOfTheAmbience(channels: Int) async throws {
        let scene = try await Scene(channels: channels)
        #expect(try await MusicImprover.improve(scene.asset, trackID: scene.id, in: scene.folder, network: { Self.lowIsMusic }) { _ in })
        let music = try await scene.heard(.fineMusic(scene.id)), rest = try await scene.heard(.fineBackground(scene.id))
        // Al oír dos canales en uno, los dos se suman: se compara con cómo suena así el original.
        let whole = try await Sounds.heard(in: scene.asset)
        #expect(abs(Sounds.tone(300, in: music, 2, 8) - Sounds.tone(300, in: whole, 2, 8)) < 0.5)
        #expect(abs(Sounds.tone(6_000, in: rest, 2, 8) - Sounds.tone(6_000, in: whole, 2, 8)) < 0.5)
        #expect(Sounds.tone(6_000, in: music, 2, 8) < -50)
        #expect(Sounds.tone(300, in: rest, 2, 8) < -45)
        #expect(abs(Double(music.count) / 48_000 - 10) < 0.05 && abs(Double(rest.count) / 48_000 - 10) < 0.05)
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: scene.folder.path)) == Set([TrackSource.background(scene.id), .fineMusic(scene.id), .fineBackground(scene.id)].map { $0.file! }))
    }

    @Test func withoutMusicNothingChanges() async throws {
        let scene = try await Scene()
        #expect(try await !MusicImprover.improve(scene.asset, trackID: scene.id, in: scene.folder, network: { { spectrum, wave in (spectrum.map { _ in 0 }, wave.map { _ in 0 }) } }) { _ in })
        #expect(try FileManager.default.contentsOfDirectory(atPath: scene.folder.path) == [TrackSource.background(scene.id).file!])
    }

    @Test func cancellingLeavesNoFiles() async throws {
        let scene = try await Scene(count: 2_880_000), started = AsyncStream.makeStream(of: Void.self)
        let task = Task { try await MusicImprover.improve(scene.asset, trackID: scene.id, in: scene.folder, network: { Self.lowIsMusic }) { _ in started.continuation.yield() } }
        for await _ in started.stream { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scene.folder.path) == [TrackSource.background(scene.id).file!])
    }

    /// Con los dos modelos de verdad, el de la app y el que se descarga: una canción con mucho eco mientras alguien habla.
    @Test func realModelFindsEchoingMusicBetter() async throws {
        let models = try FixtureMaker.folder().appending(path: "Modelos"), folder = try FixtureMaker.folder(), url = try FixtureMaker.folder().appending(path: "bar.wav")
        try await MusicImprover.install(into: models) { _ in }
        let voice = [Float](repeating: 0, count: 96_000) + (try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido de un vídeo grabado en un bar.")) + [Float](repeating: 0, count: 96_000)
        let song = Room.echoing.fill(Scenes.song(voice.count)), middle = 48_000..<voice.count - 48_000
        try Sounds.write([zip(voice, song).map(+)], to: url)
        let asset = AVURLAsset(url: url), id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        let sorter = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Models").standardized
        let found = try await VoiceSeparator.separate(asset, trackID: id, into: folder, sorter: { try SoundSorter(models: sorter) }) { _ in }
        let start = ContinuousClock.now
        #expect(try await MusicImprover.improve(asset, trackID: id, in: folder, models: models) { _ in })
        let time = start.duration(to: .now)

        func heard(_ source: TrackSource) async throws -> [Float] { try await Sounds.heard(in: AVURLAsset(url: folder.appending(path: source.file!))) }
        /// Cuánto se parece a la canción, en dB: más es mejor, y sin nada de música da 0.
        func fidelity(_ sound: [Float]) -> Double { Sounds.level(song[middle]) - Sounds.level(middle.map { song[$0] - sound[$0] }) }
        let before = found.contains(.music(id)) ? fidelity(try await heard(.music(id))) : 0
        let music = try await heard(.fineMusic(id)), rest = try await heard(.fineBackground(id)), after = fidelity(music)
        print("MÚSICA de \(before) a \(after) dB; ambiente \(Sounds.level(rest[middle])), canción \(Sounds.level(song[middle])), \(time) para \(voice.count / 48_000) s")
        #expect(after > 5 && after > before)
        // La canción no se queda en el ambiente, ni la voz vuelve a él.
        #expect(Sounds.level(rest[middle]) < Sounds.level(song[middle]) - 5)
    }

    // MARK: Descargarlo y borrarlo

    @Test func tamperedDownloadIsRejected() async throws {
        let folder = try FixtureMaker.folder(), fake = try FixtureMaker.folder().appending(path: "falso.zip")
        try Data("otra cosa".utf8).write(to: fake)
        await #expect(throws: MediaError.downloadFailed) { try await MusicImprover.install(into: folder, from: fake, sha256: MusicImprover.sha256) { _ in } }
        #expect(!MusicImprover.isInstalled(in: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func installsAndDeletesTheModel() async throws {
        let folder = try FixtureMaker.folder().appending(path: "Modelos"), source = try FixtureMaker.folder().appending(path: "musica.mlmodelc")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("modelo".utf8).write(to: source.appending(path: "pesos"))
        let zip = try FixtureMaker.folder().appending(path: "musica.zip")
        try MusicImprover.ditto(["-c", "-k", "--keepParent", source.path, zip.path])
        let sum = SHA256.hash(data: try Data(contentsOf: zip)).map { String(format: "%02x", $0) }.joined()
        try await MusicImprover.install(into: folder, from: zip, sha256: sum) { _ in }
        #expect(MusicImprover.isInstalled(in: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["musica.mlmodelc"])
        try MusicImprover.remove(from: folder)
        #expect(!MusicImprover.isInstalled(in: folder) && !FileManager.default.fileExists(atPath: folder.path))
    }
}
