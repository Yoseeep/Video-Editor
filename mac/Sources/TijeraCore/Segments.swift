import Foundation

/// Pasa un sonido seguido por algo que solo entiende tramos de una duración fija, y funde cada tramo con el siguiente.
/// Solo guarda el tramo en curso, dure lo que dure el sonido.
struct Segments {
    /// Recibe un tramo por canal y devuelve lo que sale, por pista y canal. `nil` es silencio.
    typealias Split = ([[Float]]) throws -> [[[Float]]]?

    private let length: Int, step: Int
    private let fade: [Float]
    private var input: [[Float]]
    /// Por pista y canal, lo que aún ha de sumarse con el tramo siguiente.
    private var output: [[[Float]]]
    private var received = 0, delivered = 0, toSkip: Int

    /// Hay un tramo cada `step` muestras; lo que se pisan es el fundido.
    init(channels: Int, kinds: Int, length: Int, step: Int) {
        (self.length, self.step) = (length, step)
        let overlap = length - step
        fade = (0..<overlap).map { pow(sin(Float.pi / 2 * (Float($0) + 0.5) / Float(overlap)), 2) }
        // El primer tramo empieza con silencio, para que el sonido no entre a medio fundido.
        toSkip = overlap
        input = Array(repeating: [Float](repeating: 0, count: overlap), count: channels)
        output = Array(repeating: Array(repeating: [Float](repeating: 0, count: length), count: channels), count: kinds)
    }

    /// Las muestras que guarda ahora mismo.
    var waiting: Int { input[0].count }

    mutating func process(_ sound: [[Float]], _ split: Split) throws -> [[[Float]]] {
        received += sound[0].count
        return try push(sound, split)
    }

    mutating func finish(_ split: Split) throws -> [[[Float]]] {
        var ready = empty
        while delivered < received {
            let more = try push(Array(repeating: [Float](repeating: 0, count: step), count: input.count), split)
            for kind in ready.indices { for channel in ready[kind].indices { ready[kind][channel] += more[kind][channel] } }
        }
        return ready
    }

    private var empty: [[[Float]]] { output.map { $0.map { _ in [] } } }

    private mutating func push(_ sound: [[Float]], _ split: Split) throws -> [[[Float]]] {
        for channel in input.indices { input[channel] += sound[channel] }
        var ready = empty
        while input[0].count >= length {
            if let parts = try split(input.map { Array($0.prefix(length)) }) { add(parts) }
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

    private mutating func add(_ parts: [[[Float]]]) {
        for kind in output.indices {
            for channel in input.indices {
                for index in 0..<length {
                    let gain = index < fade.count ? fade[index] : index >= step ? fade[length - 1 - index] : 1
                    output[kind][channel][index] += parts[kind][channel][index] * gain
                }
            }
        }
    }
}
