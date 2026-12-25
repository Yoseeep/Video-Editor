import AVFoundation
import SwiftUI
import TijeraCore
import TijeraMedia

struct PlayerView: NSViewRepresentable {
    let player: AVPlayer
    let caption: String?
    let style: CaptionStyle

    func makeNSView(context: Context) -> PlayerNSView { PlayerNSView(player: player) }
    func updateNSView(_ view: PlayerNSView, context: Context) { view.show(caption, style: style) }
}

/// El vídeo con el subtítulo encima, dibujado igual que al exportar.
final class PlayerNSView: NSView {
    private let playerLayer: AVPlayerLayer
    private let captionLayer = CALayer()
    private var observation: NSKeyValueObservation?
    private var caption: String?
    private var style = CaptionStyle()
    private var drawn: (caption: String?, style: CaptionStyle, area: CGRect, scale: CGFloat)?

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

    func show(_ caption: String?, style: CaptionStyle) {
        self.caption = caption
        self.style = style
        redraw()
    }

    private func redraw() {
        let area = videoRect, scale = window?.backingScaleFactor ?? 2
        if let drawn, drawn.caption == caption, drawn.style == style, drawn.area == area, drawn.scale == scale { return }
        drawn = (caption, style, area, scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let canvas = CGSize(width: area.width * scale, height: area.height * scale)
        guard let caption, let image = CaptionRenderer.draw(caption, style: style, canvas: canvas) else {
            captionLayer.contents = nil
            return
        }
        captionLayer.contents = image.image
        captionLayer.contentsScale = scale
        captionLayer.frame = CGRect(x: area.minX + image.frame.minX / scale, y: area.minY + image.frame.minY / scale,
                                    width: image.frame.width / scale, height: image.frame.height / scale)
    }
}
