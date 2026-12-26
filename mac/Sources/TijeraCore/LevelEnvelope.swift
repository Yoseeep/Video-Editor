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

    /// En cada momento, lo que suene más fuerte de los dos.
    public func loudest(_ other: LevelEnvelope) -> LevelEnvelope {
        let (long, short) = levels.count >= other.levels.count ? (levels, other.levels) : (other.levels, levels)
        return LevelEnvelope(windowDuration: windowDuration, levels: long.enumerated().map { index, level in
            index < short.count ? max(level, short[index]) : level
        })
    }
}
