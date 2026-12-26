import SwiftUI
import TijeraCore

/// Lo que se puede hacer con el tramo seleccionado y con el vídeo entero.
struct SegmentBar: View {
    @Bindable var model: EditorModel
    @State private var showsAdvanced = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Con una toma en el tramo hay más botones de los que caben en una ventana pequeña.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    selected
                    Spacer(minLength: 12)
                    actions
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) { selected }
                    HStack(spacing: 10) { actions }
                }
            }
            HStack(spacing: 10) {
                if model.envelope != nil { sensitivity }
                CommandButton(command: .cutAll, model: model)
                Spacer(minLength: 12)
                Text(model.outputDuration > 0
                     ? L("editor.duration", formatTime(model.review.duration, tenths: false), formatTime(model.outputDuration, tenths: false))
                     : L("editor.nothingLeft"))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                CommandButton(command: .export, model: model)
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    @ViewBuilder private var selected: some View {
        status
        if model.isEnabled(.deselect) {
            Button { model.perform(.deselect) } label: { HStack(spacing: 5) { Image(systemName: "xmark"); KeyCap(AppCommand.deselect.keyLabel) } }
                .accessibilityLabel(AppCommand.deselect.title)
                .help("\(AppCommand.deselect.title) (\(AppCommand.deselect.keyLabel))")
                .fixedSize()
        }
    }

    @ViewBuilder private var actions: some View {
        if model.markedRange != nil {
            if model.currentTrack != nil {
                CommandButton(command: .eraseInTrack, model: model, title: model.isMarkErased ? L("track.restore") : model.showsTracks ? nil : L("track.erase.single"))
                if model.isEnabled(.removeTake) { CommandButton(command: .removeTake, model: model) }
                CommandButton(command: .record, model: model)
            }
            CommandButton(command: .markRange, model: model, tint: .red)
        } else {
            CommandButton(command: .previewJoin, model: model)
            CommandButton(command: .cut, model: model, tint: .red)
            CommandButton(command: .keep, model: model, tint: .green)
        }
    }

    @ViewBuilder private var status: some View {
        if let marked = model.markedRange {
            Text(L("editor.marked", formatTime(marked.start), formatTime(marked.end)) + (model.showsTracks ? " · " + model.name(of: model.currentTrack!.id) : "")).monospacedDigit()
        } else if let segment = model.selectedSegment, let index = model.review.segments.firstIndex(of: segment) {
            HStack(spacing: 8) {
                Label(L("decision.\(segment.decision.rawValue)"), systemImage: icon(segment.decision))
                    .foregroundStyle(Color(nsColor: TimelineNSView.color(segment.decision)))
                    .fontWeight(.semibold)
                Text(L(segment.isManual ? "editor.manual" : "editor.silence", index + 1, model.review.segments.count))
                Text(L("editor.range", formatTime(segment.range.start), formatTime(segment.range.end)))
                    .foregroundStyle(.secondary)
            }
            .monospacedDigit()
            .lineLimit(1)
        } else {
            Text(model.envelope == nil ? L("editor.noAudio") : model.review.segments.isEmpty ? L("editor.none") : L("editor.nothingSelected"))
                .foregroundStyle(.secondary)
        }
    }

    private var sensitivity: some View {
        HStack(spacing: 8) {
            Text(L("editor.sensitivity")).fixedSize()
            Slider(value: $model.settings.thresholdDB, in: -80 ... -10) { EmptyView() }
                .labelsHidden()
                .frame(width: 140)
                .accessibilityLabel(L("editor.sensitivity"))
                .help("\(L("editor.sensitivity.less")) ← → \(L("editor.sensitivity.more"))")
            Button { showsAdvanced.toggle() } label: { Image(systemName: "slider.horizontal.3") }
                .help(L("advanced.title"))
                .accessibilityLabel(L("advanced.title"))
                .popover(isPresented: $showsAdvanced) { AdvancedSettings(settings: $model.settings) }
        }
    }

    private func icon(_ decision: Decision) -> String {
        switch decision {
        case .pending: "questionmark.circle"
        case .cut: "scissors"
        case .keep: "checkmark.circle"
        }
    }
}

struct AdvancedSettings: View {
    @Binding var settings: SilenceSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("advanced.title")).font(.headline)
            row(L("advanced.minimum"), $settings.minimumDuration, 0.2...3)
            row(L("advanced.margin"), $settings.margin, 0...1)
        }
        .padding()
        .frame(width: 300)
    }

    private func row(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        Stepper(value: value, in: range, step: 0.1) {
            HStack {
                Text(title)
                Spacer()
                Text(L("advanced.seconds", value.wrappedValue.formatted(.number.precision(.fractionLength(1))))).monospacedDigit()
            }
        }
    }
}
