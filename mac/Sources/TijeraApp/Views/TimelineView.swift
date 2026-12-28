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
                    envelope: model.envelope, duration: model.review.duration, position: model.position,
                    skipsCuts: !model.showsOriginal, lanes: lanes, active: model.currentTrack?.id)
    }
}

private extension TimelineView {
    /// Con una sola pista sin tocar no hace falta separar nada.
    var lanes: [TimelineNSView.Lane] {
        guard model.showsTracks || model.visibleTracks.contains(where: { !$0.erased.isEmpty || !$0.takes.isEmpty }) else { return [] }
        return model.visibleTracks.map { track in
            TimelineNSView.Lane(id: track.id, envelope: model.showsTracks ? model.envelope(of: track.id) : model.envelope, limits: track.limits,
                                erased: track.erased, takes: track.takes.map(\.range), volume: track.isMuted ? 0 : track.volume,
                                isDimmed: track.isMuted && model.solo != track.id || model.solo.map { $0 != track.id } ?? false)
        }
    }
}

/// Forma de onda con los tramos encima. Se dibuja a mano para que sea fluida con vídeos largos.
final class TimelineNSView: NSView {
    weak var model: EditorModel?
    var onGeometry: ((TimelineGeometry) -> Void)?
    private(set) var geometry = TimelineGeometry(duration: 0, width: 1, zoom: 1, offset: 0)
    private var segments: [Segment] = [], selection: UUID?, marked: TimeRange?, envelope: LevelEnvelope?
    private var lastAdopted: TimelineGeometry?
    private var sent: [TimelineGeometry] = []
    private var position = 0.0
    private var skipsCuts = false
    private var drag: Drag?
    /// Va en su propia vista para no volver a dibujar la onda 30 veces por segundo.
    let playhead = Playhead()

    /// Una pista de sonido, dibujada en su propia franja.
    struct Lane: Equatable {
        let id: TrackSource
        var envelope: LevelEnvelope?
        /// Los ratos en los que suena, si es la pista de una persona.
        var limits: [TimeRange]?
        var erased: [TimeRange] = []
        var takes: [TimeRange] = []
        var volume = 1.0
        var isDimmed = false
    }
    private var lanes: [Lane] = [], active: TrackSource?

    private enum Target: Equatable { case segment(UUID), marked }
    private enum Drag {
        /// `from` es el instante donde se pulsó.
        case move(Target, TimeRange.Part, original: TimeRange, from: Double)
        case mark(from: Double)
    }

    static let labelHeight = 22.0, laneHeight = 56.0
    static func height(lanes: Int) -> Double { labelHeight + Double(lanes) * laneHeight }
    private var labelHeight: Double { Self.labelHeight }

    override init(frame: NSRect) {
        super.init(frame: frame)
        addSubview(playhead)
    }

    required init?(coder: NSCoder) { fatalError("no se usa") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Posición que manda la ventana. Las que vienen de un gesto de esta vista llegan tarde y no deben deshacer los siguientes.
    func adopt(_ new: TimelineGeometry) {
        guard new != lastAdopted else { return }
        lastAdopted = new
        if let index = sent.firstIndex(of: new) {
            sent.removeFirst(index + 1)
            return
        }
        sent = []
        guard new.zoom != geometry.zoom || new.offset != geometry.offset else { return }
        geometry = TimelineGeometry(duration: geometry.duration, width: bounds.width, zoom: new.zoom, offset: new.offset)
        refresh()
    }

    func update(segments: [Segment], selection: UUID?, marked: TimeRange?, envelope: LevelEnvelope?, duration: Double, position: Double, skipsCuts: Bool,
                lanes: [Lane] = [], active: TrackSource? = nil) {
        self.position = position
        defer { placePlayhead() }
        let isSame = segments == self.segments && selection == self.selection && marked == self.marked && envelope == self.envelope
            && duration == geometry.duration && bounds.width == geometry.width && skipsCuts == self.skipsCuts
            && lanes == self.lanes && active == self.active
        guard !isSame else { return }
        if selection != self.selection, let segment = segments.first(where: { $0.id == selection }) {
            setGeometry(geometry.revealing(segment.range.start))
        }
        if case .none = drag { self.segments = segments; self.marked = marked }
        self.selection = selection
        self.skipsCuts = skipsCuts
        self.envelope = envelope
        self.lanes = lanes
        self.active = active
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
        sent.append(new)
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
        if let marked {
            // Lo marcado vale para la pista elegida o, al cortar, para todo.
            fill(marked, .controlAccentColor, alpha: lanes.count > 1 ? 0.12 : 0.3)
            if lanes.count > 1, let index = lanes.firstIndex(where: { $0.id == active }) { fill(marked, .controlAccentColor, alpha: 0.3, in: area(of: index)) }
            drawHandles(marked, .controlAccentColor)
        }
    }

    private func area(of index: Int) -> NSRect {
        let height = (bounds.height - labelHeight) / Double(max(lanes.count, 1))
        return NSRect(x: 0, y: labelHeight + Double(index) * height, width: bounds.width, height: height)
    }

    private func drawWave() {
        guard !lanes.isEmpty else { return drawWave(envelope, in: area(of: 0), volume: 1, color: .secondaryLabelColor) }
        for (index, lane) in lanes.enumerated() {
            let area = area(of: index)
            if lanes.count > 1, lane.id == active {
                NSColor.controlAccentColor.withAlphaComponent(0.08).setFill()
                area.fill(using: .sourceOver)
            }
            NSGraphicsContext.saveGraphicsState()
            if let limits = lane.limits {
                let shown = NSBezierPath()
                for range in limits { shown.appendRect(NSRect(x: geometry.x(for: range.start), y: area.minY, width: geometry.x(for: range.end) - geometry.x(for: range.start), height: area.height)) }
                shown.addClip()
            }
            drawWave(lane.envelope, in: area, volume: lane.volume, color: lane.isDimmed ? .quaternaryLabelColor : .secondaryLabelColor)
            NSGraphicsContext.restoreGraphicsState()
            for range in lane.erased { drawPatch(range, L("timeline.erased"), .systemGray, in: area) }
            for range in lane.takes { drawPatch(range, L("timeline.take"), .systemPurple, in: area) }
            if index > 0 {
                NSColor.separatorColor.setFill()
                NSRect(x: 0, y: area.minY, width: area.width, height: 1).fill()
            }
        }
    }

    /// Tapa la onda donde ya no suena.
    private func drawPatch(_ range: TimeRange, _ text: String, _ color: NSColor, in area: NSRect) {
        let x = geometry.x(for: range.start), width = max(geometry.x(for: range.end) - x, 2)
        guard x < bounds.width, x + width > 0 else { return }
        let patch = NSRect(x: x, y: area.minY + 3, width: width, height: area.height - 6)
        let path = NSBezierPath(roundedRect: patch, xRadius: 4, yRadius: 4)
        NSColor.textBackgroundColor.setFill()
        path.fill()
        color.withAlphaComponent(0.25).setFill()
        path.fill()
        let label = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.labelColor])
        let size = label.size()
        if size.width + 6 <= width { label.draw(at: NSPoint(x: x + (width - size.width) / 2, y: patch.midY - size.height / 2)) }
    }

    private func drawWave(_ envelope: LevelEnvelope?, in area: NSRect, volume: Double, color: NSColor) {
        guard let envelope, !envelope.levels.isEmpty else { return }
        let gain = Float(20 * log10(max(volume, 0.001)))
        let path = NSBezierPath()
        for column in 0..<Int(bounds.width) {
            let first = Int(geometry.time(at: Double(column)) / envelope.windowDuration)
            let last = max(first + 1, Int(geometry.time(at: Double(column + 1)) / envelope.windowDuration))
            guard first < envelope.levels.count else { break }
            // Con mucho vídeo a la vista basta una muestra de cada columna para no frenar el dibujo.
            let end = min(last, envelope.levels.count), step = max(1, (end - first) / 60)
            var peak = LevelEnvelope.minimumLevel
            for index in stride(from: first, to: end, by: step) { peak = max(peak, envelope.levels[index]) }
            let height = max(1, Double(min(max(0, (peak + gain + 60) / 60), 1)) * (area.height - 8))
            path.appendRect(NSRect(x: Double(column), y: area.midY - height / 2, width: 1, height: height))
        }
        color.setFill()
        path.fill()
    }

    private func fill(_ range: TimeRange, _ color: NSColor, alpha: Double, in area: NSRect? = nil) {
        let x = geometry.x(for: range.start), width = max(geometry.x(for: range.end) - x, 2)
        color.withAlphaComponent(alpha).setFill()
        NSRect(x: x, y: area?.minY ?? 0, width: width, height: area?.height ?? bounds.height).fill(using: .sourceOver)
    }

    /// Con los cortes puestos, lo recortado se ve tachado porque la reproducción se lo salta.
    private func drawSkipped(_ range: TimeRange) {
        let x = geometry.x(for: range.start), width = max(geometry.x(for: range.end) - x, 2)
        let area = NSRect(x: x, y: labelHeight, width: width, height: bounds.height - labelHeight)
        guard x < bounds.width, x + width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        area.clip()
        NSColor.textBackgroundColor.setFill()
        area.fill()
        let stripes = NSBezierPath()
        for start in stride(from: max(x, 0) - bounds.height, to: min(x + width, bounds.width), by: 7) {
            stripes.move(to: NSPoint(x: start, y: bounds.height))
            stripes.line(to: NSPoint(x: start + bounds.height, y: 0))
        }
        NSColor.systemRed.withAlphaComponent(0.55).setStroke()
        stripes.stroke()
    }

    /// Tiradores en los bordes, para que se vea que se pueden arrastrar.
    private func drawHandles(_ range: TimeRange, _ color: NSColor) {
        for time in [range.start, range.end] {
            let handle = NSBezierPath(roundedRect: NSRect(x: geometry.x(for: time) - 3, y: bounds.midY - 13, width: 6, height: 26), xRadius: 3, yRadius: 3)
            color.setFill()
            handle.fill()
            NSColor.white.setStroke()
            handle.stroke()
        }
    }

    private func draw(_ segment: Segment, number: Int) {
        let color = Self.color(segment.decision), selected = segment.id == selection
        if skipsCuts, segment.decision == .cut { drawSkipped(segment.range) }
        fill(segment.range, color, alpha: selected ? 0.4 : 0.22)
        let x = geometry.x(for: segment.range.start), width = max(geometry.x(for: segment.range.end) - x, 2)
        guard x < bounds.width, x + width > 0 else { return }
        if selected {
            color.setStroke()
            let border = NSBezierPath(rect: NSRect(x: x, y: 1, width: width, height: bounds.height - 2))
            border.lineWidth = 2
            border.stroke()
            drawHandles(segment.range, color)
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

    /// Lo que se puede mover y estirar: el tramo marcado o el silencio elegido.
    private var adjustable: (target: Target, range: TimeRange)? {
        if let marked { return (.marked, marked) }
        return segments.first { $0.id == selection }.map { (.segment($0.id), $0.range) }
    }

    override func mouseDown(with event: NSEvent) {
        // Con una toma a medias, un clic suelto no debe cambiar nada, y menos descartarla.
        guard model?.takePhase.isBusy != true else { return }
        let point = convert(event.locationInWindow, from: nil), x = point.x, time = geometry.time(at: x)
        if lanes.count > 1, let index = lanes.indices.first(where: { area(of: $0).contains(point) }) { model?.activeTrack = lanes[index].id }
        if let (target, range) = adjustable, let part = geometry.part(of: range, at: x) {
            drag = .move(target, part, original: range, from: time)
        } else if let hit = segments.first(where: { $0.range.start <= time && time <= $0.range.end }) {
            model?.select(hit)
            // Así se puede elegir y mover en un solo gesto.
            drag = .move(.segment(hit.id), .whole, original: hit.range, from: time)
        } else {
            // Pulsar fuera deselecciona; arrastrar marca un tramo nuevo.
            model?.perform(.deselect)
            model?.seek(to: time)
            drag = .mark(from: time)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let time = geometry.time(at: convert(event.locationInWindow, from: nil).x)
        switch drag {
        case .move(let target, let part, let original, let from):
            // Un temblor al pulsar no mueve nada.
            guard abs(geometry.x(for: time) - geometry.x(for: from)) > 3 || range(of: target) != original else { return }
            let new = original.dragged(part, by: time - from, within: limits(of: target))
            switch target {
            case .marked: setMarked(new)
            case .segment(let id): if let index = segments.firstIndex(where: { $0.id == id }) { segments[index].range = new }
            }
        case .mark(let from):
            guard abs(geometry.x(for: time) - geometry.x(for: from)) > 3 || marked != nil else { return }
            setMarked(TimeRange(start: min(from, time), end: max(from, time)))
        case nil: return
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let finished = drag
        drag = nil
        if case .move(let target, _, let original, let from) = finished {
            if case .segment(let id) = target, let range = segments.first(where: { $0.id == id })?.range, range != original {
                model?.setRange(id, range)
            } else if case .marked = target, marked == original {
                model?.seek(to: from)
            }
        }
        refresh()
    }

    private func range(of target: Target) -> TimeRange? {
        switch target {
        case .marked: marked
        case .segment(let id): segments.first { $0.id == id }?.range
        }
    }

    private func setMarked(_ range: TimeRange) {
        guard range.duration > 0, model?.takePhase.isBusy != true else { return }
        marked = range
        model?.markedRange = range
    }

    /// Un silencio no puede pisar a sus vecinos. Un tramo marcado puede ir por todo el vídeo.
    private func limits(of target: Target) -> TimeRange {
        var limits = TimeRange(start: 0, end: geometry.duration)
        if case .segment(let id) = target, let index = segments.firstIndex(where: { $0.id == id }) {
            if index > 0 { limits.start = segments[index - 1].range.end }
            if index + 1 < segments.count { limits.end = segments[index + 1].range.start }
        }
        return limits
    }

    override func magnify(with event: NSEvent) {
        setGeometry(geometry.zoomed(by: 1 + event.magnification, around: convert(event.locationInWindow, from: nil).x))
    }

    override func scrollWheel(with event: NSEvent) {
        // Si no caben todas las pistas, en vertical se recorren.
        if lanes.count > 3, abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) { return super.scrollWheel(with: event) }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) ? event.scrollingDeltaX : event.scrollingDeltaY
        setGeometry(geometry.scrolled(by: -delta))
    }

    override func resetCursorRects() {
        guard let range = adjustable?.range else { return }
        let start = geometry.x(for: range.start), end = geometry.x(for: range.end)
        addCursor(.openHand, from: start, to: end)
        for x in [start, end] { addCursor(.resizeLeftRight, from: x - 6, to: x + 6) }
    }

    /// Al ampliar, el tramo puede quedar fuera de la vista. macOS cierra la app si recibe una zona que no existe.
    private func addCursor(_ cursor: NSCursor, from start: Double, to end: Double) {
        let area = NSRect(x: start, y: 0, width: end - start, height: bounds.height).intersection(bounds)
        if !area.isEmpty { addCursorRect(area, cursor: cursor) }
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
