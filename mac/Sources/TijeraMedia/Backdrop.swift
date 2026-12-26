import CoreImage
import TijeraCore

/// Lo que hay en un fotograma detrás de un subtítulo, para elegir colores que se lean.
public enum Backdrop {
    /// La zona se reparte en 12 × 4 partes, y de cada una sale su color medio.
    private static let columns = 12, rows = 4, detail = 8
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// `area` va de 0 a 1, con el origen abajo a la izquierda de la imagen tal como se ve.
    public static func colors(of image: CIImage, in area: CGRect) -> [CaptionColor] {
        let extent = image.extent
        let zone = CGRect(x: extent.minX + area.minX * extent.width, y: extent.minY + area.minY * extent.height,
                          width: area.width * extent.width, height: area.height * extent.height).intersection(extent)
        guard zone.width >= 1, zone.height >= 1 else { return [] }
        let width = columns * detail, height = rows * detail
        let small = image.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: -zone.minX, y: -zone.minY))
            .transformed(by: CGAffineTransform(scaleX: CGFloat(width) / zone.width, y: CGFloat(height) / zone.height))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        context.render(small, toBitmap: &pixels, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
                       format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        return (0..<rows * columns).map { cell in
            var sum = (red: 0, green: 0, blue: 0)
            for y in 0..<detail {
                for x in 0..<detail {
                    let start = ((cell / columns * detail + y) * width + cell % columns * detail + x) * 4
                    sum = (sum.red + Int(pixels[start]), sum.green + Int(pixels[start + 1]), sum.blue + Int(pixels[start + 2]))
                }
            }
            let total = Double(detail * detail * 255)
            return CaptionColor(red: Double(sum.red) / total, green: Double(sum.green) / total, blue: Double(sum.blue) / total)
        }
    }
}
