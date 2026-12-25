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
    public enum Part: Sendable { case start, end, whole }
    public func dragged(_ part: Part, by delta: Double, within limits: TimeRange) -> TimeRange { self }
}
