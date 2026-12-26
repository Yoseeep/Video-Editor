import CoreImage
import Testing
import TijeraCore
@testable import TijeraMedia

@Suite struct CaptionRendererTests {
    private let long = "Esta frase tiene ochenta y cuatro letras justas para llenar del todo las dos líneas."
    private let wide = CGSize(width: 1920, height: 1080), tall = CGSize(width: 1080, height: 1920)

    @Test(arguments: [20.0, 60, 100, 160], [true, false]) func staysInsideTheFrame(_ size: Double, _ background: Bool) throws {
        for canvas in [wide, tall, CGSize(width: 160, height: 90)] {
            for text in [long, "Hola", String(repeating: "W", count: 120), long + " " + long] {
                for position in CaptionStyle.Position.allCases {
                    let style = CaptionStyle(fontSize: size, position: position, hasBackground: background)
                    let drawn = try #require(CaptionRenderer.draw(text, style: style, canvas: canvas))
                    #expect(CGRect(origin: .zero, size: canvas).contains(drawn.frame), "\(text.prefix(8)) \(canvas) \(drawn.frame)")
                    #expect(abs(drawn.frame.midX - canvas.width / 2) <= 1)
                    #expect(CGFloat(drawn.image.width) == drawn.frame.width && CGFloat(drawn.image.height) == drawn.frame.height)
                }
            }
        }
    }

    @Test func topAndBottomAreMirrored() throws {
        let top = try #require(CaptionRenderer.draw("Hola", style: CaptionStyle(position: .top), canvas: wide)).frame
        let bottom = try #require(CaptionRenderer.draw("Hola", style: CaptionStyle(position: .bottom), canvas: wide)).frame
        #expect(abs((wide.height - top.maxY) - bottom.minY) <= 1 && bottom.minY < 100 && top.width == bottom.width)
    }

    @Test func middleIsCentred() throws {
        let frame = try #require(CaptionRenderer.draw("Hola", style: CaptionStyle(position: .middle), canvas: wide)).frame
        #expect(abs(frame.midY - wide.height / 2) <= 1 && abs(frame.midX - wide.width / 2) <= 1)
    }

    @Test func customGoesWhereItIsPutWithoutLeavingTheFrame() throws {
        var style = CaptionStyle()
        style.move(to: CaptionStyle.Place(x: 0.3, y: 0.7))
        let frame = try #require(CaptionRenderer.draw("Hola", style: style, canvas: wide)).frame
        #expect(abs(frame.midX - wide.width * 0.3) <= 1 && abs(frame.midY - wide.height * 0.7) <= 1)
        for (x, y) in [(0.0, 0.0), (1, 1), (0, 1), (1, 0)] {
            style.move(to: CaptionStyle.Place(x: x, y: y))
            for canvas in [wide, tall] {
                let corner = try #require(CaptionRenderer.draw(long, style: style, canvas: canvas)).frame
                #expect(CGRect(origin: .zero, size: canvas).contains(corner), "\(x) \(y) \(corner)")
            }
        }
    }

    @Test func neverMoreThanTwoLines() throws {
        let one = try #require(CaptionRenderer.draw("Hola", style: CaptionStyle(), canvas: tall)).frame.height
        for text in [long, long + " " + long] {
            #expect(try #require(CaptionRenderer.draw(text, style: CaptionStyle(), canvas: tall)).frame.height < one * 2)
        }
    }

    @Test func sizesGrow() {
        for text in ["Hola", long] {
            let areas = [20.0, 43, 60, 76, 110, 160].compactMap { CaptionRenderer.draw(text, style: CaptionStyle(fontSize: $0), canvas: wide)?.frame }.map { $0.width * $0.height }
            #expect(areas.count == 6 && areas == areas.sorted() && Set(areas).count == 6, "\(areas)")
        }
    }

    /// El color más frecuente entre los puntos opacos del dibujo.
    private func mainColor(_ drawn: CaptionImage) throws -> [UInt8] {
        let image = drawn.image
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = try #require(CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = stride(from: 0, to: data.count, by: 4).filter { data[$0 + 3] == 255 }.map { Array(data[$0..<$0 + 3]) }
        return try #require(Dictionary(grouping: pixels, by: \.self).max { $0.value.count < $1.value.count }?.key)
    }

    @Test func usesTheChosenColours() throws {
        var style = CaptionStyle()
        style.backgroundColor = CaptionColor(red: 1, green: 0, blue: 0)
        #expect(try mainColor(try #require(CaptionRenderer.draw("Hola", style: style, canvas: wide))) == [255, 0, 0])
        style.backgroundColor.alpha = 0.5
        style.textColor = CaptionColor(red: 0, green: 0, blue: 1)
        #expect(try mainColor(try #require(CaptionRenderer.draw("Hola", style: style, canvas: wide))) == [0, 0, 255])
    }

    /// Una imagen blanca por abajo y negra por arriba.
    @Test func looksOnlyAtWhatIsBehindTheText() throws {
        let context = try #require(CGContext(data: nil, width: 160, height: 90, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 160, height: 45))
        let image = CIImage(cgImage: try #require(context.makeImage()))
        let style = CaptionStyle(hasBackground: false)
        let bottom = Backdrop.colors(of: image, in: try #require(CaptionRenderer.area(of: "Hola", style: style, canvas: wide)))
        let top = Backdrop.colors(of: image, in: try #require(CaptionRenderer.area(of: "Hola", style: CaptionStyle(position: .top), canvas: wide)))
        #expect(bottom.count == 48 && bottom.allSatisfy { $0.luminance > 0.95 } && top.allSatisfy { $0.luminance < 0.05 })
        let look = CaptionLook(text: CaptionColor(red: 0, green: 0, blue: 1), outline: .white, background: CaptionColor(red: 0, green: 1, blue: 0))
        #expect(try mainColor(try #require(CaptionRenderer.draw("Hola", style: CaptionStyle(), canvas: wide, look: look))) == [0, 255, 0])
        #expect(Backdrop.colors(of: image, in: CGRect(x: 2, y: 2, width: 1, height: 1)).isEmpty)
    }

    @Test func emptyTextDrawsNothing() {
        #expect(CaptionRenderer.draw("  ", style: CaptionStyle(), canvas: wide) == nil)
        #expect(CaptionRenderer.draw("Hola", style: CaptionStyle(), canvas: .zero) == nil)
    }
}
