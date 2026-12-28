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
            .frame(minWidth: 860, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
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
            .alert(L("take.captions.title"), isPresented: $model.asksToUpdateCaptions) {
                Button(L("take.captions.confirm")) { model.updateCaptionsOfLastTake() }.keyboardShortcut(.defaultAction)
                Button(L("take.captions.keep"), role: .cancel) {}
            } message: {
                Text(L("take.captions.message"))
            }
            .navigationTitle(model.sourceURL?.lastPathComponent ?? "Tijera")
            .focusedSceneValue(\.editor, model)
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first(where: \.isFileURL) else { return false }
                open(url)
                return true
            }
            .onOpenURL(perform: open)
            .task { if let initial { model.begin { await $0.open(initial) } } }
            .onAppear {
                watchKeys()
                services.models.add(model)
            }
            .onDisappear {
                if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
                keyMonitor = nil
                Task { await model.close() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.checkSource() }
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
        VStack(spacing: 12) {
            // El panel va junto al vídeo y no ensancha la ventana, que en una pantalla pequeña se saldría.
            HStack(spacing: 14) {
                video
                if model.showsCaptions { CaptionsPanel(model: model) }
            }
            controls
        }
        .padding(16)
    }

    private var video: some View {
        PlayerView(player: model.player, caption: model.shownCaption?.text, style: model.captions?.style ?? CaptionStyle(),
                   onMove: model.canEditCaptions ? { model.moveCaptions(to: $0) } : nil,
                   onLook: { if model.smartColorActs != $0 { model.smartColorActs = $0 } })
            .clipShape(.rect(cornerRadius: 8))
            .overlay {
                if case .countdown(let seconds) = model.takePhase {
                    Text("\(seconds)")
                        .font(.system(size: 110, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(radius: 12)
                        .accessibilityLabel(L("take.countdown", seconds))
                }
            }
            .overlay(alignment: .topLeading) {
                if case .recording = model.takePhase { badge(L("take.recording"), "record.circle", .red) }
                if model.isPreviewingJoin { badge(L("editor.previewing"), "ear", .purple) }
            }
    }

    @ViewBuilder private var controls: some View {
        HStack(spacing: 10) {
            Button { model.perform(.playPause) } label: { Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").frame(width: 16) }
                .accessibilityLabel(AppCommand.playPause.title)
                .help("\(AppCommand.playPause.title) (\(AppCommand.playPause.keyLabel))")
            Text("\(formatTime(model.shownTime.position)) / \(formatTime(model.shownTime.total))").monospacedDigit().lineLimit(1).fixedSize()
            ViewSwitch(showsOriginal: $model.showsOriginal, hasCuts: !model.review.cuts.isEmpty).disabled(model.takePhase.isBusy)
            KeyCap(AppCommand.toggleOriginal.keyLabel)
            CommandButton(command: .undo, model: model)
            CommandButton(command: .redo, model: model)
            Spacer()
            Text(L("editor.pending", model.review.pendingCount)).monospacedDigit().foregroundStyle(.secondary)
            Button { zoom(0.5) } label: { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel(L("timeline.zoomOut")).help(L("timeline.zoomOut"))
            Button { zoom(2) } label: { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel(L("timeline.zoomIn")).help(L("timeline.zoomIn"))
        }
        VStack(alignment: .leading, spacing: 5) {
            timeline
            HStack(spacing: 10) {
                Text(L("editor.markHint")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                SeparationControl(model: model)
            }
        }
        if model.takePhase == .idle { SegmentBar(model: model) } else { TakeBar(model: model) }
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

    @ViewBuilder private var timeline: some View {
        if model.showsTracks {
            let height = TimelineNSView.height(lanes: model.visibleTracks.count)
            ScrollViewReader { scroll in
                ScrollView {
                    HStack(spacing: 8) {
                        TrackHeaders(model: model).frame(width: 176).disabled(model.takePhase.isBusy)
                        TimelineView(model: model, geometry: $geometry)
                    }
                    .frame(height: height)
                }
                // Al cambiar de pista con el teclado, se ve la elegida.
                .onChange(of: model.currentTrack?.id) { _, id in if let id { withAnimation { scroll.scrollTo(id) } } }
            }
            .scrollDisabled(model.visibleTracks.count <= 3)
            // Caben la voz, la música y el ambiente sin quitarle mucho sitio al vídeo. Si hay más, asoma la siguiente.
            .frame(height: min(height, TimelineNSView.height(lanes: 3) + (model.visibleTracks.count > 3 ? 24 : 0)))
        } else {
            TimelineView(model: model, geometry: $geometry).frame(height: 110)
        }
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
            if model.takePhase != .idle, flags.isEmpty, model.takeKey(event.keyCode) { return nil }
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

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double { min(max(self, range.lowerBound), range.upperBound) }
}

/// Avisa de en qué ventana está, también si la ventana llega después: sin ella no funcionarían los atajos.
struct WindowReader: NSViewRepresentable {
    let found: (NSWindow?) -> Void

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.found = found
        return view
    }

    func updateNSView(_ view: Probe, context: Context) {}

    final class Probe: NSView {
        var found: (NSWindow?) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Fuera de la actualización de la vista, que es quien lo está moviendo.
            Task { found(window) }
        }
    }
}

extension FocusedValues {
    @Entry var editor: EditorModel?
}
