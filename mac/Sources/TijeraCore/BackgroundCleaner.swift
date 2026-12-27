import Foundation

/// Quita del fondo la voz que se le ha colado: el eco de la habitación y lo que el aislador no recoge.
///
/// Bajarla no basta, porque se sigue oyendo. Mientras alguien habla, o dura su eco, no se deja salir nada del fondo recibido:
/// en su lugar suena un ruido con el tono y el nivel que tiene la habitación cuando nadie habla. Solo se salvan los golpes
/// secos, como los de un teclado: sus agudos pasan tal cual, y sus graves se imitan, porque ahí es donde la voz se entendería.
public struct BackgroundCleaner {
    private static let size = 1024, hop = 256, bins = size / 2 + 1
    /// Tramas que hay que conocer por delante para decidir sobre una: así no se escapan los comienzos flojos de las palabras.
    private static let ahead = 16
    private static let history = 12
    /// Suma de los cuadrados de la ventana: la energía de cada frecuencia en un ruido de nivel 1.
    private static let noisePower = Float(size) * 0.375
    /// La voz por debajo de -65 dB no cuenta. En energía de una trama, sumando sus frecuencias.
    private static let faint = Float(pow(10, -6.5)) * noisePower * Float(size / 2)

    private struct Frame {
        /// El fondo de cada canal: partes real e imaginaria, y energía suavizada.
        var rest: [(real: [Float], imaginary: [Float], power: [Float])]
        /// El ruido que puede ocupar su sitio.
        var noise: [(real: [Float], imaginary: [Float])]
        /// Energía por bandas, con todos los canales. La última es la de los golpes.
        var voiceBands: [Float]
        var backgroundBands: [Float]
        var isVoiced: Bool
    }

    private let bands: [Range<Int>]
    /// Desde aquí se dejan pasar los golpes.
    private let treble: Int
    private let clarity: Range<Int>
    private let echoFade: Float
    private let hitFade: Float
    private let loudnessFade: Float
    private let fourier = Fourier(size: size)
    private let window: [Float]

    // Lo que ha entrado y aún no llena una trama, por canal.
    private var voiceInput: [[Float]]
    private var restInput: [[Float]]
    private var noiseInput: [[Float]]
    private var output: [[Float]]
    private var received = 0, delivered = 0, toSkip = size - hop
    /// Siempre el mismo ruido, para que separar dos veces dé lo mismo.
    private var seeds: [UInt64]

    private var frames: [Frame] = []
    /// Posición en `frames` de la próxima trama que hay que decidir.
    private var next = 0
    private var loudness: Float = 0
    private var echo: [Float]
    private var recentVoice: [Float]
    /// Cómo suena cada frecuencia de cada canal cuando nadie habla.
    private var quiet: [[Float]]
    private var knowsQuiet = false
    private var openFor: [Int]

    public init(channels: Int, sampleRate: Double = 48_000) {
        func bin(_ frequency: Double) -> Int { min(Int((frequency * Double(Self.size) / sampleRate).rounded(.up)), Self.bins) }
        let edges = [0, 300, 800, 1_600, 3_000, 5_000, 8_000].map(bin) + [Self.bins]
        bands = zip(edges, edges.dropFirst()).map { $0..<$1 } + [bin(3_000)..<bin(14_000)]
        treble = bin(4_000)
        clarity = bin(3_000)..<bin(8_000)
        let rate = sampleRate / Double(Self.hop)
        func fade(_ seconds: Double) -> Float { Float(pow(10, -6 / rate / seconds)) }
        // El eco se da por apagado, 60 dB menos, en 1,2 s.
        echoFade = fade(1.2)
        hitFade = fade(0.35)
        loudnessFade = fade(20)
        window = (0..<Self.size).map { 0.5 - 0.5 * cos(2 * .pi * Float($0) / Float(Self.size)) }
        let silence = [Float](repeating: 0, count: Self.size - Self.hop)
        voiceInput = Array(repeating: silence, count: channels)
        restInput = voiceInput
        noiseInput = voiceInput
        output = voiceInput
        seeds = (0..<channels).map { UInt64($0) + 1 }
        echo = Array(repeating: 0, count: bands.count - 1)
        recentVoice = Array(repeating: 0, count: bands.count)
        quiet = Array(repeating: [Float](repeating: 0, count: Self.bins), count: channels)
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
            for _ in voice[channel].indices { noiseInput[channel].append(Self.random(&seeds[channel])) }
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
            noiseInput[channel].removeFirst(start)
        }
        // Al terminar no debe salir más de lo que entró.
        let count = min(ready[0].count, received - delivered)
        delivered += count
        return ready.map { Array($0.prefix(count)) }
    }

    /// Un número al azar entre -√3 y √3: el ruido que forman tiene nivel 1.
    private static func random(_ seed: inout UInt64) -> Float {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return (Float(seed >> 40) / Float(1 << 23) - 1) * Float(3).squareRoot()
    }

    /// Las dos señales son reales: caben en una sola transformada, una en cada parte.
    private func spectra(_ first: [Float], _ second: [Float], at start: Int) -> (first: (real: [Float], imaginary: [Float]), second: (real: [Float], imaginary: [Float])) {
        let empty = [Float](repeating: 0, count: Self.size), half = [Float](repeating: 0, count: Self.bins)
        var real = empty, imaginary = empty, a = (real: half, imaginary: half), b = a
        for index in 0..<Self.size {
            real[index] = first[start + index] * window[index]
            imaginary[index] = second[start + index] * window[index]
        }
        fourier.transform(&real, &imaginary)
        for bin in 0..<Self.bins {
            let mirror = (Self.size - bin) % Self.size
            a.real[bin] = (real[bin] + real[mirror]) / 2
            a.imaginary[bin] = (imaginary[bin] - imaginary[mirror]) / 2
            b.real[bin] = (imaginary[bin] + imaginary[mirror]) / 2
            b.imaginary[bin] = (real[mirror] - real[bin]) / 2
        }
        return (a, b)
    }

    private mutating func analyze(at start: Int) {
        var voicePower = [Float](repeating: 0, count: Self.bins), restPower = voicePower
        var frame = Frame(rest: [], noise: [], voiceBands: [], backgroundBands: [], isVoiced: false)
        let silence = [Float](repeating: 0, count: start + Self.size)
        for channel in output.indices {
            let (voice, rest) = spectra(voiceInput[channel], restInput[channel], at: start)
            var power = [Float](repeating: 0, count: Self.bins)
            for bin in power.indices {
                power[bin] = rest.real[bin] * rest.real[bin] + rest.imaginary[bin] * rest.imaginary[bin]
                restPower[bin] += power[bin]
                voicePower[bin] += voice.real[bin] * voice.real[bin] + voice.imaginary[bin] * voice.imaginary[bin]
            }
            frame.rest.append((rest.real, rest.imaginary, Self.smooth(power)))
            frame.noise.append(spectra(noiseInput[channel], silence, at: start).first)
        }
        frame.voiceBands = bands.map { Self.sum(voicePower, $0) }
        frame.backgroundBands = bands.map { Self.sum(restPower, $0) }
        // Se compara con lo más fuerte que se ha dicho hace poco: 45 dB por debajo ya no es voz.
        let voice = voicePower.reduce(0, +)
        loudness = max(voice, loudness * loudnessFade)
        frame.isVoiced = voice > max(loudness * Float(pow(10, -4.5)), Self.faint)
        frames.append(frame)
    }

    /// Alguien habla, está a punto de hacerlo o aún se oye su eco. `powers` es la energía del fondo ahora mismo, por canal.
    private mutating func isSpeaking(_ powers: [[Float]]) -> Bool {
        var lasts = false
        for (band, range) in bands.dropLast().enumerated() {
            echo[band] = max(frames[next].voiceBands[band], echo[band] * echoFade)
            let leak = 10 * echo[band], usual = quiet.reduce(0) { $0 + Self.sum($1, range) }, power = powers.reduce(0) { $0 + Self.sum($1, range) }
            if leak > usual / 2, leak > power / 10, leak > Self.faint / 100 { lasts = true }
        }
        return lasts || frames[max(next - 8, 0)...min(next + Self.ahead, frames.count - 1)].contains(where: \.isVoiced)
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
            let usual = quiet.reduce(0) { $0 + Self.sum($1, bands[band]) }
            return power > (isAll ? 4 : 3) * previous && power > (isAll ? 3 : 5) * voice && power > 4 * usual
        }
        let hits = bands.indices.map(isHit)
        guard hits[bands.count - 1] else { return }
        for band in openFor.indices where hits[band] { openFor[band] = 8 }
    }

    private mutating func emit(into ready: inout [[Float]]) {
        let bins = Self.bins, size = Self.size, hop = Self.hop
        let around = max(next - 1, 0)...min(next + 1, frames.count - 1)
        let powers = output.indices.map { channel in
            (0..<bins).map { bin in around.reduce(Float(0)) { $0 + frames[$1].rest[channel].power[bin] } / Float(around.count) }
        }
        let isSpeaking = isSpeaking(powers)
        if !isSpeaking { learn(powers) }
        openForHits(at: min(next + 2, frames.count - 1))
        var open = [Float](repeating: 0, count: bins)
        for (band, range) in bands.dropLast().enumerated() where openFor[band] > 0 {
            for bin in range { open[bin] = min(1, Float(openFor[band]) / 3) }
            openFor[band] -= 1
        }
        for channel in output.indices {
            let rest = frames[next].rest[channel], noise = frames[next].noise[channel], power = powers[channel]
            // Los graves de un golpe, si son más fuertes que sus agudos, pueden ser voz.
            let limit = 2 * Self.sum(power, clarity) / Float(clarity.count)
            var real = [Float](repeating: 0, count: size), imaginary = real
            for bin in 0..<bins {
                var kept: Float = 1, added: Float = 0
                if isSpeaking {
                    kept = bin < treble ? 0 : open[bin]
                    let hit = bin < treble ? min(power[bin], limit) * open[bin] * open[bin] : 0
                    added = ((hit + quiet[channel][bin] * (1 - kept) * (1 - kept)) / Self.noisePower).squareRoot()
                }
                // La inversa sale de la directa con la parte imaginaria cambiada de signo.
                real[bin] = rest.real[bin] * kept + noise.real[bin] * added
                imaginary[bin] = -rest.imaginary[bin] * kept - noise.imaginary[bin] * added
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

    /// Aprende cómo suena la habitación. Subiendo y bajando poco a poco, los golpes sueltos no cuentan.
    private mutating func learn(_ powers: [[Float]]) {
        guard knowsQuiet else {
            quiet = powers
            knowsQuiet = true
            return
        }
        for channel in quiet.indices {
            for bin in 0..<Self.bins {
                let usual = quiet[channel][bin], power = powers[channel][bin]
                // Nunca a cero del todo: de ahí no podría volver a subir.
                quiet[channel][bin] = max(usual * (power > usual ? 1.0715 : 0.9333), 1e-10)
            }
        }
    }

    private static func sum(_ values: [Float], _ range: Range<Int>) -> Float { values[range].reduce(0, +) }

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
