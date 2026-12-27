import Foundation
import Testing
@testable import TijeraCore

@Suite struct BackgroundCleanerTests {
    private static let rate = 48_000

    /// Una «voz» de sílabas con armónicos: habla del segundo 1 al 3 y del 4 al 6, de 7 en total.
    private let voice: [Float] = (0..<7 * rate).map { index in
        let time = Double(index) / Double(rate)
        guard (1..<3).contains(time) || (4..<6).contains(time) else { return 0 }
        let syllable = max(0, sin(2 * Double.pi * 3 * time))
        let pitch: Double = 150 + 20 * sin(2 * Double.pi * 0.7 * time)
        var sum = 0.0
        for harmonic in 1...12 { sum += sin(2 * Double.pi * pitch * Double(harmonic) * time) / Double(harmonic) }
        return Float(0.1 * syllable * sum)
    }
    /// La que se cuela en el fondo, 12 dB por debajo y con un eco.
    private var leak: [Float] { voice.indices.map { 0.25 * voice[$0] + ($0 > 6_000 ? 0.12 * voice[$0 - 6_000] : 0) } }

    private func noise(_ level: Float) -> [Float] {
        var state: UInt32 = 7
        return voice.map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return level * (Float(state) / Float(UInt32.max) * 2 - 1)
        }
    }

    /// Teclas: golpes de 10 ms en cada medio segundo.
    private var keys: [Float] {
        let hiss = noise(0.2)
        return voice.indices.map { index in
            let since = index % 24_000 - 9_000
            return since >= 0 && since < 2_400 ? hiss[index] * exp(-Float(since) / 300) : 0
        }
    }

    private func clean(_ background: [Float], chunk: Int = 4_096) -> [Float] {
        var cleaner = BackgroundCleaner(channels: 1), result: [Float] = []
        for start in stride(from: 0, to: voice.count, by: chunk) {
            let part = start..<min(start + chunk, voice.count)
            result += cleaner.process(voice: [Array(voice[part])], background: [Array(background[part])])[0]
        }
        return result + cleaner.finish()[0]
    }

    private func level(_ samples: [Float], _ from: Double, _ to: Double) -> Double {
        let part = samples[Int(from * Double(Self.rate))..<Int(to * Double(Self.rate))]
        return 10 * log10(part.reduce(0.0) { $0 + Double($1 * $1) } / Double(part.count) + 1e-12)
    }

    @Test func leakedVoiceGoesDownToTheUsualBackground() {
        let air = noise(0.002), dirty = zip(leak, air).map(+), result = clean(dirty)
        #expect(level(dirty, 4, 6) - level(result, 4, 6) > 15)
        #expect(abs(level(result, 4, 6) - level(air, 4, 6)) < 4)
    }

    @Test func nothingOfTheVoiceIsLeftInTheBackground() {
        for sound in [noise(0.002), zip(noise(0.002), keys).map(+)] {
            let result = clean(zip(leak, sound).map(+)), part = Self.rate..<6 * Self.rate
            // Qué parte de lo que sale sigue la forma de la voz colada: un parecido de 0 es que no queda nada de ella.
            func product(_ a: [Float], _ b: [Float]) -> Double { part.reduce(0) { $0 + Double(a[$1] * b[$1]) } }
            let leak = leak, alike = product(result, leak) / product(leak, leak)
            #expect(abs(alike) < 0.003)
        }
    }

    /// Un hueco con otro nivel también delataría cuándo se habla.
    @Test func theRoomSoundsTheSameWhileSomeoneSpeaks() {
        let air = noise(0.002), result = clean(zip(leak, air).map(+))
        for start in stride(from: 1.0, to: 5.9, by: 0.1) { #expect(abs(level(result, start, start + 0.1) - level(air, 0.2, 0.9)) < 2.5) }
    }

    @Test func eachChannelKeepsItsOwnBackground() {
        var cleaner = BackgroundCleaner(channels: 2)
        let silence = [Float](repeating: 0, count: voice.count), dirty = zip(leak, noise(0.002)).map(+)
        let first = cleaner.process(voice: [voice, silence], background: [dirty, silence]), rest = cleaner.finish()
        #expect((first[1] + rest[1]).allSatisfy { abs($0) < 1e-5 })
    }

    @Test func soundWithoutVoiceIsUntouchedAndInPlace() {
        let air = zip(noise(0.01), keys).map(+), result = clean(air)
        #expect(result.count == air.count)
        // El primer segundo no lleva voz.
        #expect(zip(result, air).prefix(40_000).allSatisfy { abs($0 - $1) < 0.02 })
        #expect(abs(level(result, 0.1, 0.9) - level(air, 0.1, 0.9)) < 0.5)
    }

    @Test func keysAreStillHeardWhileSomeoneSpeaks() {
        let result = clean(zip(leak, keys).map(+))
        for key in stride(from: 1.1875, to: 6, by: 0.5) {
            #expect(abs(level(result, key, key + 0.01) - level(keys, key, key + 0.01)) < 3)
        }
    }

    @Test func chunkSizeDoesNotMatter() {
        let dirty = zip(leak, keys).map(+)
        #expect(clean(dirty, chunk: 4_096) == clean(dirty, chunk: 1_000))
    }

    @Test func shortSoundsKeepTheirLength() {
        for count in [1, 255, 1_024, 5_000] {
            var cleaner = BackgroundCleaner(channels: 2)
            let sound = Array(repeating: [Float](repeating: 0.1, count: count), count: 2)
            let first = cleaner.process(voice: sound, background: sound), rest = cleaner.finish()
            #expect(first[0].count + rest[0].count == count && first[1].count + rest[1].count == count)
        }
    }
}
