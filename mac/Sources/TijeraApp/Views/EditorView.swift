import SwiftUI
import TijeraCore
import TijeraMedia
import UniformTypeIdentifiers

struct EditorView: View {
    @State private var model: EditorModel
    @State private var geometry: TimelineGeometry?
    @State private var keyMonitor: Any?
    @State private var window: NSWindow?
    private let services: AppServices
    private let initial: URL?

    init(services: AppServices, initial: URL?) {
        self.services = services
        self.initial = initial
        _model = State(initialValue: EditorModel(store: services.store, converterFolder: services.converterFolder, openWork: services.openWork))
    }

    var body: some View {
        content
            .frame(minWidth: model.phase == .ready && model.showsCaptions ? 860 + CaptionsPanel.width : 860, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
            .background(WindowReader { found in
                window = found
                model.bringToFront = { [weak found] in found?.makeKeyAndOrderFront(nil) }
            })
            .overlay {
                if model.showsShortcuts {
                    ZStack {
                        Color.black.opacity(0.15).onTapGesture { model.showsShortcuts = false }
                        ShortcutsPanel()
                    }
                }
            }
            .sheet(isPresented: $model.showsExport) { ExportSheet(model: model) }
            .navigationTitle(model.sourceURL?.lastPathComponent ?? "Tijera")
            .focusedSceneValue(\.editor, model)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: \.isFileURL) else { return false }
                open(url)
                return true
            }
            .onOpenURL(perform: open)
            .task { if let initial { model.begin { await $0.open(initial) } } }
            .onAppear(perform: watchKeys)
            .onDisappear {
                if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
                keyMonitor = nil
                Task { await model.close() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.checkSource() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in model.stop() }
    }

    @ViewBuilder private var content: some View {
        switch model.phase {
        case .empty:
            WelcomeView(model: model, store: services.store, openWork: services.openWork, openVideo: chooseVideo)
        case .ready:
            editor
        case .analyzing(let value):
            progress(L("phase.analyzing"), value)
        case .converting(let value):
            progress(L("phase.converting", Int(value * 100)), value)
        case .downloading(let value):
            progress(L("phase.downloading", Int(value * 100)), value)
        case .needsConverter(let bytes):
            notice("arrow.down.circle", L("converter.title"), L("converter.message", Int64(bytes).formatted(.byteCount(style: .file)))) {
                Button(L("converter.download")) { model.begin { await $0.installConverterAndContinue() } }.buttonStyle(.borderedProminent)
            }
        case .sourceMissing:
            notice("questionmark.folder", L("missing.title"), model.relocationFailed ? L("missing.different") : L("missing.message")) {
                Button(L("button.locate")) { chooseFile { url in model.begin { await $0.relocate(to: url) } } }.buttonStyle(.borderedProminent)
            }
        case .failed(let message):
            notice("exclamationmark.triangle", message, "") {
                Button(L("button.open"), action: chooseVideo).buttonStyle(.borderedProminent)
            }
        }
    }

    private var editor: some View {
        HStack(spacing: 0) {
            workspace
            if model.showsCaptions {
                Divider()
                CaptionsPanel(model: model)
            }
        }
    }

    private var workspace: some View {
        VStack(spacing: 12) {
            PlayerView(player: model.player, caption: model.shownCaption?.text, style: model.captions?.style ?? CaptionStyle())
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if model.isPreviewingJoin {
                        badge(L("editor.previewing"), "ear", .purple)
                    } else if model.showsOriginal {
                        badge(L("editor.original"), "film", .gray)
                    } else {
                        badge(L(model.review.cuts.isEmpty ? "editor.noCuts" : "editor.withCuts"), "scissors", .blue)
                    }
                }
            HStack(spacing: 10) {
                Button { model.perform(.playPause) } label: { Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").frame(width: 16) }
                    .accessibilityLabel(AppCommand.playPause.title)
                    .help("\(AppCommand.playPause.title) (\(AppCommand.playPause.keyLabel))")
                Text("\(formatTime(model.shownTime.position)) / \(formatTime(model.shownTime.total))").monospacedDigit().lineLimit(1).fixedSize()
                Picker(L("editor.view"), selection: $model.showsOriginal) {
                    Text(L("editor.view.original")).tag(true)
                    Text(L("editor.view.cuts")).tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("\(AppCommand.toggleOriginal.title) (\(AppCommand.toggleOriginal.keyLabel))")
                KeyCap(AppCommand.toggleOriginal.keyLabel)
                CommandButton(command: .undo, model: model)
                CommandButton(command: .redo, model: model)
                Spacer()
                Text(L("editor.pending", model.review.pendingCount)).monospacedDigit().foregroundStyle(.secondary)
                Button { zoom(0.5) } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel(L("timeline.zoomOut")).help(L("timeline.zoomOut"))
                Button { zoom(2) } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel(L("timeline.zoomIn")).help(L("timeline.zoomIn"))
            }
            VStack(alignment: .leading, spacing: 5) {
                TimelineView(model: model, geometry: $geometry).frame(height: 110)
                Text(L("editor.markHint")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            SegmentBar(model: model)
            Divider()
            HStack(spacing: 16) {
                hint(.playPause)
                HStack(spacing: 5) {
                    ForEach([AppCommand.previous, .next]) { command in
                        Button { model.perform(command) } label: { KeyCap(command.keyLabel) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(command.title)
                            .help(command.title)
                            .disabled(!model.isEnabled(command))
                    }
                    Text(L("editor.step")).accessibilityHidden(true)
                }
                hint(.markStart)
                hint(.markEnd)
                Spacer()
                CommandButton(command: .toggleCaptions, model: model)
                hint(.showShortcuts)
            }
            .font(.callout)
            .lineLimit(1)
        }
        .padding(16)
    }

    private func hint(_ command: AppCommand) -> some View {
        Button { model.perform(command) } label: { HStack(spacing: 5) { KeyCap(command.keyLabel); Text(command.title) } }
            .buttonStyle(.plain)
            .disabled(!model.isEnabled(command))
    }

    private func badge(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.callout.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.mix(with: .black, by: 0.35), in: .capsule)
            .padding(10)
    }

    private func progress(_ text: String, _ value: Double) -> some View {
        VStack(spacing: 12) {
            Text(text).font(.title3).monospacedDigit()
            ProgressView(value: value).frame(width: 280)
            Button(L("button.cancel"), role: .cancel) { Task { await model.cancelOpening() } }.keyboardShortcut(.cancelAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func notice(_ icon: String, _ title: String, _ message: String, @ViewBuilder action: () -> some View) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(.secondary).accessibilityHidden(true)
            Text(title).font(.title3.bold()).multilineTextAlignment(.center)
            if !message.isEmpty { Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            HStack {
                if case .failed = model.phase {} else { Button(L("button.close")) { window?.close() } }
                action()
            }
        }
        .frame(maxWidth: 460, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .padding()
    }

    private func zoom(_ factor: Double) {
        guard let geometry else { return }
        self.geometry = geometry.zoomed(by: factor, around: geometry.x(for: model.position).clamped(to: 0...geometry.width))
    }

    // MARK: Abrir y teclado

    private func open(_ url: URL) {
        if model.acceptsNewVideo { model.begin { await $0.open(url) } } else { services.open(url) }
    }

    private func chooseVideo() { chooseFile(open) }

    private func chooseFile(_ action: @escaping (URL) -> Void) {
        if let url = AppServices.askForVideo() { action(url) }
    }

    /// Los atajos de una sola tecla no deben actuar mientras se escribe ni con un diálogo delante.
    private func watchKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window, event.window === window, window.attachedSheet == nil, !(window.firstResponder is NSText) else { return event }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard flags.isSubset(of: .shift), let characters = event.characters,
                  let command = AppCommand.matching(characters: characters, shift: flags.contains(.shift)) else {
                if event.keyCode == 53, model.showsShortcuts { model.showsShortcuts = false; return nil }
                return event
            }
            if event.isARepeat, !command.repeats { return nil }
            guard model.isEnabled(command) else { return event }
            model.perform(command)
            return nil
        }
    }
}

private extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}

private struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in found(view.window) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

extension FocusedValues {
    @Entry var editor: EditorModel?
}
