import AVFoundation
import Foundation
import Synchronization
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

    /// La memoria no crece con lo que dura el vídeo: en uno largo se llenaría el Mac.
    @Test func memoryStaysFlat() async throws {
        let url = try FixtureMaker.folder().appending(path: "largo.wav"), used = Mutex<[Double: Double]>([:])
        try Sounds.write([song(40 * 48_000)], to: url)
        let asset = AVURLAsset(url: url), id = try #require(try await asset.loadTracks(withMediaType: .audio).first).trackID
        _ = try await VoiceSeparator.separate(asset, trackID: id, into: FixtureMaker.folder(), sorter: { try SoundSorter(models: Self.models) }) { value in
            used.withLock { $0[value] = megabytesInUse() }
        }
        let all = used.withLock { $0 }, early = all.filter { (0.3...0.6).contains($0.key) }.values.max() ?? 0, late = all.filter { $0.key > 0.6 }.values.max() ?? 0
        print("MEMORIA \(all.sorted { $0.key < $1.key }.map { "\(Int($0.key * 100)) %: \(Int($0.value))" })")
        #expect(early > 0 && late - early < 100)
    }

    /// Una habitación sin música: no aparece esa pista, y en el ambiente casi no queda voz.
    @Test(arguments: [Room.furnished, .echoing]) fileprivate func quietRoomHasOnlyVoiceAndAmbience(_ room: Room) async throws {
        let sound = room.fill(try Sounds.say("Hola, hoy vamos a ver cómo se quita el ruido.") + [Float](repeating: 0, count: 72_000))
        let parts = try await separate(sound), id = try #require(parts.keys.first).number
        #expect(Set(parts.keys) == [.voice(id), .background(id)])
        let left = Sounds.level(try #require(parts[.background(id)]))
        print("NIVELES \(room): voz en el ambiente \(left) de \(Sounds.level(sound))")
        #expect(Sounds.level(sound) - left > (room == .furnished ? 30 : 15))
    }
}

/// Lo que ocupa ahora este proceso, como lo cuenta el Monitor de Actividad.
private func megabytesInUse() -> Double {
    var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}

/// `furnished` tiene un eco corto y difuso, como un cuarto con muebles. `echoing`, rebotes sueltos y fuertes, como un garaje vacío.
private enum Room {
    case furnished, echoing

    func fill(_ dry: [Float]) -> [Float] {
        var echoes: [(delay: Int, gain: Float)] = [(1_900, 0.35), (3_700, 0.245), (6_100, 0.17), (9_500, 0.12), (14_000, 0.084)]
        if self == .furnished {
            // Se apaga 60 dB en 0,35 s y suma un 35 % del sonido directo. Con 800 rebotes ya no se distinguen sueltos.
            let tail = (0..<800).map { _ in Int.random(in: 384..<16_800) }.map { ($0, Float.random(in: -1...1) * pow(10, -3 * Float($0) / 16_800)) }
            let power = tail.reduce(Float(0)) { $0 + $1.1 * $1.1 }.squareRoot()
            echoes = tail.map { (delay: $0.0, gain: $0.1 * 0.35 / power) }
        }
        var wet = dry
        dry.withUnsafeBufferPointer { dry in
            wet.withUnsafeMutableBufferPointer { wet in
                for echo in echoes where echo.delay < dry.count { for index in echo.delay..<dry.count { wet[index] += dry[index - echo.delay] * echo.gain } }
            }
        }
        return wet
    }
}
