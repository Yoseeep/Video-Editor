import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

/// Con el modelo de verdad. Cada separación tarda, así que son pocas.
@Suite(.serialized, .timeLimit(.minutes(4))) struct SoundSorterTests {
    private static let models = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Models").standardized

    /// Las pistas que salen de un sonido, en mono y a 48 kHz.
    private func separate(_ sound: [Float]) async throws -> [TrackSource: [Float]] {
        let folder = try FixtureMaker.folder(), url = try FixtureMaker.folder().appending(path: "mezcla.wav")
        try Sounds.write([sound], to: url)
        let asset = AVURLAsset(url: url), id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        var result: [TrackSource: [Float]] = [:]
        for source in try await VoiceSeparator.separate(asset, trackID: id, into: folder, sorter: { try SoundSorter(models: Self.models) }, progress: { _ in }) {
            result[source] = try await Sounds.heard(in: AVURLAsset(url: folder.appending(path: source.file!)))
        }
        return result
    }

    @Test func musicGoesOnWhileSomeoneSpeaks() async throws {
        let quiet = [Float](repeating: 0, count: 96_000)
        let voice = quiet + (try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido de un vídeo grabado en un bar.")) + quiet
        let song = Scenes.song(voice.count), parts = try await separate(zip(voice, song).map(+))
        let id = try #require(parts.keys.first).number, talking = 100_000..<voice.count - 100_000
        let music = try #require(parts[.music(id)], "No ha encontrado la música"), rest = try #require(parts[.background(id)])
        print("NIVELES música \(Sounds.level(music[talking])) de \(Sounds.level(song[talking])), ambiente \(Sounds.level(rest[talking])), voz \(Sounds.level(voice[talking]))")
        #expect(abs(Sounds.level(music[talking]) - Sounds.level(song[talking])) < 3)
        #expect(Sounds.level(voice[talking]) - Sounds.level(rest[talking]) > 20)
    }

    /// La memoria no crece con lo que dura el vídeo: en uno largo se llenaría el Mac.
    @Test func memoryStaysFlat() throws {
        let sorter = try SoundSorter(models: Self.models), count = SoundSplitter.bins * SoundSplitter.frames * 2
        let spectrum = (0..<count).map { _ in Float.random(in: -0.1...0.1) }
        let used = try (0..<11).map { _ in
            try autoreleasepool { _ = try sorter.weigh(spectrum) { false } }
            return megabytesInUse()
        }
        print("MEMORIA modelo", used.map { Int($0) })
        #expect(used[0] > 0 && used[10] - used[3] < 60)
    }

    /// Una habitación sin música: no aparece esa pista, y en el ambiente casi no queda voz.
    @Test(arguments: [Room.furnished, .echoing]) func quietRoomHasOnlyVoiceAndAmbience(_ room: Room) async throws {
        let sound = room.fill(try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido.") + [Float](repeating: 0, count: 72_000))
        let parts = try await separate(sound), id = try #require(parts.keys.first).number
        #expect(Set(parts.keys) == [.voice(id), .background(id)])
        let left = Sounds.level(try #require(parts[.background(id)]))
        print("NIVELES \(room): voz en el ambiente \(left) de \(Sounds.level(sound))")
        #expect(Sounds.level(sound) - left > (room == .furnished ? 30 : 15))
    }
}
