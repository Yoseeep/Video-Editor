/// Relación entre los tiempos del vídeo original y los del resultado ya cortado.
public struct CutMap: Equatable, Sendable {
    public let duration: Double
    public let kept: [TimeRange]

    public init(duration: Double, cuts: [TimeRange]) {
        self.duration = duration
        var kept: [TimeRange] = []
        var position = 0.0
        for cut in cuts.sorted(by: { $0.start < $1.start }) {
            if cut.start > position { kept.append(TimeRange(start: position, end: min(cut.start, duration))) }
            position = max(position, cut.end)
        }
        if position < duration { kept.append(TimeRange(start: position, end: duration)) }
        self.kept = kept.filter { $0.duration > 0 }
    }

    public var outputDuration: Double { kept.reduce(0) { $0 + $1.duration } }

    /// Un tiempo dentro de un corte corresponde al punto de unión.
    public func toOutput(_ source: Double) -> Double {
        kept.reduce(0) { $0 + min(max(source - $1.start, 0), $1.duration) }
    }

    public func toSource(_ output: Double) -> Double {
        var remaining = max(output, 0)
        for range in kept {
            // En una unión exacta se elige el principio del tramo siguiente.
            if remaining < range.duration { return range.start + remaining }
            remaining -= range.duration
        }
        return kept.last?.end ?? 0
    }
}
