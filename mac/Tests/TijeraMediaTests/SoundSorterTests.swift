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

    /// Un arpegio que suena como un piano, durante lo mismo que `count` muestras.
    private func song(_ count: Int) -> [Float] {
        let notes = [261.6, 329.6, 392, 523.3, 392, 329.6, 293.7, 349.2, 440, 587.3, 440, 349.2]
        return (0..<count).map { index in
            var sum = 0.0
            for back in 0..<3 {
                let note = index / 12_000 - back
                guard note >= 0 else { continue }
                let time = Double(index - note * 12_000) / 48_000, pitch = notes[note % notes.count]
                for harmonic in 1...6 { sum += sin(2 * .pi * pitch * Double(harmonic) * time) * exp(-4 * time * Double(harmonic).squareRoot()) / Double(harmonic * harmonic) }
            }
            return Float(0.05 * sum)
        }
    }

    @Test func musicGoesOnWhileSomeoneSpeaks() async throws {
        let quiet = [Float](repeating: 0, count: 96_000)
        let voice = quiet + (try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido de un vídeo grabado en un bar.")) + quiet
        let song = song(voice.count), parts = try await separate(zip(voice, song).map(+))
        let id = try #require(parts.keys.first).number, talking = 100_000..<voice.count - 100_000
        let music = try #require(parts[.music(id)], "No ha encontrado la música"), rest = try #require(parts[.background(id)])
        print("NIVELES música \(Sounds.level(music[talking])) de \(Sounds.level(song[talking])), ambiente \(Sounds.level(rest[talking])), voz \(Sounds.level(voice[talking]))")
        #expect(abs(Sounds.level(music[talking]) - Sounds.level(song[talking])) < 3)
        #expect(Sounds.level(voice[talking]) - Sounds.level(rest[talking]) > 20)
    }

    /// Una habitación con eco y sin música: no aparece esa pista, y en el ambiente casi no queda voz.
    @Test func quietRoomHasOnlyVoiceAndAmbience() async throws {
        let dry = try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido.") + [Float](repeating: 0, count: 72_000)
        let room = dry.indices.map { index in
            dry[index] + [1_900, 3_700, 6_100, 9_500, 14_000].enumerated().reduce(Float(0)) { sum, echo in
                index < echo.element ? sum : sum + dry[index - echo.element] * 0.35 * pow(0.7, Float(echo.offset))
            }
        }
        let parts = try await separate(room), id = try #require(parts.keys.first).number
        #expect(Set(parts.keys) == [.voice(id), .background(id)])
        let left = Sounds.level(try #require(parts[.background(id)]))
        print("NIVELES voz en el ambiente \(left) de \(Sounds.level(room))")
        #expect(Sounds.level(room) - left > 20)
    }
}
