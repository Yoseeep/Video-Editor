import Testing
@testable import TijeraCore

@Suite struct HistoryAmendTests {
    /// Lo que se pone al día sin que nadie lo haya editado vale también al deshacer y al rehacer.
    @Test func amendingEverythingReachesPastAndFuture() {
        var history = History([1])
        history.apply { $0.append(2) }
        history.apply { $0.append(3) }
        history.undo()
        history.amendAll { $0.insert(0, at: 0) }
        #expect(history.current == [0, 1, 2])
        history.undo()
        #expect(history.current == [0, 1])
        history.redo(); history.redo()
        #expect(history.current == [0, 1, 2, 3])
    }
}
