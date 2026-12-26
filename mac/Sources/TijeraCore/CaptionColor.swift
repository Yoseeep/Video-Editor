import Foundation

/// Un color sRGB, con cada parte de 0 a 1.
public struct CaptionColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public static let white = CaptionColor(red: 1, green: 1, blue: 1)
    public static let black = CaptionColor(red: 0, green: 0, blue: 0)

    /// Contraste mínimo para leer un texto con comodidad, según las normas de accesibilidad (WCAG).
    static let readable = 4.5
    /// Cuando hay que cambiar un color se va más allá del mínimo, porque lo que hay detrás no es uniforme.
    static let comfortable = 10.0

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

    /// El mismo color si se lee sobre ese fondo. Si no, aclarado u oscurecido hasta que se lea.
    public func legible(over backdrop: CaptionColor) -> CaptionColor {
        guard contrast(with: backdrop) < Self.readable else { return self }
        let limit = CaptionColor.white.contrast(with: backdrop) > CaptionColor.black.contrast(with: backdrop) ? CaptionColor.white : .black
        let steps = stride(from: 0.1, to: 1, by: 0.1).lazy.map { self.mixed(with: limit, $0) }
        return steps.first { $0.contrast(with: backdrop) >= Self.comfortable } ?? limit
    }

    public static func average(_ colors: [CaptionColor]) -> CaptionColor? {
        guard !colors.isEmpty else { return nil }
        func mean(_ part: KeyPath<CaptionColor, Double>) -> Double { colors.reduce(0) { $0 + $1[keyPath: part] } / Double(colors.count) }
        return CaptionColor(red: mean(\.red), green: mean(\.green), blue: mean(\.blue))
    }

    /// El resultado es opaco.
    private func mixed(with other: CaptionColor, _ amount: Double) -> CaptionColor {
        func mix(_ part: KeyPath<CaptionColor, Double>) -> Double { self[keyPath: part] * (1 - amount) + other[keyPath: part] * amount }
        return CaptionColor(red: mix(\.red), green: mix(\.green), blue: mix(\.blue))
    }
}
