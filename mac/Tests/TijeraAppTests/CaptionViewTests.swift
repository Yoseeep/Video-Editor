import AppKit
import AVFoundation
import SwiftUI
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

    private func fields(in view: NSView) -> [NSView] {
        view.subviews.flatMap { ($0 is NSTextField && ($0 as! NSTextField).isEditable) || $0 is NSTextView ? [$0] : fields(in: $0) }
    }

    /// Escribe en un campo del panel de verdad y termina con Intro.
    @Test func correctionsTypedInThePanelAreKept() async throws {
        let store = ProjectStore(root: FileManager.default.temporaryDirectory.appending(path: "tijera-panel-\(UUID().uuidString)"))
        let model = EditorModel(store: store, converterFolder: store.root) { _, _, _ in
            [Word(text: "Hola.", range: TimeRange(start: 0, end: 0.5)), Word(text: "Adiós.", range: TimeRange(start: 0.5, end: 1))]
        }
        await model.open(try await FixtureMaker.video(duration: 1))
        model.generateCaptions()
        await model.settleCaptions()
        model.showsCaptions = true
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 340, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: CaptionsPanel(model: model))
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        let field = try #require(fields(in: window.contentView!).first)
        window.makeFirstResponder(field)
        try await Task.sleep(for: .milliseconds(300))
        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        for letter in "Buenas" { editor.insertText(String(letter), replacementRange: editor.selectedRange()); try await Task.sleep(for: .milliseconds(30)) }
        #expect(model.captionDraft?.text == "Buenas")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await Task.sleep(for: .milliseconds(500))
        #expect(!model.isTyping && !(window.firstResponder is NSTextView))
        #expect(model.captions?.captions.map(\.text) == ["Buenas", "Adiós."], "\(String(describing: model.captionDraft))")
    }
}
