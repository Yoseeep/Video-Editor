import Foundation
import Testing
@testable import TijeraCore

@Suite struct SoundSplitterTests {
    /// Tramos cortos, para que la prueba no tarde: 20 tramas en vez de 12 s.
    private static let segment = 9_728, step = 6_144, frames = 20, bins = 1_025

    private func noise(_ count: Int, seed: UInt32 = 7) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 1_664_525 &+ 1_013_904_223
            return Float(state) / Float(UInt32.max) * 0.4 - 0.2
        }
    }

    private func split(_ sound: [[Float]], chunk: Int = 4_096, weigh: @escaping ([Float]) throws -> [[Float]]) throws -> [[[Float]]] {
        var splitter = SoundSplitter(channels: sound.count, kinds: 2, segment: Self.segment, step: Self.step, weigh: weigh)
        var result = Array(repeating: Array(repeating: [Float](), count: sound.count), count: 2)
        func add(_ parts: [[[Float]]]) { for (kind, channels) in parts.enumerated() { for (index, samples) in channels.enumerated() { result[kind][index] += samples } } }
        for start in stride(from: 0, to: sound[0].count, by: chunk) { add(try splitter.process(sound.map { Array($0[start..<min(start + chunk, $0.count)]) })) }
        add(try splitter.finish())
        return result
    }

    private func difference(_ a: [Float], _ b: [Float]) -> Float { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }

    @Test func partsAddUpToTheWhole() throws {
        let sound = noise(40_000)
        var seed: UInt32 = 1
        let parts = try split([sound]) { _ in
            seed += 1
            let first = noise(Self.bins * Self.frames, seed: seed).map { $0 * 2 + 0.5 }
            return [first, first.map { 1 - $0 }]
        }
        #expect(difference(zip(parts[0][0], parts[1][0]).map(+), sound) < 0.0001)
        #expect(difference(parts[0][0], sound) > 0.01)
    }

    @Test(arguments: [1, 5_000, 6_144, 30_001]) func everyPartKeepsTheLengthAndTheChannels(count: Int) throws {
        let sound = [noise(count), noise(count, seed: 99)]
        let all = [Float](repeating: 1, count: Self.bins * Self.frames), none = all.map { _ in Float(0) }
        let parts = try split(sound) { _ in [all, none] }
        for channel in 0..<2 {
            #expect(parts[0][channel].count == count && parts[1][channel].count == count)
            #expect(difference(parts[0][channel], sound[channel]) < 0.0001)
            #expect(parts[1][channel].allSatisfy { abs($0) < 0.00001 })
        }
    }

    /// Lo grave a un lado y lo agudo al otro: un tono de cada va a su pista.
    @Test func weightsChooseByFrequency() throws {
        let low = (0..<40_000).map { 0.2 * sin(2 * Float.pi * 430 * Float($0) / 44_100) }, high = (0..<40_000).map { 0.2 * sin(2 * Float.pi * 8_600 * Float($0) / 44_100) }
        let isLow = (0..<Self.bins * Self.frames).map { Float($0 / Self.frames < 100 ? 1 : 0) }
        let parts = try split([zip(low, high).map(+)]) { _ in [isLow, isLow.map { 1 - $0 }] }
        // Al empezar y acabar de golpe, un tono suena en todas las frecuencias.
        func middle(_ sound: [Float]) -> [Float] { Array(sound[4_000..<36_000]) }
        #expect(difference(middle(parts[0][0]), middle(low)) < 0.01 && difference(middle(parts[1][0]), middle(high)) < 0.01)
    }

    /// El modelo recibe siempre el mismo volumen, con las partes real e imaginaria una detrás de otra.
    @Test func modelHearsTheSameLevel() throws {
        for gain in [Float(0.01), 1] {
            var levels: [Float] = []
            _ = try split([noise(30_000).map { $0 * gain }]) { spectrum in
                #expect(spectrum.count == 2 * Self.bins * Self.frames)
                levels.append((spectrum.reduce(0) { $0 + $1 * $1 } / Float(spectrum.count)).squareRoot())
                return [spectrum.prefix(spectrum.count / 2).map { _ in 1 }, spectrum.prefix(spectrum.count / 2).map { _ in 0 }]
            }
            // Ruido de volumen 0,1 en una ventana de Hann de 2048: 0,1 · √(768) / √2.
            #expect(levels.count > 3 && abs(levels[1] - 1.96) < 0.2, "\(levels)")
        }
    }

    @Test func silenceDoesNotAskTheModel() throws {
        var calls = 0
        let parts = try split([[Float](repeating: 0, count: 30_000)]) { _ in calls += 1; return [[], []] }
        #expect(calls == 0 && parts[0][0].count == 30_000 && parts[1][0].allSatisfy { $0 == 0 })
    }

    @Test func chunkSizeDoesNotMatter() throws {
        let sound = [noise(30_000)], half = [Float](repeating: 0.5, count: Self.bins * Self.frames)
        #expect(try split(sound, chunk: 4_096) { _ in [half, half] } == split(sound, chunk: 30_000) { _ in [half, half] })
    }

    @Test func memoryDoesNotGrow() throws {
        let half = [Float](repeating: 0.5, count: Self.bins * Self.frames)
        var splitter = SoundSplitter(channels: 1, kinds: 2, segment: Self.segment, step: Self.step) { _ in [half, half] }
        for _ in 0..<40 { _ = try splitter.process([noise(4_096)]) }
        #expect(splitter.waiting < 2 * Self.segment)
    }
}
