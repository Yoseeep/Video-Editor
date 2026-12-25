/// Un tramo de tiempo del vídeo original, en segundos.
public struct TimeRange: Codable, Hashable, Sendable {
    public var start, end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }

    public var duration: Double { end - start }

    public func overlaps(_ other: TimeRange) -> Bool {
        start < other.end && other.start < end
    }

    func clamped(to limits: TimeRange) -> TimeRange? {
        let result = TimeRange(start: max(start, limits.start), end: min(end, limits.end))
        return result.start < result.end ? result : nil
    }
}

extension TimeRange {
    /// Por dónde se agarra un tramo al arrastrarlo.
    public enum Part: Sendable { case start, end, whole }

    /// El tramo después de arrastrarlo. No sale de `limits`, y sus bordes no se cruzan.
    public func dragged(_ part: Part, by delta: Double, within limits: TimeRange) -> TimeRange {
        let shortest = 0.05
        switch part {
        case .start:
            return TimeRange(start: min(max(start + delta, limits.start), end - shortest), end: end)
        case .end:
            return TimeRange(start: start, end: max(min(end + delta, limits.end), start + shortest))
        case .whole:
            // Se coloca desde el borde que topa, para conservar la duración exacta.
            if start + delta <= limits.start { return TimeRange(start: limits.start, end: limits.start + duration) }
            if end + delta >= limits.end { return TimeRange(start: limits.end - duration, end: limits.end) }
            return TimeRange(start: start + delta, end: end + delta)
        }
    }
}
