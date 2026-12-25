import AppKit
import AVFoundation
import Testing
import TijeraCore
@testable import TijeraApp

@MainActor @Suite(.timeLimit(.minutes(2))) struct CaptionViewTests {
    @Test func overlayMatchesTheVideoArea() async throws {
        let url = try await FixtureMaker.video(duration: 1, size: CGSize(width: 90, height: 160))
        let view = PlayerNSView(player: AVPlayer(url: url))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        view.show("Hola a todos", style: CaptionStyle())
        for _ in 0..<200 where abs(view.videoRect.width - 225) > 2 || view.captionFrame == nil { try await Task.sleep(for: .milliseconds(20)) }
        let area = view.videoRect
        #expect(abs(area.width - 225) <= 2)
        let frame = try #require(view.captionFrame)
        #expect(area.contains(frame) && abs(frame.midX - area.midX) < 1 && frame.midY < area.midY)
        view.show("Hola a todos", style: CaptionStyle(position: .top))
        #expect(try #require(view.captionFrame).midY > area.midY)
        view.show(nil, style: CaptionStyle())
        #expect(view.captionFrame == nil)
    }
}
