import SwiftUI
import TijeraCore

struct TimelineView: NSViewRepresentable {
    let model: EditorModel
    @Binding var geometry: TimelineGeometry?

    func makeNSView(context: Context) -> TimelineNSView {
        let view = TimelineNSView()
        view.onGeometry = { new in Task { @MainActor in geometry = new } }
        return view
    }

    func updateNSView(_ view: TimelineNSView, context: Context) {
        view.model = model
        if let geometry { view.adopt(geometry) }
        view.update(segments: model.review.segments, selection: model.selection, marked: model.markedRange,
                    envelope: model.envelope, duration: model.review.duration, position: model.position)
    }
}

/// Forma de onda con los tramos encima. Se dibuja a mano para que sea fluida con vídeos largos.
final class TimelineNSView: NSView {
    weak var model: EditorModel?
    var onGeometry: ((TimelineGeometry) -> Void)?
    private(set) var geometry = TimelineGeometry(duration: 0, width: 1, zoom: 1, offset: 0)
    private var segments: [Segment] = [], selection: UUID?, marked: TimeRange?, envelope: LevelEnvelope?
    private var position = 0.0
    private var drag: Drag?
    /// Va en su propia vista para no volver a dibujar la onda 30 veces por segundo.
    let playhead = Playhead()

    private enum Drag {
        case start(UUID, TimeRange), end(UUID, TimeRange), mark(Double)
    }

    private let labelHeight = 22.0

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(playhead)
    }

    required init?(coder: NSCoder) { fatalError("no se usa") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func adopt(_ new: TimelineGeometry) {
        guard new.zoom != geometry.zoom || new.offset != geometry.offset else { return }
        geometry = TimelineGeometry(duration: geometry.duration, width: bounds.width, zoom: new.zoom, offset: new.offset)
        refresh()
    }

    func update(segments: [Segment], selection: UUID?, marked: TimeRange?, envelope: LevelEnvelope?, duration: Double, position: Double, skipsCuts: Bool = false) {
        self.position = position
        defer { placePlayhead() }
        let isSame = segments == self.segments && selection == self.selection && marked == self.marked && envelope == self.envelope
            && duration == geometry.duration && bounds.width == geometry.width
        guard !isSame else { return }
        if selection != self.selection, let segment = segments.first(where: { $0.id == selection }) {
            setGeometry(geometry.revealing(segment.range.start))
        }
        if case .none = drag { self.segments = segments; self.marked = marked }
        self.selection = selection
        self.envelope = envelope
        if duration != geometry.duration || bounds.width != geometry.width {
            setGeometry(TimelineGeometry(duration: duration, width: bounds.width, zoom: geometry.zoom, offset: geometry.offset))
        }
        refresh()
    }

    private func refresh() {
        needsDisplay = true
        placePlayhead()
        updateAccessibility()
    }

    private func placePlayhead() {
        playhead.frame = NSRect(x: geometry.x(for: position) - 0.75, y: 0, width: 1.5, height: bounds.height)
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        geometry = TimelineGeometry(duration: geometry.duration, width: size.width, zoom: geometry.zoom, offset: geometry.offset)
        refresh()
    }

    private func setGeometry(_ new: TimelineGeometry) {
        guard new != geometry else { return }
        geometry = new
        onGeometry?(new)
        refresh()
    }

    // MARK: Dibujo

    static func color(_ decision: Decision) -> NSColor {
        switch decision {
        case .pending: .systemOrange
        case .cut: .systemRed
        case .keep: .systemGreen
        }
    }

    static func symbol(_ decision: Decision) -> String {
        switch decision {
        case .pending: "?"
        case .cut: "✂"
        case .keep: "✓"
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        guard geometry.duration > 0 else { return }
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).addClip()
        drawWave()
        for (index, segment) in segments.enumerated() { draw(segment, number: index + 1) }
        if let marked { fill(marked, .controlAccentColor, alpha: 0.3) }
    }

    private func drawWave() {
        guard let envelope, !envelope.levels.isEmpty else { return }
        let area = NSRect(x: 0, y: labelHeight, width: bounds.width, height: bounds.height - labelHeight)
        let path = NSBezierPath()
        for column in 0..<Int(bounds.width) {
            let first = Int(geometry.time(at: Double(column)) / envelope.windowDuration)
            let last = max(first + 1, Int(geometry.time(at: Double(column + 1)) / envelope.windowDuration))
            guard first < envelope.levels.count else { break }
            // Con mucho vídeo a la vista basta una muestra de cada columna para no frenar el dibujo.
            let end = min(last, envelope.levels.count), step = max(1, (end - first) / 60)
            var peak = LevelEnvelope.minimumLevel
            for index in stride(from: first, to: end, by: step) { peak = max(peak, envelope.levels[index]) }
            let height = max(1, Double(max(0, (peak + 60) / 60)) * (area.height - 8))
            path.appendRect(NSRect(x: Double(column), y: area.midY - height / 2, width: 1, height: height))
        }
        NSColor.secondaryLabelColor.setFill()
        path.fill()
    }

    private func fill(_ range: TimeRange, _ color: NSColor, alpha: Double) {
        let x = geometry.x(for: range.start), width = max(geometry.x(for: range.end) - x, 2)
        color.withAlphaComponent(alpha).setFill()
        NSRect(x: x, y: 0, width: width, height: bounds.height).fill(using: .sourceOver)
    }

    private func draw(_ segment: Segment, number: Int) {
        let color = Self.color(segment.decision), selected = segment.id == selection
        fill(segment.range, color, alpha: selected ? 0.4 : 0.22)
        let x = geometry.x(for: segment.range.start), width = max(geometry.x(for: segment.range.end) - x, 2)
        guard x < bounds.width, x + width > 0 else { return }
        if selected {
            color.setStroke()
            let border = NSBezierPath(rect: NSRect(x: x, y: 1, width: width, height: bounds.height - 2))
            border.lineWidth = 2
            border.stroke()
        }
        let font = NSFont.systemFont(ofSize: 12, weight: selected ? .bold : .medium)
        for text in ["\(number) \(Self.symbol(segment.decision))", Self.symbol(segment.decision)] {
            let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
            let size = label.size()
            guard size.width + 4 <= width else { continue }
            label.draw(at: NSPoint(x: x + (width - size.width) / 2, y: (labelHeight - size.height) / 2))
            break
        }
    }

    // MARK: Ratón

    override func mouseDown(with event: NSEvent) {
        let x = convert(event.locationInWindow, from: nil).x, time = geometry.time(at: x)
        if let current = segments.first(where: { $0.id == selection }) {
            if abs(x - geometry.x(for: current.range.start)) < 6 { drag = .start(current.id, current.range); return }
            if abs(x - geometry.x(for: current.range.end)) < 6 { drag = .end(current.id, current.range); return }
        }
        if let hit = segments.first(where: { $0.range.start <= time && time <= $0.range.end }) {
            model?.markedRange = nil
            model?.select(hit)
        } else {
            drag = .mark(time)
            model?.markedRange = nil
            model?.seek(to: time)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let time = geometry.time(at: convert(event.locationInWindow, from: nil).x)
        switch drag {
        case .start(let id, let range): preview(id, TimeRange(start: min(time, range.end - 0.05), end: range.end))
        case .end(let id, let range): preview(id, TimeRange(start: range.start, end: max(time, range.start + 0.05)))
        case .mark(let from) where abs(geometry.x(for: time) - geometry.x(for: from)) > 3:
            marked = TimeRange(start: min(from, time), end: max(from, time))
        default: break
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let finished = drag
        drag = nil
        switch finished {
        case .start(let id, let original), .end(let id, let original):
            if let range = segments.first(where: { $0.id == id })?.range, range != original { model?.setRange(id, range) }
        case .mark: model?.markedRange = marked
        case nil: break
        }
    }

    private func preview(_ id: UUID, _ range: TimeRange) {
        guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
        let before = index > 0 ? segments[index - 1].range.end : 0
        let after = index + 1 < segments.count ? segments[index + 1].range.start : geometry.duration
        segments[index].range = TimeRange(start: max(range.start, before), end: min(range.end, after))
    }

    override func magnify(with event: NSEvent) {
        setGeometry(geometry.zoomed(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil).x))
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        setGeometry(geometry.scrolled(by: -delta))
    }

    override func resetCursorRects() {
        guard let current = segments.first(where: { $0.id == selection }) else { return }
        for time in [current.range.start, current.range.end] {
            addCursorRect(NSRect(x: geometry.x(for: time) - 6, y: 0, width: 12, height: bounds.height), cursor: .resizeLeftRight)
        }
    }

    // MARK: VoiceOver

    private func updateAccessibility() {
        window?.invalidateCursorRects(for: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(L("timeline.label"))
        setAccessibilityChildren(segments.map { segment in
            let element = SegmentElement()
            element.action = { [weak self] in self?.model?.select(segment) }
            element.setAccessibilityRole(.button)
            element.setAccessibilityParent(self)
            element.setAccessibilityLabel(L("timeline.segment", L("decision.\(segment.decision.rawValue)"), formatTime(segment.range.start),
                                            formatTime(segment.range.end), segment.range.duration.formatted(.number.precision(.fractionLength(1)))))
            element.setAccessibilityFrameInParentSpace(NSRect(x: geometry.x(for: segment.range.start), y: 0,
                width: geometry.x(for: segment.range.end) - geometry.x(for: segment.range.start), height: bounds.height))
            return element
        })
    }
}

/// La línea que marca por dónde va la reproducción.
final class Playhead: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.labelColor.setFill()
        bounds.fill()
    }
}

private final class SegmentElement: NSAccessibilityElement {
    var action: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { action?(); return true }
}
