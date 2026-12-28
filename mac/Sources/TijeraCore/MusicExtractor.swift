import Foundation

/// Saca la música de un sonido con HTDemucs. Aquí está lo que rodea a la red: la transformada, la normalización y su vuelta.
///
/// Va por tramos de 7,8 s, que se pisan una cuarta parte.
public struct MusicExtractor {
    public static let sampleRate = 44_100.0
    public static let segment = 343_980, bins = size / 2, frames = 336
    private static let size = 4_096, hop = 1_024
    /// Cuánto se alarga el sonido por cada lado, reflejado, para que cada trama quede centrada en su salto.
    private static let margin = 3 * hop / 2

    /// Recibe el espectro y la onda de un tramo en estéreo, normalizados, y devuelve los de la música.
    /// El espectro va por canal, parte real e imaginaria, frecuencia y tiempo.
    public typealias Extract = (_ spectrum: [Float], _ wave: [Float]) throws -> (spectrum: [Float], wave: [Float])

    private let extract: Extract
    private let frames: Int
    private let fourier = Fourier(size: size)
    private let window = (0..<size).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(size)) }
    private var segments: Segments

    public init(channels: Int, extract: @escaping Extract) {
        self.init(channels: channels, segment: Self.segment, step: Self.segment * 3 / 4, extract: extract)
    }

    init(channels: Int, segment: Int, step: Int, extract: @escaping Extract) {
        self.extract = extract
        frames = (segment + Self.hop - 1) / Self.hop
        segments = Segments(channels: channels, kinds: 1, length: segment, step: step)
    }

    /// Recibe un trozo, una lista por canal, y devuelve la música que ya esté lista. Va con retraso.
    public mutating func process(_ sound: [[Float]]) throws -> [[Float]] { try segments.process(sound, music)[0] }

    /// Lo que quedaba por salir. En total sale tanto como ha entrado.
    public mutating func finish() throws -> [[Float]] { try segments.finish(music)[0] }

    /// `nil` si el tramo está en silencio.
    private func music(_ sound: [[Float]]) throws -> [[[Float]]]? {
        guard sound.contains(where: { $0.contains { abs($0) > 1e-6 } }) else { return nil }
        let left = sound[0], right = sound.count > 1 ? sound[1] : left
        var spectrum = spectrum(left, right), wave = left + right
        let (spectrumLevel, waveLevel) = (Self.normalize(&spectrum), Self.normalize(&wave))
        let found = try extract(spectrum, wave)
        // La red devuelve la suma de tres sonidos, y cada uno trae su media.
        var result = resynthesize(found.spectrum.map { $0 * spectrumLevel.deviation + 3 * spectrumLevel.mean }, length: left.count)
        for channel in 0..<2 {
            for index in left.indices { result[channel][index] += found.wave[channel * left.count + index] * waveLevel.deviation + 3 * waveLevel.mean }
        }
        return [Array(result.prefix(sound.count))]
    }

    /// Deja la media en cero y la desviación en uno.
    private static func normalize(_ values: inout [Float]) -> (mean: Float, deviation: Float) {
        let mean = values.reduce(0.0) { $0 + Double($1) } / Double(values.count)
        let deviation = (values.reduce(0.0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / Double(values.count - 1)).squareRoot()
        let (center, scale) = (Float(mean), Float(1 / (deviation + 1e-5)))
        for index in values.indices { values[index] = (values[index] - center) * scale }
        return (center, Float(deviation))
    }

    /// Los dos canales salen de una sola transformada, uno en cada parte.
    private func spectrum(_ left: [Float], _ right: [Float]) -> [Float] {
        let size = Self.size, count = Self.bins * frames, last = left.count - 1, scale = 1 / Float(size).squareRoot()
        var result = [Float](repeating: 0, count: 4 * count)
        for frame in 0..<frames {
            var real = [Float](repeating: 0, count: size), imaginary = real
            for index in 0..<size {
                // En los extremos, el sonido se refleja.
                var position = abs(frame * Self.hop - Self.margin + index)
                if position > last { position = max(2 * last - position, 0) }
                (real[index], imaginary[index]) = (left[position] * window[index] * scale, right[position] * window[index] * scale)
            }
            fourier.transform(&real, &imaginary)
            for bin in 0..<Self.bins {
                let index = bin * frames + frame, mirror = (size - bin) % size
                result[index] = (real[bin] + real[mirror]) / 2
                result[count + index] = (imaginary[bin] - imaginary[mirror]) / 2
                result[2 * count + index] = (imaginary[bin] + imaginary[mirror]) / 2
                result[3 * count + index] = (real[mirror] - real[bin]) / 2
            }
        }
        return result
    }

    private func resynthesize(_ spectrum: [Float], length: Int) -> [[Float]] {
        let size = Self.size, count = Self.bins * frames
        // Las ventanas al cuadrado suman 1,5 en todas partes.
        let scale = 1 / (1.5 * Float(size).squareRoot())
        var result = [[Float]](repeating: [Float](repeating: 0, count: length), count: 2)
        for frame in 0..<frames {
            var real = [Float](repeating: 0, count: size), imaginary = real
            for bin in 0..<Self.bins {
                let index = bin * frames + frame, mirror = (size - bin) % size
                let (a, b) = (spectrum[index], bin == 0 ? 0 : spectrum[count + index]), (c, d) = (spectrum[2 * count + index], bin == 0 ? 0 : spectrum[3 * count + index])
                // Izquierda más derecha girada un cuarto de vuelta, conjugado: así la inversa sale de la directa.
                (real[mirror], imaginary[mirror]) = (a + d, b - c)
                (real[bin], imaginary[bin]) = (a - d, -(b + c))
            }
            fourier.transform(&real, &imaginary)
            for index in 0..<size {
                let position = frame * Self.hop - Self.margin + index
                guard position >= 0, position < length else { continue }
                result[0][position] += real[index] * window[index] * scale
                result[1][position] -= imaginary[index] * window[index] * scale
            }
        }
        return result
    }
}
