import AppKit
import Testing
import TijeraCore
@testable import TijeraApp

@MainActor @Suite struct TimelineViewTests {
    private func review() -> ReviewState {
        var review = ReviewState(duration: 100)
        review.replaceDetected([TimeRange(start: 10, end: 20), TimeRange(start: 40, end: 50)])
        return review
    }

    @Test func playbackOnlyMovesThePlayhead() throws {
        let view = TimelineNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 100)), review = review()
        func update(_ position: Double) {
            view.update(segments: review.segments, selection: nil, marked: nil, envelope: nil, duration: 100, position: position, skipsCuts: true)
        }
        update(0)
        let before = try #require(view.accessibilityChildren()?.first as? NSObject)
        view.needsDisplay = false
        update(50)
        #expect(view.accessibilityChildren()?.first as? NSObject === before)
        #expect(!view.needsDisplay)
        #expect(abs(view.playhead.frame.midX - 500) < 1)
    }

    @Test func zoomMovesAccessibilityFrames() throws {
        let view = TimelineNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 100)), review = review()
        view.update(segments: review.segments, selection: nil, marked: nil, envelope: nil, duration: 100, position: 0, skipsCuts: true)
        view.adopt(TimelineGeometry(duration: 100, width: 1_000, zoom: 2, offset: 0))
        let first = try #require(view.accessibilityChildren()?.first as? NSAccessibilityElement)
        #expect(abs(first.accessibilityFrameInParentSpace().width - 200) < 1)
    }
}
