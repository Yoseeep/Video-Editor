import Foundation

/// Transformada rápida de Fourier, con un tamaño que sea potencia de dos.
struct Fourier {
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
