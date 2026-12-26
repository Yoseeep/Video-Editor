import Testing
@testable import TijeraCore

@Suite struct CaptionColorTests {
    private let yellow = CaptionColor(red: 1, green: 0.85, blue: 0), grey = CaptionColor(red: 0.45, green: 0.45, blue: 0.45)

    @Test func contrastGoesFromOneToTwentyOne() {
        #expect(abs(CaptionColor.white.contrast(with: .black) - 21) < 0.01 && CaptionColor.white.contrast(with: .white) == 1)
        #expect(CaptionColor.black.contrast(with: yellow) == yellow.contrast(with: .black))
    }

    private func style(box: Bool = false, _ change: (inout CaptionStyle) -> Void = { _ in }) -> CaptionStyle {
        var style = CaptionStyle(hasBackground: box)
        style.adaptsColor = true
        change(&style)
        return style
    }

    private let snow = [CaptionColor](repeating: .white, count: 8), night = [CaptionColor](repeating: .black, count: 8)

    @Test func withoutSmartColourNothingChanges() {
        let look = CaptionStyle().look(over: snow)
        #expect(look.text == .white && look.background == CaptionStyle().backgroundColor && look.outline == .black)
    }

    @Test func textTurnsDarkOverBrightAndLightOverDark() {
        #expect(style().look(over: snow).text.luminance < 0.05 && style().look(over: snow).outline == .white)
        #expect(style().look(over: night).text == .white)
        let dark = style { $0.textColor = .black }
        #expect(dark.look(over: night).text.luminance > 0.7 && dark.look(over: snow).text == .black)
        #expect(style { $0.textColor = yellow }.look(over: night).text == yellow)
        #expect(style().look(over: []).text == .white)
    }

    /// Lo que se veía mal: con la caja que viene puesta, la letra no cambiaba nunca.
    @Test func theTranslucentBoxChangesTogetherWithTheText() {
        let bright = style(box: true).look(over: snow), dark = style(box: true).look(over: night)
        #expect(bright.text.luminance < 0.05 && bright.background.luminance > 0.7 && bright.background.alpha == 0.65)
        #expect(dark.text == .white && dark.background == CaptionStyle().backgroundColor)
    }

    @Test func aChosenBoxIsRespected() {
        let opaque = style(box: true) { $0.backgroundColor = .white }
        for video in [snow, night, []] {
            #expect(opaque.look(over: video).text.luminance < 0.05 && opaque.look(over: video).background == .white)
        }
        let coloured = CaptionColor(red: 1, green: 0.85, blue: 0, alpha: 0.9)
        let look = style(box: true) { $0.backgroundColor = coloured }.look(over: night)
        #expect(look.background == coloured && look.text.luminance < 0.05)
    }

    /// La media de blanco y negro es gris: hay que mirar cada zona.
    @Test func mixedBackdropsFollowTheLargerPart() {
        let mostlySnow = Array(snow.prefix(6) + night.prefix(2)), mostlyNight = Array(snow.prefix(1) + night.prefix(7))
        #expect(style().look(over: mostlySnow).text.luminance < 0.05)
        #expect(style().look(over: mostlyNight).text == .white)
    }

    /// Cerca del límite no va y viene.
    @Test func smallChangesDoNotFlip() {
        func grey(_ value: Double) -> [CaptionColor] { [CaptionColor(red: value, green: value, blue: value)] }
        let style = style()
        var look = style.look(over: grey(0.3)), changes = 0
        for step in 0..<40 {
            let next = style.look(over: grey(step.isMultiple(of: 2) ? 0.45 : 0.49), keeping: look)
            if next != look { changes += 1 }
            look = next
        }
        #expect(changes <= 1)
        look = style.look(over: snow, keeping: look)
        #expect(look.text.luminance < 0.05 && style.look(over: night, keeping: look).text == .white)
    }

    @Test func theResultCanBeRead() {
        for value in stride(from: 0.0, through: 1, by: 0.05) {
            let backdrop = CaptionColor(red: value, green: value, blue: value)
            for text in [CaptionColor.white, .black, yellow, grey] {
                #expect(style { $0.textColor = text }.look(over: [backdrop]).text.contrast(with: backdrop) >= 3.9, "\(text) \(value)")
            }
        }
    }
}
