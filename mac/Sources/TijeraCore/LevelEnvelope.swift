import Foundation

/// Volumen del audio en ventanas consecutivas de igual duración.
public struct LevelEnvelope: Sendable, Equatable {
    /// Nivel que representa la ausencia total de sonido.
    public static let minimumLevel: Float = -120

    public let windowDuration: Double
    /// Nivel RMS de cada ventana, en dBFS.
    public let levels: [Float]

    public init(windowDuration: Double, levels: [Float]) {
        self.windowDuration = windowDuration
        self.levels = levels
    }

    /// Cómo de alto se habla en un tramo, sin contar las pausas. `nil` si no suena nada.
    public func speechLevel(in range: TimeRange? = nil) -> Float? {
        let first = min(max(range.map { Int($0.start / windowDuration) } ?? 0, 0), levels.count)
        let last = min(max(range.map { Int(($0.end / windowDuration).rounded(.up)) } ?? levels.count, first), levels.count)
        guard let peak = levels[first..<last].max(), peak > -60 else { return nil }
        let loud = levels[first..<last].filter { $0 > peak - 20 }
        return 10 * log10(loud.reduce(0) { $0 + pow(10, $1 / 10) } / Float(loud.count))
    }

    /// En ese tramo solo hay ruido de fondo, comparado con lo alto que se habla en el resto.
    public func isQuiet(in range: TimeRange) -> Bool {
        guard let speech = speechLevel() else { return true }
        let first = min(max(Int(range.start / windowDuration), 0), levels.count)
        let last = min(max(Int((range.end / windowDuration).rounded(.up)), first), levels.count)
        return levels[first..<last].allSatisfy { $0 < speech - 20 }
    }

    /// En cada momento, lo que suene más fuerte de los dos.
    public func loudest(_ other: LevelEnvelope) -> LevelEnvelope {
        let (long, short) = levels.count >= other.levels.count ? (levels, other.levels) : (other.levels, levels)
        return LevelEnvelope(windowDuration: windowDuration, levels: long.enumerated().map { index, level in
            index < short.count ? max(level, short[index]) : level
        })
    }
}
