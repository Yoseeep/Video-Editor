import AVFoundation
import CoreImage
import SwiftUI
import TijeraCore
import TijeraMedia

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let caption: String?
    let style: CaptionStyle
    /// Sin esto, el subtítulo no se puede arrastrar.
    let onMove: ((CaptionStyle.Place) -> Void)?
    /// Si el color inteligente ha cambiado la letra, o `nil` si no se ve ninguna.
    let onLook: (Bool?) -> Void

    func makeNSView(context: Context) -> PlayerNSView { PlayerNSView(player: player) }
    func updateNSView(_ view: PlayerNSView, context: Context) {
        view.onMove = onMove
        view.onLook = onLook
        view.show(caption, style: style)
    }
}

/// El vídeo con el subtítulo encima, dibujado igual que al exportar.
final class PlayerNSView: NSView {
    private let playerLayer: AVPlayerLayer
    private let captionLayer = CALayer()
    private var observation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var caption: String?
    private var style = CaptionStyle()
    private var look: CaptionLook?
    private var lookChanged = 0.0
    private var seen: CVPixelBuffer?
    private var orientation = CGImagePropertyOrientation.up
    private var watch: Timer?
    var onLook: (Bool?) -> Void = { _ in }
    /// Mientras se arrastra: a qué distancia del centro se cogió y el estilo que se va viendo.
    private var drag: (grip: CGVector, style: CaptionStyle?)?
    var onMove: ((CaptionStyle.Place) -> Void)? {
        didSet { if (onMove == nil) != (oldValue == nil) { window?.invalidateCursorRects(for: self) } }
    }
    private var drawn: (caption: String?, style: CaptionStyle, look: CaptionLook?, area: CGRect, scale: CGFloat)?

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
        itemObservation = player.observe(\.currentItem, options: .initial) { [weak self] player, _ in
            Task { @MainActor in self?.readOrientation(of: player.currentItem) }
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

    func show(_ caption: String?, style: CaptionStyle) {
        // Con otros colores se decide de nuevo, sin apego a los de antes.
        if style != self.style { look = nil }
        self.caption = caption
        self.style = style
        watchVideo(style.adaptsColor && caption != nil)
        redraw()
    }

    /// Los colores del subtítulo que se ve.
    var shownLook: CaptionLook? { drawn?.look }

    // MARK: Color inteligente

    isolated deinit {
        watch?.invalidate()
    }

    private func watchVideo(_ isNeeded: Bool) {
        guard isNeeded != (watch != nil) else { return }
        watch?.invalidate()
        watch = nil
        seen = nil
        guard isNeeded else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.redraw() }
        }
        // También mientras se arrastra algo.
        RunLoop.main.add(timer, forMode: .common)
        watch = timer
    }

    /// Mira el fotograma que está en pantalla y decide con qué colores se lee el texto.
    private func updateLook(_ style: CaptionStyle, _ area: CGRect, isUrgent: Bool) {
        guard style.adaptsColor, let caption else {
            look = nil
            return report(nil)
        }
        let now = CACurrentMediaTime(), buffer = playerLayer.displayedPixelBuffer()
        guard isUrgent || (buffer !== seen && now - lookChanged >= CaptionLook.shortest) else { return }
        guard let buffer, let place = CaptionRenderer.area(of: caption, style: style, canvas: area.size) else { return }
        seen = buffer
        var image = CIImage(cvPixelBuffer: buffer)
        // El fotograma puede venir tal como se grabó, sin girar.
        let isSideways = orientation == .left || orientation == .right
        if !isSideways || (image.extent.width > image.extent.height) != (area.width > area.height) { image = image.oriented(orientation) }
        let new = style.look(over: Backdrop.colors(of: image, in: place), keeping: look)
        if new != look { lookChanged = now }
        look = new
        report(new.text != style.textColor)
    }

    private func report(_ acts: Bool?) {
        // Puede llegar en mitad de una actualización de SwiftUI, que no admite cambios.
        Task { onLook(acts) }
    }

    private func readOrientation(of item: AVPlayerItem?) {
        Task { [weak self] in
            let transform = try? await item?.asset.loadTracks(withMediaType: .video).first?.load(.preferredTransform)
            guard let self, self.playerLayer.player?.currentItem === item else { return }
            self.orientation = switch transform.map({ ($0.a.rounded(), $0.b.rounded()) }) {
            case (0, 1)?: .right
            case (0, -1)?: .left
            case (-1, 0)?: .down
            default: .up
            }
            self.seen = nil
        }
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
        let changesOnlyTheVideo = drawn.map { $0.caption == caption && $0.style == style && $0.area == area } ?? false
        updateLook(style, area, isUrgent: !changesOnlyTheVideo)
        if let drawn, drawn.caption == caption, drawn.style == style, drawn.look == look, drawn.area == area, drawn.scale == scale { return }
        drawn = (caption, style, look, area, scale)
        defer { window?.invalidateCursorRects(for: self) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let canvas = CGSize(width: area.width * scale, height: area.height * scale)
        guard let caption, let image = CaptionRenderer.draw(caption, style: style, canvas: canvas, look: look) else {
            captionLayer.contents = nil
            return
        }
        captionLayer.contents = image.image
        captionLayer.contentsScale = scale
        captionLayer.frame = CGRect(x: area.minX + image.frame.minX / scale, y: area.minY + image.frame.minY / scale,
                                    width: image.frame.width / scale, height: image.frame.height / scale)
    }
}
