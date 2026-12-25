import CoreGraphics
import Testing
import TijeraCore
@testable import TijeraMedia

@Suite struct CaptionRendererTests {
    private let long = "Esta frase tiene ochenta y cuatro letras justas para llenar del todo las dos líneas."
    private let wide = CGSize(width: 1920, height: 1080), tall = CGSize(width: 1080, height: 1920)

    @Test(arguments: CaptionStyle.Size.allCases, [true, false]) func staysInsideTheFrame(_ size: CaptionStyle.Size, _ background: Bool) throws {
        for canvas in [wide, tall, CGSize(width: 160, height: 90)] {
            for text in [long, "Hola", String(repeating: "W", count: 120), long + " " + long] {
                for position in CaptionStyle.Position.allCases {
                    let style = CaptionStyle(size: size, position: position, hasBackground: background)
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

    @Test func neverMoreThanTwoLines() throws {
        let one = try #require(CaptionRenderer.draw("Hola", style: CaptionStyle(), canvas: tall)).frame.height
        for text in [long, long + " " + long] {
            #expect(try #require(CaptionRenderer.draw(text, style: CaptionStyle(), canvas: tall)).frame.height < one * 2)
        }
    }

    @Test func sizesGrow() {
        let heights = CaptionStyle.Size.allCases.compactMap { CaptionRenderer.draw("Hola", style: CaptionStyle(size: $0), canvas: wide)?.frame.height }
        #expect(heights.count == 3 && heights == heights.sorted() && Set(heights).count == 3)
    }

    @Test func emptyTextDrawsNothing() {
        #expect(CaptionRenderer.draw("  ", style: CaptionStyle(), canvas: wide) == nil)
        #expect(CaptionRenderer.draw("Hola", style: CaptionStyle(), canvas: .zero) == nil)
    }
}
