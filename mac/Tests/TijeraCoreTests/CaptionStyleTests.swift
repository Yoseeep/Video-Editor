import Foundation
import Testing
@testable import TijeraCore

@Suite struct CaptionStyleTests {
    @Test func stylesSavedBeforeCustomPlacesStillOpen() throws {
        for (size, points) in [("small", 43.0), ("medium", 60), ("large", 76)] {
            let saved = Data(#"{"size":"\#(size)","position":"top","hasBackground":false}"#.utf8)
            #expect(try JSONDecoder().decode(CaptionStyle.self, from: saved) == CaptionStyle(fontSize: points, position: .top, hasBackground: false))
        }
    }

    @Test func customStartsWhereTheCaptionWas() {
        var style = CaptionStyle(position: .top)
        style.choose(.custom)
        #expect(style.position == .custom && style.place.map { $0.x == 0.5 && $0.y > 0.8 } == true)
        style = CaptionStyle(position: .middle)
        style.choose(.custom)
        #expect(style.place == CaptionStyle.Place(x: 0.5, y: 0.5))
    }

    @Test func customRemembersItsPlace() {
        var style = CaptionStyle()
        style.move(to: CaptionStyle.Place(x: 0.2, y: 0.7))
        #expect(style.position == .custom)
        style.choose(.bottom)
        style.choose(.custom)
        #expect(style.place == CaptionStyle.Place(x: 0.2, y: 0.7))
    }

    @Test func movingStaysInsideAndSticksToTheCentre() {
        var style = CaptionStyle()
        style.move(to: CaptionStyle.Place(x: -3, y: 1.4))
        #expect(style.place == CaptionStyle.Place(x: 0, y: 1))
        style.move(to: CaptionStyle.Place(x: 0.515, y: 0.3))
        #expect(style.place == CaptionStyle.Place(x: 0.5, y: 0.3))
    }
}
