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
        let heights = CaptionStyle.Size.allCases.compactMap { CaptionRenderer.draw("Hola", style: CaptionStyle(size: $0), canvas: wide)?.frame.height }
        #expect(heights.count == 3 && heights == heights.sorted() && Set(heights).count == 3)
    }

    @Test func emptyTextDrawsNothing() {
        #expect(CaptionRenderer.draw("  ", style: CaptionStyle(), canvas: wide) == nil)
        #expect(CaptionRenderer.draw("Hola", style: CaptionStyle(), canvas: .zero) == nil)
    }
}
