import Testing
@testable import TijeraCore

@Suite struct CaptionColorTests {
    private let yellow = CaptionColor(red: 1, green: 0.85, blue: 0), grey = CaptionColor(red: 0.45, green: 0.45, blue: 0.45)

    @Test func contrastGoesFromOneToTwentyOne() {
        #expect(abs(CaptionColor.white.contrast(with: .black) - 21) < 0.01 && CaptionColor.white.contrast(with: .white) == 1)
        #expect(CaptionColor.black.contrast(with: yellow) == yellow.contrast(with: .black))
    }

    @Test func readableColoursStay() {
        #expect(CaptionColor.white.legible(over: .black) == .white)
        #expect(yellow.legible(over: .black) == yellow && CaptionColor.black.legible(over: .white) == .black)
    }

    @Test func unreadableColoursChangeUntilTheyCanBeRead() {
        #expect(CaptionColor.white.legible(over: .white).luminance < 0.1)
        #expect(CaptionColor.black.legible(over: .black).luminance > 0.3)
        for backdrop in [CaptionColor.white, .black, yellow, grey, CaptionColor(red: 0, green: 0, blue: 1), CaptionColor(red: 1, green: 0, blue: 0)] {
            for text in [CaptionColor.white, .black, yellow, grey] {
                #expect(text.legible(over: backdrop).contrast(with: backdrop) >= 4.5, "\(text) \(backdrop)")
            }
        }
    }

    @Test func theBoxCountsAsMuchAsItCovers() {
        var style = CaptionStyle(hasBackground: false)
        #expect(style.colors(over: .white).text == .white)
        style.adaptsColor = true
        #expect(style.colors(over: .white).text.luminance < 0.1 && style.colors(over: .black).text == .white)
        #expect(style.colors(over: nil).text == .white)
        // Con una caja oscura, la letra blanca se lee aunque detrás haya nieve.
        style.hasBackground = true
        #expect(style.colors(over: .white).text == .white)
        style.backgroundColor = .white
        #expect(style.colors(over: .black).text.luminance < 0.1)
        // Una caja opaca no necesita saber qué hay en el vídeo.
        #expect(style.colors(over: nil).text.luminance < 0.1)
    }

    @Test func theOutlineIsTheOpposite() {
        var style = CaptionStyle(hasBackground: false)
        #expect(style.colors(over: nil).outline == .black)
        style.textColor = .black
        #expect(style.colors(over: nil).outline == .white)
    }

    @Test func averages() {
        #expect(CaptionColor.average([.white, .black]) == CaptionColor(red: 0.5, green: 0.5, blue: 0.5))
        #expect(CaptionColor.average([]) == nil)
    }
}
