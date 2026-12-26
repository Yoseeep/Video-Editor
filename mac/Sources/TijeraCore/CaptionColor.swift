import Foundation

/// Un color sRGB, con cada parte de 0 a 1.
public struct CaptionColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public static let white = CaptionColor(red: 1, green: 1, blue: 1)
    public static let black = CaptionColor(red: 0, green: 0, blue: 0)

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    /// Cuánta luz da a la vista, de 0 a 1.
    public var luminance: Double {
        func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// De 1, iguales, a 21, blanco sobre negro.
    public func contrast(with other: CaptionColor) -> Double {
        let (a, b) = (luminance + 0.05, other.luminance + 0.05)
        return max(a, b) / min(a, b)
    }

    /// Cómo se ve encima de otro color opaco.
    public func over(_ other: CaptionColor) -> CaptionColor { mixed(with: other, 1 - alpha) }

    /// Casi blanco o casi negro, con un resto de su tono.
    func pushed(towards limit: CaptionColor) -> CaptionColor {
        var color = mixed(with: limit, 0.9)
        color.alpha = alpha
        return color
    }

    /// Blanco, negro o gris.
    var isNeutral: Bool { max(red, green, blue) - min(red, green, blue) < 0.1 }

    /// El resultado es opaco.
    private func mixed(with other: CaptionColor, _ amount: Double) -> CaptionColor {
        func mix(_ part: KeyPath<CaptionColor, Double>) -> Double { self[keyPath: part] * (1 - amount) + other[keyPath: part] * amount }
        return CaptionColor(red: mix(\.red), green: mix(\.green), blue: mix(\.blue))
    }
}

/// Los colores con los que se dibuja un subtítulo en un momento.
public struct CaptionLook: Equatable, Sendable {
    public var text: CaptionColor
    public var outline: CaptionColor
    public var background: CaptionColor

    /// Lo que dura como poco, en segundos: un destello no debe hacer parpadear la letra.
    public static let shortest = 0.4

    public init(text: CaptionColor, outline: CaptionColor, background: CaptionColor) {
        self.text = text
        self.outline = outline
        self.background = background
    }
}

extension CaptionStyle {
    /// Contraste mínimo para leer un texto con comodidad, según las normas de accesibilidad (WCAG).
    private static let readable = 4.5
    /// Parte de la zona de detrás en la que tiene que leerse.
    private static let enough = 0.7

    /// Los colores que tocan sobre esas zonas del vídeo. Con `last`, lo que se ve ahora no cambia si aún se lee bien:
    /// cerca del límite iría y vendría.
    public func look(over video: [CaptionColor], keeping last: CaptionLook? = nil) -> CaptionLook {
        guard adaptsColor else { return look(textColor, backgroundColor) }
        let isOpaque = hasBackground && backgroundColor.alpha == 1
        guard isOpaque || !video.isEmpty else { return last ?? look(textColor, backgroundColor) }
        // Una caja gris translúcida cambia con la letra. Una opaca o de color se ha elegido a propósito y se respeta.
        let boxAdapts = hasBackground && !isOpaque && backgroundColor.isNeutral
        let boxed = isOpaque ? [backgroundColor] : video.map(backgroundColor.over)
        let text = text(over: hasBackground && !boxAdapts ? boxed : video, keeping: last?.text)
        guard boxAdapts, share(of: boxed, where: text, reaches: Self.readable) < Self.enough else { return look(text, backgroundColor) }
        return look(text, backgroundColor.pushed(towards: look(text, backgroundColor).outline))
    }

    private func text(over backdrop: [CaptionColor], keeping last: CaptionColor?) -> CaptionColor {
        if let last, share(of: backdrop, where: last, reaches: 3.9) >= Self.enough,
           last == textColor || share(of: backdrop, where: textColor, reaches: 5.5) < Self.enough { return last }
        if share(of: backdrop, where: textColor, reaches: Self.readable) >= Self.enough { return textColor }
        let choices = [textColor, textColor.pushed(towards: .white), textColor.pushed(towards: .black)]
        // Pasado cierto contraste, más no ayuda: así una zona muy clara no pesa más que varias normales.
        func score(_ color: CaptionColor) -> Double { backdrop.reduce(0) { $0 + min(color.contrast(with: $1), 7) } }
        return choices.max { score($0) < score($1) }!
    }

    private func share(of backdrop: [CaptionColor], where color: CaptionColor, reaches limit: Double) -> Double {
        Double(backdrop.count { color.contrast(with: $0) >= limit }) / Double(backdrop.count)
    }

    private func look(_ text: CaptionColor, _ background: CaptionColor) -> CaptionLook {
        CaptionLook(text: text, outline: text.contrast(with: .black) > text.contrast(with: .white) ? .black : .white, background: background)
    }
}
