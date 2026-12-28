import Foundation

/// Reparte un sonido entre varias pistas, frecuencia a frecuencia, según los pesos que da un modelo.
///
/// Va por tramos de 12 s, uno cada 8, que se funden entre sí. Solo guarda el tramo en curso, dure lo que dure el sonido.
public struct SoundSplitter {
    /// El sonido que entiende el modelo.
    public static let sampleRate = 44_100.0
    public static let bins = size / 2 + 1, frames = 1 + segment / hop
    private static let size = 2_048, hop = 512, segment = 529_200, step = 352_800
    /// El volumen al que se pasa cada tramo al modelo.
    private static let modelLevel: Float = 0.1

    /// Recibe el espectro de un tramo en mono, primero la parte real y luego la imaginaria, ordenado por frecuencia y dentro por tiempo.
    /// Devuelve el peso de cada pista, en el mismo orden.
    public typealias Weigh = (_ spectrum: [Float]) throws -> [[Float]]

    private let weigh: Weigh
    private let segment: Int, step: Int, frames: Int
    private let fourier = Fourier(size: size)
    private let window: [Float]
    /// Lo que suman las ventanas en cada muestra, para deshacerlas, junto con el fundido entre tramos.
    private let shape: [Float]

    private var input: [[Float]]
    /// Por pista y canal, lo que aún ha de sumarse con el tramo siguiente.
    private var output: [[[Float]]]
    private var received = 0, delivered = 0, toSkip: Int

    public init(channels: Int, kinds: Int, weigh: @escaping Weigh) {
        self.init(channels: channels, kinds: kinds, segment: Self.segment, step: Self.step, weigh: weigh)
    }

    init(channels: Int, kinds: Int, segment: Int, step: Int, weigh: @escaping Weigh) {
        (self.weigh, self.segment, self.step) = (weigh, segment, step)
        let size = Self.size, hop = Self.hop, frames = 1 + segment / hop, fade = segment - step
        self.frames = frames
        let window = (0..<size).map { 0.5 - 0.5 * cos(2 * Float.pi * Float($0) / Float(size)) }
        self.window = window
        var sums = [Float](repeating: 0, count: segment + size)
        for frame in 0..<frames { for index in 0..<size { sums[frame * hop + index] += window[index] * window[index] } }
        shape = (0..<segment).map { index in
            let rise = index < fade ? index : index >= step ? segment - 1 - index : fade
            let ramp = pow(sin(Float.pi / 2 * (Float(rise) + 0.5) / Float(fade)), 2)
            return (rise == fade ? 1 : ramp) / (sums[index + size / 2] * Float(size))
        }
        // El primer tramo empieza con silencio, para que el sonido no entre a medio fundido.
        toSkip = fade
        input = Array(repeating: [Float](repeating: 0, count: fade), count: channels)
        output = Array(repeating: Array(repeating: [Float](repeating: 0, count: segment), count: channels), count: kinds)
    }

    /// Las muestras que guarda ahora mismo.
    var waiting: Int { input[0].count }

    /// Recibe un trozo, una lista por canal, y devuelve lo que ya esté listo, por pista y canal. Va con retraso.
    public mutating func process(_ sound: [[Float]]) throws -> [[[Float]]] {
        received += sound[0].count
        return try push(sound)
    }

    /// Lo que quedaba por salir. En total sale tanto como ha entrado.
    public mutating func finish() throws -> [[[Float]]] {
        var ready = empty
        while delivered < received {
            let more = try push(Array(repeating: [Float](repeating: 0, count: step), count: input.count))
            for kind in ready.indices { for channel in ready[kind].indices { ready[kind][channel] += more[kind][channel] } }
        }
        return ready
    }

    private var empty: [[[Float]]] { output.map { $0.map { _ in [] } } }

    private mutating func push(_ sound: [[Float]]) throws -> [[[Float]]] {
        for channel in input.indices { input[channel] += sound[channel] }
        var ready = empty
        while input[0].count >= segment {
            try splitSegment()
            let count = max(min(step - toSkip, received - delivered), 0)
            for kind in output.indices {
                for channel in input.indices {
                    ready[kind][channel] += output[kind][channel][toSkip..<toSkip + count]
                    output[kind][channel].removeFirst(step)
                    output[kind][channel] += [Float](repeating: 0, count: step)
                }
            }
            for channel in input.indices { input[channel].removeFirst(step) }
            delivered += count
            toSkip = 0
        }
        return ready
    }

    private mutating func splitSegment() throws {
        let sound = input.map { Array($0.prefix(segment)) }, share = 1 / Float(sound.count)
        let power = (0..<segment).reduce(Float(0)) { sum, index in
            let sample = sound.reduce(Float(0)) { $0 + $1[index] } * share
            return sum + sample * sample
        }
        let level = (power / Float(segment)).squareRoot()
        guard level > 1e-6 else { return }

        let spectra = sound.map(spectrum), gain = share * Self.modelLevel / level
        var mono = [Float](repeating: 0, count: 2 * Self.bins * frames)
        for spectrum in spectra { for index in mono.indices { mono[index] += spectrum[index] * gain } }
        let weights = try weigh(mono)
        for channel in spectra.indices {
            // La inversa da dos sonidos reales de una vez, uno en cada parte.
            for first in stride(from: 0, to: output.count, by: 2) {
                let second = first + 1 < output.count ? first + 1 : nil
                var parts = [Float](repeating: 0, count: segment + Self.size), others = parts
                resynthesize(spectra[channel], weights[first], second.map { weights[$0] }, &parts, &others)
                for index in 0..<segment { output[first][channel][index] += parts[index + Self.size / 2] * shape[index] }
                if let second { for index in 0..<segment { output[second][channel][index] += others[index + Self.size / 2] * shape[index] } }
            }
        }
    }

    /// Parte real y luego imaginaria, por frecuencia y dentro por tiempo.
    private func spectrum(of sound: [Float]) -> [Float] {
        let size = Self.size, half = size / 2, bins = Self.bins, last = sound.count - 1
        var result = [Float](repeating: 0, count: 2 * bins * frames)
        for frame in 0..<frames {
            var real = [Float](repeating: 0, count: size), imaginary = real
            for index in 0..<size {
                // En los extremos, el sonido se refleja.
                var position = abs(frame * Self.hop + index - half)
                if position > last { position = 2 * last - position }
                real[index] = sound[position] * window[index]
            }
            fourier.transform(&real, &imaginary)
            for bin in 0..<bins {
                result[bin * frames + frame] = real[bin]
                result[(bins + bin) * frames + frame] = imaginary[bin]
            }
        }
        return result
    }

    private func resynthesize(_ spectrum: [Float], _ first: [Float], _ second: [Float]?, _ parts: inout [Float], _ others: inout [Float]) {
        let size = Self.size, bins = Self.bins, half = size / 2
        for frame in 0..<frames {
            var real = [Float](repeating: 0, count: size), imaginary = real
            for bin in 0..<bins {
                let index = bin * frames + frame, a = first[index], b = second?[index] ?? 0
                let x = spectrum[index], y = bin == 0 || bin == half ? 0 : spectrum[bins * frames + index]
                // Se guarda conjugado: así la inversa sale de la directa. El segundo sonido va girado un cuarto de vuelta.
                real[bin] = a * x - b * y
                imaginary[bin] = -(a * y + b * x)
                if bin > 0, bin < half {
                    real[size - bin] = a * x + b * y
                    imaginary[size - bin] = -(b * x - a * y)
                }
            }
            fourier.transform(&real, &imaginary)
            let start = frame * Self.hop
            for index in 0..<size {
                parts[start + index] += real[index] * window[index]
                others[start + index] -= imaginary[index] * window[index]
            }
        }
    }
}
