import AppKit
import Testing
import TijeraCore
import Foundation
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

/// Ampliar y desplazar en una ventana de verdad, dibujando y recalculando los cursores en cada paso.
@MainActor @Suite struct TimelineZoomTests {
    private func window(selecting index: Int?, marked: TimeRange? = nil) -> (NSWindow, TimelineNSView) {
        let view = TimelineNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 110))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        var review = ReviewState(duration: 100)
        review.replaceDetected([TimeRange(start: 10, end: 20), TimeRange(start: 40, end: 50), TimeRange(start: 90, end: 95)])
        review.decide(review.segments[1].id, .cut)
        view.update(segments: review.segments, selection: index.map { review.segments[$0].id }, marked: marked,
                    envelope: LevelEnvelope(windowDuration: 0.01, levels: Array(repeating: -20, count: 10_000)),
                    duration: 100, position: 60, skipsCuts: true)
        return (window, view)
    }

    private func show(_ view: TimelineNSView) throws {
        view.discardCursorRects()
        view.resetCursorRects()
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
    }

    @Test(arguments: [0, 1, 2, nil]) func zoomingAwayFromTheSelection(_ index: Int?) throws {
        let (window, view) = window(selecting: index)
        defer { window.close() }
        for zoom in [1.0, 2, 4, 8, 16, 100] {
            for offset in stride(from: 0.0, through: 100, by: 12.5) {
                view.adopt(TimelineGeometry(duration: 100, width: 1_000, zoom: zoom, offset: offset))
                try show(view)
            }
        }
    }

    /// Con gestos rápidos, SwiftUI devuelve posiciones antiguas que no deben deshacer lo que ya ha hecho el trackpad.
    @Test func lateUpdatesDoNotUndoAGesture() throws {
        let (window, view) = window(selecting: nil)
        defer { window.close() }
        let old = TimelineGeometry(duration: 100, width: 1_000, zoom: 4, offset: 20)
        view.adopt(old)
        var sent: [TimelineGeometry] = []
        view.onGeometry = { sent.append($0) }
        for _ in 0..<3 {
            let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -40, wheel2: 0, wheel3: 0))
            view.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
        }
        try #require(sent.count == 3)
        let current = view.geometry
        for late in [old, sent[0], sent[1], sent[2], sent[2]] {
            view.adopt(late)
            #expect(view.geometry == current)
        }
        let button = current.zoomed(by: 2, around: 500)
        view.adopt(button)
        #expect(view.geometry == button)
    }

    @Test func zoomingAwayFromAMarkedRange() throws {
        let (window, view) = window(selecting: nil, marked: TimeRange(start: 5, end: 6))
        defer { window.close() }
        view.adopt(TimelineGeometry(duration: 100, width: 1_000, zoom: 8, offset: 50))
        try show(view)
    }
}

/// El ratón sobre la línea de tiempo, con un vídeo de 10 s y silencios en 2–3 y 6–8. Cada segundo mide 100 puntos.
@MainActor @Suite(.timeLimit(.minutes(2))) final class TimelineMouseTests {
    private let view = TimelineNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 100))
    private let model = EditorModel(store: ProjectStore(root: FileManager.default.temporaryDirectory.appending(path: "tijera-raton-\(UUID().uuidString)")),
                                    converterFolder: FileManager.default.temporaryDirectory)

    private func open() async throws {
        await model.open(try await FixtureMaker.video(duration: 10, silences: [TimeRange(start: 2, end: 3), TimeRange(start: 6, end: 8)]))
        view.model = model
        refresh()
    }

    private func refresh() {
        view.update(segments: model.review.segments, selection: model.selection, marked: model.markedRange, envelope: model.envelope,
                    duration: model.review.duration, position: model.position, skipsCuts: true)
    }

    private func drag(_ points: Double...) throws {
        func event(_ type: NSEvent.EventType, _ x: Double) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 50), modifierFlags: [], timestamp: 0, windowNumber: 0,
                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        view.mouseDown(with: try event(.leftMouseDown, points[0]))
        for x in points.dropFirst() { view.mouseDragged(with: try event(.leftMouseDragged, x)) }
        view.mouseUp(with: try event(.leftMouseUp, points[points.count - 1]))
        refresh()
    }

    private func isClose(_ range: TimeRange?, _ start: Double, _ end: Double) -> Bool {
        range.map { abs($0.start - start) < 0.03 && abs($0.end - end) < 0.03 } ?? false
    }

    @Test func markedRangeCanBeMovedAndStretched() async throws {
        try await open()
        try drag(350, 400, 450)
        #expect(isClose(model.markedRange, 3.5, 4.5))
        try drag(400, 450, 500) // desde el centro
        #expect(isClose(model.markedRange, 4.5, 5.5))
        try drag(450, 420, 400) // borde izquierdo
        #expect(isClose(model.markedRange, 4, 5.5))
        try drag(550, 590) // borde derecho
        #expect(isClose(model.markedRange, 4, 5.9))
        #expect(model.review.cuts.isEmpty)
    }

    @Test func clickingOutsideDeselects() async throws {
        try await open()
        try drag(350, 450)
        try drag(500)
        #expect(model.markedRange == nil && model.selection == nil)
        #expect(abs(model.position - 5) < 0.02)
    }

    @Test func silenceCanBeMovedButNotOverItsNeighbour() async throws {
        try await open()
        let before = model.review.segments
        try drag(700, 750)
        #expect(isClose(model.review.segments[1].range, before[1].range.start + 0.5, before[1].range.end + 0.5))
        try drag(750, 400, 100)
        #expect(isClose(model.review.segments[1].range, before[0].range.end, before[0].range.end + before[1].range.duration))
        #expect(model.review.segments[0] == before[0])
        model.perform(.undo)
        model.perform(.undo)
        #expect(model.review.segments.map(\.range) == before.map(\.range))
    }

    @Test func shakyClickOnlySelects() async throws {
        try await open()
        let before = model.review.segments
        try drag(700, 701, 700)
        try drag(250, 251)
        #expect(model.review.segments == before)
        #expect(model.selection == before[0].id)
    }
}
