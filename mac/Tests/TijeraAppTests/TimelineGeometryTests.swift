import Testing
@testable import TijeraApp

@Suite struct TimelineGeometryTests {
    @Test func timeAndPositionRoundTrip() {
        let g = TimelineGeometry(duration: 100, width: 500, zoom: 4, offset: 20)
        #expect(g.x(for: 20) == 0)
        #expect(g.x(for: 45) == 500)
        for t in [20.0, 33, 45] { #expect(abs(g.time(at: g.x(for: t)) - t) < 1e-9) }
    }

    @Test func zoomKeepsTimeUnderCursor() {
        let g = TimelineGeometry(duration: 100, width: 500, zoom: 2, offset: 10)
        let time = g.time(at: 200), zoomed = g.zoomed(by: 3, around: 200)
        #expect(zoomed.zoom == 6)
        #expect(abs(zoomed.time(at: 200) - time) < 1e-9)
    }

    @Test func clampsOutsideVideo() {
        let g = TimelineGeometry(duration: 100, width: 500, zoom: 1, offset: 50)
        #expect(g.offset == 0)
        #expect(g.time(at: -50) == 0 && g.time(at: 900) == 100)
        #expect(g.zoomed(by: 0.01, around: 0).zoom == 1)
        #expect(TimelineGeometry(duration: 100, width: 500, zoom: 2, offset: 500).offset == 50)
        #expect(TimelineGeometry(duration: 0, width: 500, zoom: 1, offset: 0).x(for: 0) == 0)
    }

    @Test func revealScrollsOnlyWhenNeeded() {
        let g = TimelineGeometry(duration: 100, width: 500, zoom: 4, offset: 20)
        #expect(g.revealing(30).offset == 20)
        #expect(g.revealing(70).offset > 45)
        #expect(g.revealing(70).time(at: 0) < 70 && g.revealing(70).time(at: 500) > 70)
    }
}
