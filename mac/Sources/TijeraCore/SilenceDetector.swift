public struct SilenceSettings: Codable, Equatable, Sendable {
    public var thresholdDB: Float
    public var minimumDuration = 0.5
    /// Tiempo que se conserva entre el sonido y el corte, para no comerse palabras.
    public var margin = 0.2

    public init(thresholdDB: Float) {
        self.thresholdDB = thresholdDB
    }
}

public enum SilenceDetector {
    /// Por debajo de este nivel hay silencio absoluto, sea cual sea la sensibilidad.
    private static let absoluteSilence: Float = -90

    /// Nivel situado entre el ruido de fondo y la voz de esta grabación.
    public static func suggestedThreshold(for envelope: LevelEnvelope) -> Float {
        let audible = envelope.levels.filter { $0 > absoluteSilence }.sorted()
        guard !audible.isEmpty else { return -40 }
        let floor = audible[audible.count / 10]
        let voice = audible[audible.count * 9 / 10]
        // Sin diferencia clara no hay pausas que buscar: el umbral queda por debajo del sonido.
        if voice - floor < 10 { return floor - 6 }
        return min(max(floor + 0.35 * (voice - floor), -60), -20)
    }

    public static func detect(in envelope: LevelEnvelope, settings: SilenceSettings) -> [TimeRange] {
        let levels = envelope.levels
        let window = envelope.windowDuration
        var silences: [TimeRange] = []
        var index = 0
        while index < levels.count {
            guard isSilent(levels[index], settings) else { index += 1; continue }
            let first = index
            while index < levels.count, isSilent(levels[index], settings) { index += 1 }
            // La tolerancia evita perder por redondeo una pausa de duración exacta.
            guard Double(index - first) * window >= settings.minimumDuration - window / 2 else { continue }
            let start = Double(first) * window + (first == 0 ? 0 : settings.margin)
            let end = Double(index) * window - (index == levels.count ? 0 : settings.margin)
            if end - start >= window { silences.append(TimeRange(start: start, end: end)) }
        }
        return silences
    }

    private static func isSilent(_ level: Float, _ settings: SilenceSettings) -> Bool {
        level < settings.thresholdDB || level <= absoluteSilence
    }
}
