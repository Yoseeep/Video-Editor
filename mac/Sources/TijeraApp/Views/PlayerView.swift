import AVFoundation
import SwiftUI
import TijeraCore
import TijeraMedia

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let caption: String?
    let style: CaptionStyle
    let samples: [VideoSample]
    /// Sin esto, el subtítulo no se puede arrastrar.
    let onMove: ((CaptionStyle.Place) -> Void)?

    func makeNSView(context: Context) -> PlayerNSView { PlayerNSView(player: player) }
    func updateNSView(_ view: PlayerNSView, context: Context) {
        view.onMove = onMove
        view.show(caption, style: style, over: samples)
    }
}

/// El vídeo con el subtítulo encima, dibujado igual que al exportar.
final class PlayerNSView: NSView {
    private let playerLayer: AVPlayerLayer
    private let captionLayer = CALayer()
    private var observation: NSKeyValueObservation?
    private var caption: String?
    private var style = CaptionStyle()
    private var samples: [VideoSample] = []
    /// Mientras se arrastra: a qué distancia del centro se cogió y el estilo que se va viendo.
    private var drag: (grip: CGVector, style: CaptionStyle?)?
    var onMove: ((CaptionStyle.Place) -> Void)? {
        didSet { if (onMove == nil) != (oldValue == nil) { window?.invalidateCursorRects(for: self) } }
    }
    private var drawn: (caption: String?, style: CaptionStyle, samples: [VideoSample], area: CGRect, scale: CGFloat)?

    var videoRect: CGRect { playerLayer.videoRect }
    var captionFrame: CGRect? { captionLayer.contents == nil ? nil : captionLayer.frame }

    init(player: AVPlayer) {
        playerLayer = AVPlayerLayer(player: player)
        super.init(frame: .zero)
        playerLayer.backgroundColor = .black
        playerLayer.addSublayer(captionLayer)
        layer = playerLayer
        wantsLayer = true
        // El hueco del vídeo se conoce cuando ya está cargado, y cambia con la ventana.
        observation = playerLayer.observe(\.videoRect) { [weak self] _, _ in
            Task { @MainActor in self?.redraw() }
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        redraw()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    func show(_ caption: String?, style: CaptionStyle, over samples: [VideoSample] = []) {
        self.samples = samples
        self.caption = caption
        self.style = style
        redraw()
    }

    // MARK: Arrastrar el subtítulo

    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        if onMove != nil, let captionFrame { addCursorRect(captionFrame, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard onMove != nil, let frame = captionFrame, frame.contains(point) else { return super.mouseDown(with: event) }
        drag = (CGVector(dx: point.x - frame.midX, dy: point.y - frame.midY), nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return super.mouseDragged(with: event) }
        let point = convert(event.locationInWindow, from: nil), area = videoRect
        guard area.width > 0, area.height > 0 else { return }
        var moved = style
        moved.move(to: CaptionStyle.Place(x: (point.x - drag.grip.dx - area.minX) / area.width, y: (point.y - drag.grip.dy - area.minY) / area.height))
        self.drag?.style = moved
        NSCursor.closedHand.set()
        redraw()
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag else { return super.mouseUp(with: event) }
        self.drag = nil
        guard let moved = drag.style, let place = moved.place, let onMove else { return redraw() }
        style = moved
        redraw()
        onMove(place)
    }

    private func redraw() {
        let style = drag?.style ?? style
        let area = videoRect, scale = window?.backingScaleFactor ?? 2
        if let drawn, drawn.caption == caption, drawn.style == style, drawn.samples == samples, drawn.area == area, drawn.scale == scale { return }
        drawn = (caption, style, samples, area, scale)
        defer { window?.invalidateCursorRects(for: self) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let canvas = CGSize(width: area.width * scale, height: area.height * scale)
        guard let caption, let image = CaptionRenderer.draw(caption, style: style, canvas: canvas, over: samples) else {
            captionLayer.contents = nil
            return
        }
        captionLayer.contents = image.image
        captionLayer.contentsScale = scale
        captionLayer.frame = CGRect(x: area.minX + image.frame.minX / scale, y: area.minY + image.frame.minY / scale,
                                    width: image.frame.width / scale, height: image.frame.height / scale)
    }
}
