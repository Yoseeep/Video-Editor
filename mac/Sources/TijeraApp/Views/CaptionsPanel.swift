import SwiftUI
import TijeraCore
import TijeraMedia

/// Generar, corregir y dar estilo a los subtítulos, con el vídeo a la vista.
struct CaptionsPanel: View {
    static let width = 340.0

    @Bindable var model: EditorModel
    @State private var needsDownload = false
    @State private var asksToReplace = false
    @FocusState private var focused: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if let track = model.captions {
                list(track)
                Divider()
                actions
                styleControls(track.style)
            } else {
                Text(L("captions.empty")).foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(16)
        .frame(width: Self.width)
        .task { await model.loadCaptionLanguages() }
        .task(id: model.captionLanguage) { needsDownload = await Transcriber.needsDownload(Locale(identifier: model.captionLanguage)) }
        .onChange(of: focused) { _, id in
            if let id { model.selectCaption(id) } else { model.commitDraft() }
        }
        .alert(L("captions.replace.title"), isPresented: $asksToReplace) {
            Button(L("captions.regenerate"), role: .destructive) { model.generateCaptions() }
            Button(L("button.cancel"), role: .cancel) {}
        } message: {
            Text(L("captions.replace.message"))
        }
    }

    // MARK: Generar

    @ViewBuilder private var header: some View {
        HStack {
            Text(L("captions.title")).font(.headline)
            Spacer()
            Button { model.perform(.toggleCaptions) } label: { HStack(spacing: 5) { Image(systemName: "xmark"); KeyCap(AppCommand.toggleCaptions.keyLabel) } }
                .accessibilityLabel(L("captions.close"))
                .help(L("captions.close"))
        }
        if case .working(let step) = model.captionPhase {
            VStack(alignment: .leading, spacing: 6) {
                switch step {
                case .downloading(let value):
                    Text(L("captions.downloading", Int(value * 100))).monospacedDigit()
                    ProgressView(value: value)
                case .listening(let value):
                    Text(L("captions.listening", Int(value * 100))).monospacedDigit()
                    ProgressView(value: value)
                }
                Button(L("button.cancel")) { model.cancelCaptions() }
            }
        } else {
            Picker(L("captions.language"), selection: $model.captionLanguage) {
                ForEach(languages, id: \.self) { Text(name(of: $0)).tag($0) }
            }
            Button(L(model.captions == nil ? "captions.generate" : "captions.regenerate")) {
                if model.captions?.hasCorrections == true { asksToReplace = true } else { model.generateCaptions() }
            }
            .modifier(Prominent(isOn: model.captions == nil))
            .disabled(model.envelope == nil)
            if model.envelope == nil {
                note(L("error.noAudio"))
            } else if case .failed(let message) = model.captionPhase {
                note(message, icon: "exclamationmark.triangle")
            } else if model.captionPhase == .nothingHeard {
                note(L("captions.nothingHeard"), icon: "waveform.slash")
            } else if model.captions == nil {
                note(L("captions.private") + (needsDownload ? " " + L("captions.firstTime") : ""))
            }
        }
    }

    private var languages: [String] {
        model.captionLanguages.contains(model.captionLanguage) ? model.captionLanguages : [model.captionLanguage] + model.captionLanguages
    }

    private func name(of language: String) -> String {
        let name = Transcriber.name(of: Locale(identifier: language))
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private func note(_ text: String, icon: String? = nil) -> some View {
        Group {
            if let icon { Label(text, systemImage: icon).foregroundStyle(.orange) } else { Text(text).foregroundStyle(.secondary) }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Corregir

    private func list(_ track: CaptionTrack) -> some View {
        let visible = Set(model.finalCaptions.map(\.id))
        return ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(track.captions) { caption in
                        row(caption, isCut: !visible.contains(caption.id)).id(caption.id)
                    }
                }
            }
            .onChange(of: model.shownCaption?.id) { _, id in
                if model.isPlaying, focused == nil, let id { scroll.scrollTo(id) }
            }
            .onChange(of: model.selectedCaption) { _, id in
                if let id { scroll.scrollTo(id) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ caption: Caption, isCut: Bool) -> some View {
        let isSelected = model.selectedCaption == caption.id
        let time = L("editor.range", formatTime(caption.range.start), formatTime(caption.range.end))
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(time).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                if isCut { Label(L("captions.cut"), systemImage: "scissors").font(.caption).foregroundStyle(.secondary) }
            }
            .accessibilityHidden(true)
            TextField("", text: Binding { model.captionDraft?.id == caption.id ? model.captionDraft!.text : caption.text } set: { model.type($0, in: caption.id) }, axis: .vertical)
                .textFieldStyle(.plain)
                .focused($focused, equals: caption.id)
                .onSubmit { focused = nil }
                .onExitCommand { focused = nil }
                .accessibilityLabel(isCut ? "\(time), \(L("captions.cut"))" : time)
            if isSelected {
                HStack(spacing: 12) {
                    stepper(L("captions.start"), caption.range.start) { model.setCaptionRange(caption.id, start: $0) }
                    stepper(L("captions.end"), caption.range.end) { model.setCaptionRange(caption.id, end: $0) }
                }
                .font(.caption)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(isCut ? 0.55 : 1)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 6))
        .overlay {
            if model.shownCaption?.id == caption.id { RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 1.5) }
        }
        .contentShape(.rect)
        .onTapGesture { focused = nil; model.selectCaption(caption.id) }
    }

    private func stepper(_ title: String, _ value: Double, set: @escaping (Double) -> Void) -> some View {
        Stepper { Text("\(title) \(formatTime(value))").monospacedDigit() } onIncrement: { set(value + 0.1) } onDecrement: { set(value - 0.1) }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                CommandButton(command: .splitCaption, model: model)
                CommandButton(command: .deleteCaption, model: model)
            }
            CommandButton(command: .mergeCaption, model: model)
        }
        .controlSize(.small)
    }

    // MARK: Estilo

    private func styleControls(_ style: CaptionStyle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker(L("captions.size"), selection: binding(\.size, style)) {
                ForEach(CaptionStyle.Size.allCases, id: \.self) { Text(L("captions.size.\($0.rawValue)")).tag($0) }
            }
            Picker(L("captions.position"), selection: binding(\.position, style)) {
                ForEach(CaptionStyle.Position.allCases, id: \.self) { Text(L("captions.position.\($0.rawValue)")).tag($0) }
            }
            Toggle(L("captions.background"), isOn: binding(\.hasBackground, style))
        }
        .pickerStyle(.segmented)
    }

    private func binding<Value>(_ path: WritableKeyPath<CaptionStyle, Value>, _ style: CaptionStyle) -> Binding<Value> {
        Binding { style[keyPath: path] } set: { value in model.editCaptions { $0.style[keyPath: path] = value } }
    }
}

private struct Prominent: ViewModifier {
    let isOn: Bool
    func body(content: Content) -> some View {
        if isOn { content.buttonStyle(.borderedProminent) } else { content.buttonStyle(.bordered) }
    }
}
