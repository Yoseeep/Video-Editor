import SwiftUI
import TijeraCore
import TijeraMedia

/// El nombre y los controles de cada pista, a la altura de su onda.
struct TrackHeaders: View {
    let model: EditorModel

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: TimelineNSView.labelHeight)
            ForEach(model.visibleTracks) { track in
                header(track).frame(height: TimelineNSView.laneHeight)
            }
        }
    }

    private func header(_ track: AudioTrack) -> some View {
        let name = model.name(of: track.id), isActive = track.id == model.currentTrack?.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if case .speaker = track.id {
                    SpeakerName(name: name, isActive: isActive) { model.rename(track.id, to: $0) }
                } else {
                    Text(name).fontWeight(isActive ? .semibold : .regular).lineLimit(1)
                }
                Spacer(minLength: 0)
                button(.soloTrack, isOn: model.solo == track.id, .yellow) { model.toggleSolo(track.id) }
                button(.muteTrack, isOn: track.isMuted, .red) { model.toggleMute(track.id) }
                Button { model.removeTrack(track.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .disabled(model.visibleTracks.count < 2)
                    .help("\(AppCommand.removeTrack.title) (\(AppCommand.removeTrack.keyLabel))")
                    .accessibilityLabel("\(AppCommand.removeTrack.title): \(name)")
            }
            HStack(spacing: 6) {
                Slider(value: Binding { track.volume } set: { model.setVolume($0, of: track.id) }, in: 0...2) { EmptyView() }
                    .labelsHidden()
                    .controlSize(.mini)
                    .accessibilityLabel(L("track.volume", name))
                Text(L("track.volume.value", Int((track.volume * 100).rounded())))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background(isActive ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture { model.activeTrack = track.id }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    /// La letra del botón es su atajo.
    private func button(_ command: AppCommand, isOn: Bool, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(command.keyLabel)
                .font(.caption.bold())
                .frame(width: 18, height: 16)
                .foregroundStyle(isOn ? .black : .primary)
                .background(isOn ? AnyShapeStyle(color) : AnyShapeStyle(.quaternary), in: .rect(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("\(command.title) (\(command.keyLabel))")
        .accessibilityLabel(command.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// El nombre de una persona, que se cambia con doble clic.
private struct SpeakerName: View {
    let name: String
    let isActive: Bool
    let rename: (String) -> Void
    @State private var draft: String?
    @FocusState private var isWriting: Bool

    var body: some View {
        if let draft {
            TextField(L("track.name"), text: Binding { draft } set: { self.draft = $0 })
                .textFieldStyle(.plain)
                .focused($isWriting)
                .onSubmit(finish)
                .onExitCommand { self.draft = nil }
                .onChange(of: isWriting) { if !isWriting { finish() } }
                .onAppear { isWriting = true }
        } else {
            Text(name).fontWeight(isActive ? .semibold : .regular).lineLimit(1)
                .onTapGesture(count: 2) { draft = name }
                .help(L("track.rename"))
                .accessibilityAction(named: L("track.rename")) { draft = name }
        }
    }

    private func finish() {
        guard let draft else { return }
        self.draft = nil
        rename(draft)
    }
}

/// Lo que hay que saber del sonido, o si no hay nada, cómo se marca un tramo.
struct SoundNotice: View {
    let model: EditorModel

    var body: some View {
        if case .failed(let message) = model.separation {
            Text(message).foregroundStyle(.red).lineLimit(2).help(message)
        } else if !model.missingVoices.isEmpty, !model.isSeparating {
            Text(L("separation.needed")).foregroundStyle(.orange).lineLimit(2).help(L("separation.needed"))
        } else {
            Text(L("editor.markHint")).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

/// Separar la voz, su progreso y volver atrás.
struct SeparationControl: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 8) {
            if model.audio?.hasRemovedTracks == true {
                Button(L("track.recover")) { model.editAudio { $0.restoreTracks() } }.disabled(model.takePhase.isBusy)
            }
            switch model.separation {
            case .working(let value): progress("separation.working", value)
            case .downloading(let value): progress("music.downloading", value)
            case .improving(let value): progress("music.working", value)
            case .findingSpeakers(let value): progress("speakers.working", value)
            // Lo que ha fallado lo dice `SoundNotice`, que tiene más sitio.
            case .failed, .idle: button
            }
        }
        .controlSize(.small)
        .alert(L("separation.title"), isPresented: $model.asksToSeparate) {
            Button(L("separation.confirm")) { model.separate() }.keyboardShortcut(.defaultAction)
            Button(L("button.cancel"), role: .cancel) {}
        } message: {
            Text(L("separation.message", Int64(model.separationBytes).formatted(.byteCount(style: .file))))
        }
        .alert(L("speakers.title"), isPresented: $model.asksToDivideVoice) {
            Button(L("speakers.download")) { model.divideVoice() }.keyboardShortcut(.defaultAction)
            Button(L("button.cancel"), role: .cancel) {}
        } message: {
            Text(L("speakers.message", Int64(SpeakerFinder.downloadBytes).formatted(.byteCount(style: .file))))
        }
        .alert(L("music.title"), isPresented: $model.asksToImproveMusic) {
            Button(L(model.musicModel.isInstalled() ? "music.confirm" : "music.download")) { model.improveMusic() }.keyboardShortcut(.defaultAction)
            Button(L("button.cancel"), role: .cancel) {}
        } message: {
            let size = Int64(model.fineMusicBytes).formatted(.byteCount(style: .file))
            Text(L("music.message", size) + (model.musicModel.isInstalled() ? "" : "\n\n" + L("music.message.download", Int64(MusicImprover.downloadBytes).formatted(.byteCount(style: .file)))))
        }
    }

    @ViewBuilder private func progress(_ text: String, _ value: Double) -> some View {
        ProgressView(value: value).frame(width: 90)
        Text(L(text, Int(value * 100))).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        Button(L("button.cancel")) { model.cancelSeparation() }
    }

    @ViewBuilder private var button: some View {
        if model.isSplit, model.missingVoices.isEmpty {
            CommandButton(command: .divideVoice, model: model, title: model.isDivided ? L("speakers.undo") : nil)
            CommandButton(command: .improveMusic, model: model, title: model.hasFineMusic ? L("music.undo") : nil)
        }
        if model.currentTrack != nil {
            CommandButton(command: .separate, model: model, title: model.separationTitle)
        }
    }
}
