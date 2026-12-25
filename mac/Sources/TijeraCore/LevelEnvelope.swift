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
}
