import CoreGraphics
import CoreText
import Foundation
import TijeraCore

/// Un subtítulo ya dibujado y su sitio en la imagen, con el origen abajo a la izquierda.
public struct CaptionImage: @unchecked Sendable {
    public let image: CGImage
    public let frame: CGRect
}

/// Dibuja los subtítulos. La vista previa y la exportación usan el mismo dibujo.
public enum CaptionRenderer {
    /// En vertical caben menos letras por línea.
    public static func lineLength(for canvas: CGSize) -> Int { canvas.width > canvas.height ? 42 : 24 }

    /// Dónde queda, de 0 a 1 en la imagen y con el origen abajo a la izquierda.
    public static func area(of text: String, style: CaptionStyle, canvas: CGSize) -> CGRect? {
        layout(text, style, canvas).map {
            CGRect(x: $0.frame.minX / canvas.width, y: $0.frame.minY / canvas.height, width: $0.frame.width / canvas.width, height: $0.frame.height / canvas.height)
        }
    }

    /// Sin `look` se dibuja con los colores elegidos.
    public static func draw(_ text: String, style: CaptionStyle, canvas: CGSize, look: CaptionLook? = nil) -> CaptionImage? {
        guard let (texts, size, frame) = layout(text, style, canvas) else { return nil }
        let look = look ?? style.look(over: []), (width, height) = (frame.width, frame.height)
        let inset = size * padding, step = (size * 1.25).rounded(.up)
        let lines = texts.map { line($0, size, color: look.text) }

        guard let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if style.hasBackground {
            context.setFillColor(cgColor(look.background))
            let radius = min(size * 0.3, width / 2, height / 2)
            context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: width, height: height), cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.fillPath()
        }
        context.setLineJoin(.round)
        for (index, text) in texts.enumerated() {
            let baseline = height - inset / 2 - step * CGFloat(index) - size * 0.95
            let place = CGPoint(x: (width - measure(lines[index])) / 2, y: baseline)
            if !style.hasBackground {
                context.textPosition = place
                CTLineDraw(line(text, size, color: look.text, outline: look.outline), context)
            }
            context.textPosition = place
            CTLineDraw(lines[index], context)
        }
        guard let image = context.makeImage() else { return nil }
        return CaptionImage(image: image, frame: frame)
    }

    private static func layout(_ text: String, _ style: CaptionStyle, _ canvas: CGSize) -> (texts: [String], size: Double, frame: CGRect)? {
        guard canvas.width >= 1, canvas.height >= 1 else { return nil }
        var size = min(canvas.width, canvas.height) * style.fontSize / 1080
        let texts = lines(of: text, fontSize: size, style: style, canvas: canvas)
        guard !texts.isEmpty else { return nil }
        let widest = texts.map { measure(line($0, size)) }.max() ?? 0
        // El hueco para el fondo o el borde cuenta en el ancho.
        size *= min(1, canvas.width * 0.9 / (widest + size * 2 * padding))
        let inset = size * padding, step = (size * 1.25).rounded(.up)
        let width = min((texts.map { measure(line($0, size)) }.max()! + inset * 2).rounded(.up), canvas.width.rounded(.down))
        let height = (step * CGFloat(texts.count) + inset).rounded(.up)
        let corner = corner(for: style, size: CGSize(width: width, height: height), canvas: canvas)
        return (texts, size, CGRect(x: corner.x.rounded(.down), y: corner.y.rounded(.down), width: width, height: height))
    }

    private static func corner(for style: CaptionStyle, size: CGSize, canvas: CGSize) -> CGPoint {
        let margin = (canvas.height * 0.06).rounded(), room = CGSize(width: canvas.width - size.width, height: canvas.height - size.height)
        switch style.position {
        case .top: return CGPoint(x: room.width / 2, y: room.height - margin)
        case .middle: return CGPoint(x: room.width / 2, y: room.height / 2)
        case .custom where style.place != nil:
            // Un texto más largo no se sale aunque el sitio elegido esté junto al borde.
            let place = style.place!
            return CGPoint(x: min(max(canvas.width * place.x - size.width / 2, 0), room.width),
                           y: min(max(canvas.height * place.y - size.height / 2, 0), room.height))
        case .bottom, .custom: return CGPoint(x: room.width / 2, y: margin)
        }
    }

    private static let padding = 0.35

    /// Dos líneas como mucho, o alguna más si la letra es grande. Si el texto no cabe, las líneas se alargan y la letra se reduce.
    private static func lines(of text: String, fontSize: Double, style: CaptionStyle, canvas: CGSize) -> [String] {
        let most = style.fontSize <= 65 ? 2 : style.fontSize <= 100 ? 3 : 4
        // Una letra ocupa de ancho algo más de la mitad de su tamaño.
        var length = min(lineLength(for: canvas), max(Int(canvas.width * 0.9 / (fontSize * 0.55)), 8))
        var lines = CaptionBuilder.wrap(text, lineLength: length)
        while lines.count > most {
            length += 4
            lines = CaptionBuilder.wrap(text, lineLength: length)
        }
        return lines
    }

    private static func line(_ text: String, _ size: Double, color: CaptionColor = .white, outline: CaptionColor? = nil) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: cgColor(color)]
        if let outline {
            attributes[kCTStrokeWidthAttributeName] = 14
            attributes[kCTStrokeColorAttributeName] = cgColor(outline)
        }
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
    }

    private static func cgColor(_ color: CaptionColor) -> CGColor { CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha) }

    private static func measure(_ line: CTLine) -> Double { CTLineGetTypographicBounds(line, nil, nil, nil) }
}
