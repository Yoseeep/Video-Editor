import Testing
@testable import TijeraCore

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

@Suite struct CutMapTests {
    @Test func mapsTimesAcrossCuts() {
        let map = CutMap(duration: 10, cuts: [r(5, 7), r(2, 3)])
        #expect(map.outputDuration == 7)
        #expect(map.kept == [r(0, 2), r(3, 5), r(7, 10)])
        #expect(map.toOutput(1) == 1)
        #expect(map.toOutput(8) == 5)
        #expect(map.toOutput(6) == 4)
        #expect(map.toSource(5) == 8)
        #expect(map.toSource(7) == 10)
        #expect(map.toSource(1) == 1)
    }

    @Test func mergesTouchingCuts() {
        let map = CutMap(duration: 10, cuts: [r(2, 3), r(3, 4), r(3.5, 5)])
        #expect(map.kept == [r(0, 2), r(5, 10)])
    }

    @Test func everythingCutLeavesNothing() {
        let map = CutMap(duration: 10, cuts: [r(-1, 11)])
        #expect(map.kept.isEmpty)
        #expect(map.outputDuration == 0)
        #expect(map.toOutput(5) == 0)
        #expect(map.toSource(0) == 0)
    }

    @Test func noCutsIsIdentity() {
        let map = CutMap(duration: 10, cuts: [])
        #expect(map.kept == [r(0, 10)])
        for t in [0, 3.3, 10] { #expect(map.toOutput(t) == t && map.toSource(t) == t) }
        #expect(map.toSource(99) == 10)
        #expect(map.toOutput(-5) == 0)
    }
}
