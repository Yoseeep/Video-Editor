import Foundation

/// Quita del fondo la voz que se le ha colado: el eco de la habitación y lo que el aislador no recoge.
///
/// Compara el fondo con la voz ya separada, frecuencia a frecuencia. Donde el fondo solo repite lo que se dice, o su eco,
/// lo baja al nivel que tiene cuando nadie habla. Los golpes secos que no están en la voz, como los de un teclado, se dejan pasar.
public struct BackgroundCleaner {
    private static let size = 1024, hop = 256, bins = size / 2 + 1
    /// Tramas que hay que conocer por delante para decidir sobre una.
    private static let ahead = 4
    private static let history = 12

    private struct Frame {
        /// El fondo de cada canal: partes real e imaginaria.
        var rest: [(real: [Float], imaginary: [Float])]
        /// Energía de la voz, extendida a las frecuencias vecinas, y del fondo, suavizada.
        var voice: [Float]
        var background: [Float]
        /// Energía por bandas. La última es la de los golpes.
        var voiceBands: [Float]
        var backgroundBands: [Float]
    }

    private let bands: [Range<Int>]
    private let echoFade: Float
    private let hitFade: Float
    private let fourier = Fourier(size: size)
    private let window: [Float]

    // Lo que ha entrado y aún no llena una trama, por canal.
    private var voiceInput: [[Float]]
    private var restInput: [[Float]]
    private var output: [[Float]]
    private var received = 0, delivered = 0, toSkip = size - hop

    private var frames: [Frame] = []
    /// Posición en `frames` de la próxima trama que hay que decidir.
    private var next = 0
    private var echo = [Float](repeating: 0, count: bins)
    private var recentVoice: [Float]
    /// Cómo suena cada frecuencia cuando nadie habla.
    private var quiet = [Float](repeating: 1e-12, count: bins)
    private var openFor: [Int]

    public init(channels: Int, sampleRate: Double = 48_000) {
        func bin(_ frequency: Double) -> Int { min(Int((frequency * Double(Self.size) / sampleRate).rounded(.up)), Self.bins) }
        let edges = [0, 300, 800, 1_600, 3_000, 5_000, 8_000].map(bin) + [Self.bins]
        bands = zip(edges, edges.dropFirst()).map { $0..<$1 } + [bin(3_000)..<bin(14_000)]
        // El eco se da por apagado, 60 dB menos, en 1,2 s.
        let rate = sampleRate / Double(Self.hop)
        echoFade = Float(pow(10, -6 / rate / 1.2))
        hitFade = Float(pow(10, -6 / rate / 0.35))
        window = (0..<Self.size).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(Self.size)) }
        let silence = [Float](repeating: 0, count: Self.size - Self.hop)
        voiceInput = Array(repeating: silence, count: channels)
        restInput = voiceInput
        output = Array(repeating: silence, count: channels)
        recentVoice = Array(repeating: 0, count: bands.count)
        openFor = Array(repeating: 0, count: bands.count - 1)
    }

    /// Recibe la voz y el fondo del mismo trozo, una lista por canal, y devuelve el fondo limpio que ya esté listo. Va con algo de retraso.
    public mutating func process(voice: [[Float]], background: [[Float]]) -> [[Float]] {
        received += voice[0].count
        return push(voice: voice, background: background)
    }

    /// Lo que quedaba por salir. En total sale tanto como ha entrado.
    public mutating func finish() -> [[Float]] {
        let silence = Array(repeating: [Float](repeating: 0, count: Self.size + (Self.ahead + 1) * Self.hop), count: output.count)
        return push(voice: silence, background: silence)
    }

    private mutating func push(voice: [[Float]], background: [[Float]]) -> [[Float]] {
        for channel in output.indices {
            voiceInput[channel] += voice[channel]
            restInput[channel] += background[channel]
        }
        var start = 0
        var ready = Array(repeating: [Float](), count: output.count)
        while start + Self.size <= voiceInput[0].count {
            analyze(at: start)
            start += Self.hop
            if next + Self.ahead < frames.count { emit(into: &ready) }
        }
        for channel in output.indices {
            voiceInput[channel].removeFirst(start)
            restInput[channel].removeFirst(start)
        }
        // Al terminar no debe salir más de lo que entró.
        let count = min(ready[0].count, received - delivered)
        delivered += count
        return ready.map { Array($0.prefix(count)) }
    }

    private mutating func analyze(at start: Int) {
        let bins = Self.bins
        var voicePower = [Float](repeating: 0, count: bins), restPower = voicePower
        var rest: [(real: [Float], imaginary: [Float])] = []
        for channel in output.indices {
            // Las dos señales son reales: caben en una sola transformada, una en cada parte.
            var real = [Float](repeating: 0, count: Self.size), imaginary = real
            for index in 0..<Self.size {
                real[index] = voiceInput[channel][start + index] * window[index]
                imaginary[index] = restInput[channel][start + index] * window[index]
            }
            fourier.transform(&real, &imaginary)
            var restReal = [Float](repeating: 0, count: bins), restImaginary = restReal
            for bin in 0..<bins {
                let mirror = (Self.size - bin) % Self.size
                let voiceReal = (real[bin] + real[mirror]) / 2, voiceImaginary = (imaginary[bin] - imaginary[mirror]) / 2
                restReal[bin] = (imaginary[bin] + imaginary[mirror]) / 2
                restImaginary[bin] = (real[mirror] - real[bin]) / 2
                voicePower[bin] += voiceReal * voiceReal + voiceImaginary * voiceImaginary
                restPower[bin] += restReal[bin] * restReal[bin] + restImaginary[bin] * restImaginary[bin]
            }
            rest.append((restReal, restImaginary))
        }
        func sums(_ power: [Float]) -> [Float] { bands.map { $0.reduce(0) { $0 + power[$1] } } }
        frames.append(Frame(rest: rest,
                            voice: (0..<bins).map { bin in voicePower[max(bin - 4, 0)...min(bin + 4, bins - 1)].max()! },
                            background: Self.smooth(restPower), voiceBands: sums(voicePower), backgroundBands: sums(restPower)))
    }

    /// Cuánto se deja pasar de cada frecuencia en la trama que toca.
    private mutating func gains() -> [Float] {
        let last = frames.count - 1, now = next
        var gains = [Float](repeating: 1, count: Self.bins)
        for bin in gains.indices {
            echo[bin] = max(frames[now].voice[bin], echo[bin] * echoFade)
            var near: Float = 0
            for index in max(now - 3, 0)...min(now + 3, last) { near = max(near, frames[index].voice[bin]) }
            let leak = 8 * max(near, 3 * echo[bin])
            let around = max(now - 1, 0)...min(now + 1, last)
            let power = around.reduce(Float(0)) { $0 + frames[$1].background[bin] } / Float(around.count)
            // Sin voz ni eco, se aprende cómo suena el fondo. Subiendo y bajando poco a poco, los golpes sueltos no cuentan.
            if leak < power { quiet[bin] = max(quiet[bin] * (power > quiet[bin] ? 1.0715 : 0.9333), 1e-12) }
            gains[bin] = min((max(power - leak, min(quiet[bin], power)) / (power + 1e-20)).squareRoot(), 1)
        }
        openForHits(at: min(now + 2, last))
        for (band, range) in bands.dropLast().enumerated() where openFor[band] > 0 {
            let open = min(1, Float(openFor[band]) / 3)
            for bin in range { gains[bin] = max(gains[bin], open) }
            openFor[band] -= 1
        }
        return Self.smooth(gains)
    }

    /// Un golpe sube de pronto, también en los agudos, y es mucho más fuerte ahí que la voz.
    private mutating func openForHits(at index: Int) {
        let last = frames.count - 1, before = max(index - 10, 0)..<max(index - 2, 1)
        func isHit(_ band: Int) -> Bool {
            let isAll = band == bands.count - 1, power = frames[index].backgroundBands[band]
            let nearby = (max(index - 2, 0)...min(index + 2, last)).map { frames[$0].voiceBands[band] }.max()!
            recentVoice[band] = max(nearby, recentVoice[band] * hitFade)
            let voice = max((max(index - 2, 0)...min(index + 1, last)).map { frames[$0].voiceBands[band] }.max()!, 0.12 * recentVoice[band])
            let previous = before.reduce(Float(0)) { $0 + frames[$1].backgroundBands[band] } / Float(before.count)
            let usual = bands[band].reduce(Float(0)) { $0 + quiet[$1] }
            return power > (isAll ? 4 : 3) * previous && power > (isAll ? 2 : 4) * voice && power > 4 * usual
        }
        let hits = bands.indices.map(isHit)
        guard hits[bands.count - 1] else { return }
        for band in openFor.indices where hits[band] { openFor[band] = 7 }
    }

    private mutating func emit(into ready: inout [[Float]]) {
        let gains = gains(), bins = Self.bins, size = Self.size, hop = Self.hop
        for channel in output.indices {
            let rest = frames[next].rest[channel]
            var real = [Float](repeating: 0, count: size), imaginary = real
            for bin in 0..<bins {
                // La inversa sale de la directa con la parte imaginaria cambiada de signo.
                real[bin] = rest.real[bin] * gains[bin]
                imaginary[bin] = -rest.imaginary[bin] * gains[bin]
                if bin > 0, bin < size / 2 { (real[size - bin], imaginary[size - bin]) = (real[bin], -imaginary[bin]) }
            }
            fourier.transform(&real, &imaginary)
            // `output` guarda lo que aún ha de sumarse con las tramas siguientes. Las ventanas al cuadrado suman 1,5.
            output[channel] += [Float](repeating: 0, count: hop)
            for index in 0..<size { output[channel][index] += real[index] * window[index] / (1.5 * Float(size)) }
            if toSkip == 0 { ready[channel] += output[channel].prefix(hop) }
            output[channel].removeFirst(hop)
        }
        toSkip = max(toSkip - hop, 0)
        next += 1
        if next > Self.history {
            frames.removeFirst()
            next -= 1
        }
    }

    private static func smooth(_ values: [Float]) -> [Float] {
        values.indices.map { (values[max($0 - 1, 0)] + values[$0] + values[min($0 + 1, values.count - 1)]) / 3 }
    }
}

/// Transformada rápida de Fourier, con un tamaño que sea potencia de dos.
private struct Fourier {
    private let order: [Int]
    private let cosines: [Float]
    private let sines: [Float]

    init(size: Int) {
        let bits = size.trailingZeroBitCount
        order = (0..<size).map { index in (0..<bits).reduce(0) { $0 | ((index >> $1) & 1) << (bits - 1 - $1) } }
        cosines = (0..<size / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(size))) }
        sines = (0..<size / 2).map { Float(-sin(2 * Double.pi * Double($0) / Double(size))) }
    }

    func transform(_ real: inout [Float], _ imaginary: inout [Float]) {
        let size = order.count
        for index in 0..<size where index < order[index] {
            real.swapAt(index, order[index])
            imaginary.swapAt(index, order[index])
        }
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var half = 1
                while half < size {
                    let step = size / (2 * half)
                    for start in stride(from: 0, to: size, by: 2 * half) {
                        for index in 0..<half {
                            let (c, s) = (cosines[index * step], sines[index * step]), a = start + index, b = a + half
                            let x = real[b] * c - imaginary[b] * s, y = real[b] * s + imaginary[b] * c
                            (real[b], imaginary[b]) = (real[a] - x, imaginary[a] - y)
                            real[a] += x
                            imaginary[a] += y
                        }
                    }
                    half *= 2
                }
            }
        }
    }
}
