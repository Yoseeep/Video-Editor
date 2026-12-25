import Foundation

public enum Decision: String, Codable, Sendable { case pending, cut, keep }

public struct Segment: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var range: TimeRange
    public var decision: Decision
    public var isManual: Bool
    public var isAdjusted: Bool

    init(range: TimeRange, decision: Decision = .pending, isManual: Bool = false) {
        id = UUID()
        self.range = range
        self.decision = decision
        self.isManual = isManual
        isAdjusted = false
    }

    /// Lo que el usuario ha tocado no se sustituye al volver a detectar.
    var isUserOwned: Bool { decision != .pending || isManual || isAdjusted }
}

/// Los tramos de un vídeo y lo que el usuario ha decidido sobre ellos.
public struct ReviewState: Codable, Equatable, Sendable {
    public let duration: Double
    /// Ordenados y sin solaparse.
    public private(set) var segments: [Segment] = []

    public init(duration: Double) {
        self.duration = duration
    }

    public var cuts: [TimeRange] { segments.filter { $0.decision == .cut }.map(\.range) }
    public var pendingCount: Int { segments.count { $0.decision == .pending } }
    private var limits: TimeRange { TimeRange(start: 0, end: duration) }

    public mutating func replaceDetected(_ ranges: [TimeRange]) {
        let owned = segments.filter(\.isUserOwned)
        let new = ranges.compactMap { $0.clamped(to: limits) }
            .filter { range in !owned.contains { $0.range.overlaps(range) } }
            // Un pendiente que no cambia conserva su identidad, y con ella la selección.
            .map { range in segments.first { !$0.isUserOwned && $0.range == range } ?? Segment(range: range) }
        setSegments(owned + new)
    }

    public mutating func decide(_ id: UUID, _ decision: Decision) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        segments[index].decision = decision
    }

    public mutating func cutAllPending() {
        for index in segments.indices where segments[index].decision == .pending {
            segments[index].decision = .cut
        }
    }

    /// Añade un corte aprobado. Absorbe los pendientes y cortes que toca, y recorta los tramos en «dejar».
    public mutating func addManualCut(_ range: TimeRange) {
        guard var cut = range.clamped(to: limits) else { return }
        var result: [Segment] = []
        for segment in segments {
            guard segment.range.overlaps(range) else { result.append(segment); continue }
            if segment.decision == .keep {
                result += segment.removing(range)
            } else {
                cut.start = min(cut.start, segment.range.start)
                cut.end = max(cut.end, segment.range.end)
            }
        }
        setSegments(result + [Segment(range: cut, decision: .cut, isManual: true)])
    }

    /// Cambia los bordes sin salir del vídeo ni pisar los tramos vecinos.
    public mutating func setRange(_ id: UUID, _ range: TimeRange) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        let room = TimeRange(start: index > 0 ? segments[index - 1].range.end : 0,
                             end: index + 1 < segments.count ? segments[index + 1].range.start : duration)
        guard let new = range.clamped(to: room), new != segments[index].range else { return }
        segments[index].range = new
        segments[index].isAdjusted = true
    }

    public mutating func remove(_ id: UUID) {
        segments.removeAll { $0.id == id }
    }

    private mutating func setSegments(_ new: [Segment]) {
        segments = new.sorted { $0.range.start < $1.range.start }
    }
}

private extension Segment {
    /// Lo que queda del tramo a cada lado de `range`.
    func removing(_ range: TimeRange) -> [Segment] {
        var pieces: [Segment] = []
        if self.range.start < range.start {
            var left = self
            left.range.end = range.start
            pieces.append(left)
        }
        if range.end < self.range.end {
            var right = pieces.isEmpty ? self : Segment(range: self.range, decision: decision, isManual: isManual)
            right.range.start = range.end
            pieces.append(right)
        }
        return pieces
    }
}
