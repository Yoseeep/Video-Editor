import Foundation

/// Sonidos que se parecen a los de un vídeo de verdad.
enum Scenes {
    /// Un arpegio que suena como un piano, durante lo mismo que `count` muestras.
    static func song(_ count: Int) -> [Float] {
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
}

/// `furnished` tiene un eco corto y difuso, como un cuarto con muebles. `echoing`, rebotes sueltos y fuertes, como un garaje vacío.
enum Room {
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
