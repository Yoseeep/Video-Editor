import SwiftUI
import TijeraCore

/// Los pasos de una toma, en el sitio de los botones de los silencios para no tapar el vídeo.
struct TakeBar: View {
    let model: EditorModel

    var body: some View {
        HStack(spacing: 12) {
            switch model.takePhase {
            case .idle:
                EmptyView()
            case .countdown(let seconds):
                Label(L("take.countdown", seconds), systemImage: "mic").fontWeight(.semibold).monospacedDigit()
                Text(L(model.takeReplacesEverything ? "take.wholeSound" : "take.countdown.hint")).foregroundStyle(.secondary)
                Spacer(minLength: 12)
                button(L("button.cancel"), .deselect)
            case .recording(let elapsed):
                Label(L("take.recording"), systemImage: "record.circle").foregroundStyle(.red).fontWeight(.semibold)
                Text(L("take.elapsed", seconds(elapsed), seconds(model.takeRange?.duration ?? 0)))
                    .monospacedDigit()
                    .foregroundStyle(elapsed > (model.takeRange?.duration ?? 0) ? .orange : .secondary)
                Spacer(minLength: 12)
                button(L("button.cancel"), .deselect)
                button(L("take.stop"), .record).buttonStyle(.borderedProminent)
            case .review(let take, let extends):
                review(take, extends)
            case .failed(let message, let needsPermission):
                Label(message, systemImage: "mic.slash").lineLimit(2)
                Spacer(minLength: 12)
                if needsPermission {
                    Button(L("take.settings")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
                    }
                }
                Button { model.discardTake() } label: { HStack(spacing: 6) { Text(L("button.close")); KeyCap("Esc") } }
            }
        }
        .frame(minHeight: 60)
    }

    private func review(_ take: Take, _ extends: Bool?) -> some View {
        let isLonger = extends != nil || take.fit != .fits
        return VStack(alignment: .leading, spacing: 12) {
            if isLonger { fitting(take, extends) }
            HStack(spacing: 12) {
                if !isLonger { Label(L("take.review"), systemImage: "ear").fontWeight(.semibold) }
                Spacer(minLength: 0)
                button(L("take.listen"), .playPause)
                button(L("take.discard"), .deselect)
                button(L("take.repeat"), .record)
                Button { model.acceptTake() } label: { HStack(spacing: 6) { Text(L("take.accept")); KeyCap("↩") } }
                    .buttonStyle(.borderedProminent)
                    .disabled(!model.canAcceptTake)
                    .fixedSize()
            }
        }
    }

    private func fitting(_ take: Take, _ extends: Bool?) -> some View {
        HStack(spacing: 12) {
            Text(L("take.longer", seconds(take.length - (model.takeRange?.duration ?? 0)))).lineLimit(2)
            Picker("", selection: Binding { extends } set: { if let value = $0 { model.fitTake(extending: value) } }) {
                Text(L("take.trim")).tag(Bool?.some(false))
                Text(L("take.extend")).tag(Bool?.some(true))
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(L("take.extend.help"))
        }
    }

    private func button(_ title: String, _ command: AppCommand) -> some View {
        Button { model.perform(command) } label: { HStack(spacing: 6) { Text(title); KeyCap(command.keyLabel) } }
            .fixedSize()
    }

    private func seconds(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
}
