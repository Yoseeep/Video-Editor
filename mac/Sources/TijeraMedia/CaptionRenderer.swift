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

    public static func draw(_ text: String, style: CaptionStyle, canvas: CGSize) -> CaptionImage? {
        guard canvas.width >= 1, canvas.height >= 1 else { return nil }
        let texts = lines(of: text, canvas: canvas)
        guard !texts.isEmpty else { return nil }

        var size = min(canvas.width, canvas.height) * share(of: style.size)
        let widest = texts.map { measure(line($0, size)) }.max() ?? 0
        // El hueco para el fondo o el borde cuenta en el ancho.
        size *= min(1, canvas.width * 0.9 / (widest + size * 2 * padding))
        let lines = texts.map { line($0, size) }
        let inset = size * padding, step = (size * 1.25).rounded(.up)
        let width = min((lines.map(measure).max()! + inset * 2).rounded(.up), canvas.width.rounded(.down))
        let height = (step * CGFloat(lines.count) + inset).rounded(.up)

        guard let context = CGContext(data: nil, width: Int(width), height: Int(height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if style.hasBackground {
            context.setFillColor(CGColor(gray: 0, alpha: 0.65))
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
                CTLineDraw(line(text, size, outlined: true), context)
            }
            context.textPosition = place
            CTLineDraw(lines[index], context)
        }
        guard let image = context.makeImage() else { return nil }
        let margin = (canvas.height * 0.06).rounded()
        let y = style.position == .bottom ? margin : canvas.height - margin - height
        return CaptionImage(image: image, frame: CGRect(x: ((canvas.width - width) / 2).rounded(.down), y: y.rounded(), width: width, height: height))
    }

    private static let padding = 0.35

    private static func share(of size: CaptionStyle.Size) -> Double {
        switch size {
        case .small: 0.04
        case .medium: 0.055
        case .large: 0.07
        }
    }

    /// Nunca más de dos líneas: si el texto es más largo, las líneas se alargan y la letra se reduce.
    private static func lines(of text: String, canvas: CGSize) -> [String] {
        var length = lineLength(for: canvas)
        var lines = CaptionBuilder.wrap(text, lineLength: length)
        while lines.count > 2 {
            length += 4
            lines = CaptionBuilder.wrap(text, lineLength: length)
        }
        return lines
    }

    private static func line(_ text: String, _ size: Double, outlined: Bool = false) -> CTLine {
        let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
        var attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: 1, alpha: 1)]
        if outlined {
            attributes[kCTStrokeWidthAttributeName] = 14
            attributes[kCTStrokeColorAttributeName] = CGColor(gray: 0, alpha: 1)
        }
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary))
    }

    private static func measure(_ line: CTLine) -> Double { CTLineGetTypographicBounds(line, nil, nil, nil) }
}
