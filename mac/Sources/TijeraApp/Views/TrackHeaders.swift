import SwiftUI
import TijeraCore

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
                Text(name).fontWeight(isActive ? .semibold : .regular).lineLimit(1)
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

/// Separar la voz, su progreso y volver atrás.
struct SeparationControl: View {
    @Bindable var model: EditorModel

    var body: some View {
        HStack(spacing: 8) {
            if model.audio?.hasRemovedTracks == true {
                Button(L("track.recover")) { model.editAudio { $0.restoreTracks() } }.disabled(model.takePhase.isBusy)
            }
            switch model.separation {
            case .working(let value):
                ProgressView(value: value).frame(width: 90)
                Text(L("separation.working", Int(value * 100))).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                Button(L("button.cancel")) { model.cancelSeparation() }
            case .failed(let message):
                Text(message).foregroundStyle(.red).lineLimit(1).help(message)
                button
            case .idle:
                button
            }
        }
        .controlSize(.small)
        .alert(L("separation.title"), isPresented: $model.asksToSeparate) {
            Button(L("separation.confirm")) { model.separate() }.keyboardShortcut(.defaultAction)
            Button(L("button.cancel"), role: .cancel) {}
        } message: {
            Text(L("separation.message", Int64(model.separationBytes).formatted(.byteCount(style: .file))))
        }
    }

    @ViewBuilder private var button: some View {
        if model.currentTrack != nil {
            CommandButton(command: .separate, model: model, title: model.isSplit ? L("track.join") : nil)
        }
    }
}
