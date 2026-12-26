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

    /// Arrastra el subtítulo con el ratón, como quien lo usa.
    @Test func draggingTheCaptionMovesIt() async throws {
        let url = try await FixtureMaker.video(duration: 1, size: CGSize(width: 160, height: 90))
        let view = PlayerNSView(player: AVPlayer(url: url))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 640, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        var moves: [CaptionStyle.Place] = []
        view.onMove = { moves.append($0) }
        view.show("Hola", style: CaptionStyle())
        for _ in 0..<200 where view.videoRect.width < 600 || view.captionFrame == nil { try await Task.sleep(for: .milliseconds(20)) }
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let area = view.videoRect, start = try #require(view.captionFrame)
        let grabbed = CGPoint(x: start.midX + 5, y: start.midY)

        // Un clic sin arrastrar, o arrastrar desde fuera del texto, no mueve nada.
        view.mouseDown(with: try mouse(.leftMouseDown, grabbed))
        view.mouseUp(with: try mouse(.leftMouseUp, grabbed))
        view.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: 10, y: area.midY)))
        view.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: 60, y: area.midY)))
        view.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: 60, y: area.midY)))
        #expect(moves.isEmpty && view.captionFrame == start)

        let target = CGPoint(x: area.minX + area.width * 0.3 + 5, y: area.minY + area.height * 0.7)
        view.mouseDown(with: try mouse(.leftMouseDown, grabbed))
        view.mouseDragged(with: try mouse(.leftMouseDragged, target))
        let moved = try #require(view.captionFrame)
        #expect(abs(moved.midX - (target.x - 5)) <= 1 && abs(moved.midY - target.y) <= 1)
        #expect(moves.isEmpty)
        view.mouseUp(with: try mouse(.leftMouseUp, target))
        #expect(moves.count == 1 && abs(moves[0].x - 0.3) < 0.01 && abs(moves[0].y - 0.7) < 0.01)
    }

    /// La explicación de cada vista sale al pasar el puntero, no encima del vídeo.
    @Test func viewSwitchExplainsEachSide() {
        var chosen: [Bool] = []
        let control = ViewSwitch.Control()
        control.onChange = { chosen.append($0) }
        control.show(original: false, hasCuts: false)
        #expect(control.selectedSegment == 1 && control.toolTip(forSegment: 0) == L("editor.original") && control.toolTip(forSegment: 1) == L("editor.noCuts"))
        control.show(original: true, hasCuts: true)
        #expect(control.selectedSegment == 0 && control.toolTip(forSegment: 1) == L("editor.withCuts"))
        control.selectedSegment = 1
        control.sendAction(control.action, to: control.target)
        #expect(chosen == [false])
    }

    @Test func customPositionExplainsItself() throws {
        var chosen: [CaptionStyle.Position] = []
        let control = PositionPicker.Control()
        control.onChange = { chosen.append($0) }
        control.show(.bottom)
        #expect(control.titleOfSelectedItem == L("captions.position.bottom") && control.toolTip == nil)
        let custom = try #require(control.item(withTitle: L("captions.position.custom")))
        #expect(custom.toolTip == L("captions.dragHint"))
        control.select(custom)
        control.sendAction(control.action, to: control.target)
        #expect(chosen == [.custom])
        control.show(.custom)
        #expect(control.toolTip == L("captions.dragHint"))
    }

    /// Si la ventana tarda en existir, los atajos tienen que funcionar igual.
    @Test func findsAWindowThatArrivesLate() async throws {
        var windows: [NSWindow?] = []
        let host = NSHostingView(rootView: Color.clear.background(WindowReader { windows.append($0) }))
        host.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(200))
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        defer { window.close() }
        for _ in 0..<100 where windows.last.flatMap(\.self) !== window { try await Task.sleep(for: .milliseconds(20)) }
        #expect(windows.last.flatMap(\.self) === window)
    }

    /// Enseña un vídeo y espera a que esté en pantalla.
    private func shown(_ url: URL, _ size: CGSize) async throws -> (PlayerNSView, NSWindow) {
        let view = PlayerNSView(player: AVPlayer(url: url))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        for _ in 0..<200 where view.videoRect.width < 100 { try await Task.sleep(for: .milliseconds(20)) }
        return (view, window)
    }

    private func isDark(_ view: PlayerNSView) -> Bool? { view.shownLook.map { $0.text.luminance < 0.1 } }

    private func wait(_ view: PlayerNSView, dark: Bool) async throws {
        for _ in 0..<150 where isDark(view) != dark { try await Task.sleep(for: .milliseconds(20)) }
        #expect(isDark(view) == dark)
    }

    /// Con el vídeo parado y sin tocar el subtítulo: la letra cambia porque cambia lo que hay detrás.
    @Test(arguments: [false, true]) func smartColourFollowsWhatIsOnScreen(_ hasBox: Bool) async throws {
        let (view, window) = try await shown(try await FixtureMaker.video(duration: 4, size: CGSize(width: 320, height: 180), whiteFrom: 2), CGSize(width: 640, height: 360))
        defer { window.close() }
        var style = CaptionStyle(hasBackground: hasBox), acts: [Bool?] = []
        style.adaptsColor = true
        view.onLook = { acts.append($0) }
        view.show("Hola", style: style)
        try await wait(view, dark: false)
        let player = try #require((view.layer as? AVPlayerLayer)?.player)
        await player.seek(to: CMTime(seconds: 3, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        try await wait(view, dark: true)
        await player.seek(to: CMTime(seconds: 1, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        try await wait(view, dark: false)
        try await Task.sleep(for: .milliseconds(100))
        #expect(acts.contains(true) && acts.last == .some(false))
    }

    /// Los vídeos verticales del móvil se guardan tumbados: hay que mirar la zona que se ve, no la guardada.
    @Test func smartColourLooksAtRotatedVideosUpright() async throws {
        let url = try await FixtureMaker.video(duration: 1, size: CGSize(width: 320, height: 180), transform: CGAffineTransform(rotationAngle: .pi / 2), whiteTop: true)
        let (view, window) = try await shown(url, CGSize(width: 360, height: 640))
        defer { window.close() }
        var style = CaptionStyle(fontSize: 30, hasBackground: false)
        style.adaptsColor = true
        // La mitad de arriba de lo grabado queda a la derecha.
        style.move(to: CaptionStyle.Place(x: 0.8, y: 0.2))
        view.show("Hola", style: style)
        try await wait(view, dark: true)
        style.move(to: CaptionStyle.Place(x: 0.2, y: 0.8))
        view.show("Hola", style: style)
        try await wait(view, dark: false)
    }
}
