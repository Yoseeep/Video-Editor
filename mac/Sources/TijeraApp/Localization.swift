import Foundation

private let texts: Bundle = {
    // En la app instalada los textos están en Contents/Resources; en las pruebas, en el paquete de Swift.
    if Bundle.main.url(forResource: "Localizable", withExtension: "strings") != nil { return .main }
    return .module
}()

func L(_ key: String, _ arguments: any CVarArg...) -> String {
    let format = texts.localizedString(forKey: key, value: nil, table: nil)
    return arguments.isEmpty ? format : String(format: format, locale: .current, arguments: arguments)
}

func formatTime(_ seconds: Double, tenths: Bool = true, locale: Locale = .current) -> String {
    let unit = tenths ? 10 : 1
    let total = Int((max(seconds, 0) * Double(unit)).rounded())
    let whole = total / unit
    let (hours, minutes, rest) = (whole / 3_600, whole / 60 % 60, whole % 60)
    var text = hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    if tenths { text += (locale.decimalSeparator ?? ".") + String(total % unit) }
    return text
}
