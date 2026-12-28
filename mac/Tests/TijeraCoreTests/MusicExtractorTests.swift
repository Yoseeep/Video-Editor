import Foundation
import Testing
@testable import TijeraCore

@Suite struct MusicExtractorTests {
    private static let segment = 20_000, step = 15_000, frames = 20, bins = 2_048

    private func noise(_ count: Int, seed: UInt32 = 7) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state) / Float(UInt32.max) * 0.4 - 0.2
        }
    }

    private func extract(_ sound: [[Float]], _ model: @escaping MusicExtractor.Extract) throws -> [[Float]] {
        var extractor = MusicExtractor(channels: sound.count, segment: Self.segment, step: Self.step, extract: model)
        var result = Array(repeating: [Float](), count: sound.count)
        func add(_ part: [[Float]]) { for (index, samples) in part.enumerated() { result[index] += samples } }
        for start in stride(from: 0, to: sound[0].count, by: 4_096) { add(try extractor.process(sound.map { Array($0[start..<min(start + 4_096, $0.count)]) })) }
        add(try extractor.finish())
        return result
    }

    private func difference(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

    private func statistics(_ values: [Float]) -> (mean: Float, deviation: Float) {
        let mean = values.reduce(0.0) { $0 + Double($1) } / Double(values.count)
        return (Float(mean), Float((values.reduce(0.0) { $0 + pow(Double($1) - mean, 2) } / Double(values.count - 1)).squareRoot()))
    }

    /// Con un modelo que devuelve el espectro tal cual y nada por la otra rama, sale el mismo sonido.
    @Test(arguments: [1, 9_000, 15_000, 52_001]) func spectrumComesBackAsTheSameSound(count: Int) throws {
        let sound = [noise(count), noise(count, seed: 99)]
        let result = try extract(sound) { spectrum, wave in (spectrum, wave.map { _ in 0 }) }
        for channel in 0..<2 {
            #expect(result[channel].count == count)
            // Al modelo no le llega la frecuencia más alta, que casi no pesa.
            #expect(difference(result[channel], sound[channel]) < 0.02)
        }
    }

    @Test func waveComesBackAsTheSameSound() throws {
        let sound = [noise(40_000), noise(40_000, seed: 5)]
        let result = try extract(sound) { spectrum, wave in (spectrum.map { _ in 0 }, wave) }
        for channel in 0..<2 { #expect(difference(result[channel], sound[channel]) < 0.01) }
    }

    /// El modelo suma tres sonidos: batería, bajo y otros. Cada uno trae su media.
    @Test func averageCountsThreeTimes() throws {
        let result = try extract([noise(45_000).map { $0 + 0.1 }]) { spectrum, wave in (spectrum.map { _ in 0 }, wave.map { _ in 0 }) }
        #expect(result[0][16_000..<29_000].allSatisfy { abs($0 - 0.3) < 0.01 })
    }

    /// Lo que recibe el modelo va centrado en cero y con desviación uno, y ordenado como en HTDemucs: izquierda real, izquierda imaginaria, derecha real y derecha imaginaria.
    @Test func modelGetsNormalizedSound() throws {
        let tone = (0..<Self.segment).map { 0.2 * cos(2 * Float.pi * 100 * Float($0) / 4_096) }, silence = tone.map { _ in Float(0) }
        var calls = 0
        _ = try extract([silence, tone]) { spectrum, wave in
            calls += 1
            guard calls == 2 else { return (spectrum, wave) }
            for values in [spectrum, wave] {
                let (mean, deviation) = statistics(values)
                #expect(abs(mean) < 0.001 && abs(deviation - 1) < 0.01)
            }
            let size = Self.bins * Self.frames, at = 100 * Self.frames + 6
            let left = hypot(spectrum[at], spectrum[size + at]), right = hypot(spectrum[2 * size + at], spectrum[3 * size + at])
            #expect(right > 50 * left)
            return (spectrum, wave)
        }
        #expect(calls >= 2)
    }

    /// El signo de la parte imaginaria es el de la transformada de siempre: con él del revés, el sonido vuelve igual pero la red no entiende nada.
    @Test func phaseIsTheUsualOne() throws {
        func tone(_ phase: Float) -> [Float] { (0..<Self.segment).map { 0.2 * cos(2 * Float.pi * 100 * Float($0 % 4_096) / 4_096 + phase) } }
        var angles: [Float] = []
        _ = try extract([tone(0.5), tone(1)]) { spectrum, wave in
            // En el segundo tramo, la trama 6 empieza en la muestra 15.000 - 5.000 + 4.608 del sonido.
            let size = Self.bins * Self.frames, at = 100 * Self.frames + 6
            if angles.count < 4 { angles += [atan2(spectrum[size + at], spectrum[at]), atan2(spectrum[3 * size + at], spectrum[2 * size + at])] }
            return (spectrum, wave)
        }
        let start = 2 * Float.pi * 100 * Float((15_000 - 5_000 + 4_608) % 4_096) / 4_096
        for (angle, phase) in zip(angles.suffix(2), [Float(0.5), 1]) {
            #expect(cos(angle - start - phase) > 0.999, "\(angle)")
        }
    }

    /// Un solo canal va al modelo por los dos lados.
    @Test func monoGoesToBothSides() throws {
        let result = try extract([noise(20_000)]) { spectrum, wave in
            #expect(Array(wave.prefix(Self.segment)) == Array(wave.suffix(Self.segment)))
            return (spectrum.map { _ in 0 }, wave)
        }
        #expect(result.count == 1 && difference(result[0], noise(20_000)) < 0.01)
    }

    @Test func silenceDoesNotAskTheModel() throws {
        var calls = 0
        let result = try extract([[Float](repeating: 0, count: 30_000)]) { spectrum, wave in calls += 1; return (spectrum, wave) }
        #expect(calls == 0 && result[0].count == 30_000 && result[0].allSatisfy { $0 == 0 })
    }
}
