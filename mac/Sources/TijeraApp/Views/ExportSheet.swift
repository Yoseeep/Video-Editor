import SwiftUI
import UniformTypeIdentifiers

struct ExportSheet: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var state = Status.asking
    @State private var task: Task<Void, Never>?

    private enum Status: Equatable { case asking, exporting(Double), done(URL), failed(String) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch state {
            case .asking:
                Text(L("export.title")).font(.title3.bold())
                Text(L("export.duration", formatTime(model.outputDuration, tenths: false)))
                if model.review.pendingCount > 0 {
                    Label(model.review.pendingCount == 1 ? L("export.pending.one") : L("export.pending.many", model.review.pendingCount),
                          systemImage: "questionmark.circle")
                        .foregroundStyle(.orange)
                }
                if !model.canEditCaptions {
                    Label(L("export.captions.working"), systemImage: "captions.bubble").foregroundStyle(.orange)
                }
                if model.captions?.style.isVisible == false {
                    Label(L("export.captions.hidden"), systemImage: "eye.slash").foregroundStyle(.secondary)
                }
                if !model.finalCaptions.isEmpty {
                    Picker(L("export.captions"), selection: $model.captionExport) {
                        ForEach(CaptionExport.allCases, id: \.self) { Text(L("export.captions.\($0.rawValue)")).tag($0) }
                    }
                    if model.captionExport.burnsIn { Text(L("export.captions.slower")).font(.callout).foregroundStyle(.secondary) }
                }
                buttons { Button(L("export.save"), action: chooseDestination).keyboardShortcut(.defaultAction) }
            case .exporting(let progress):
                Text(L("export.progress", Int(progress * 100))).monospacedDigit()
                ProgressView(value: progress)
                HStack { Spacer(); Button(L("button.cancel"), role: .cancel) { task?.cancel() }.keyboardShortcut(.cancelAction) }
            case .done(let url):
                Label(L("export.done"), systemImage: "checkmark.circle.fill").font(.title3.bold())
                Text(url.lastPathComponent).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                buttons(cancel: L("button.close")) {
                    Button(L("export.reveal")) { NSWorkspace.shared.activateFileViewerSelecting([url]); dismiss() }
                        .keyboardShortcut(.defaultAction)
                }
            case .failed(let message):
                Label(L("export.failed"), systemImage: "exclamationmark.triangle").font(.title3.bold())
                Text(message).fixedSize(horizontal: false, vertical: true)
                buttons { Button(L("button.retry")) { state = .asking }.keyboardShortcut(.defaultAction) }
            }
        }
        .padding(20)
        .frame(width: 420)
        .interactiveDismissDisabled()
    }

    private func buttons(cancel: String = L("button.cancel"), @ViewBuilder _ action: () -> some View) -> some View {
        HStack {
            Spacer()
            Button(cancel, role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            action()
        }
    }

    private func confirmReplacing(_ file: URL) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("export.captions.replace.title", file.lastPathComponent)
        alert.informativeText = L("export.captions.replace.message")
        alert.addButton(withTitle: L("export.captions.replace.confirm")).hasDestructiveAction = true
        alert.addButton(withTitle: L("button.cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func chooseDestination() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = model.suggestedFileName
        panel.directoryURL = model.sourceURL?.deletingLastPathComponent()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // El panel solo pregunta por el vídeo.
        let captionFile = model.captionFileInTheWay(of: url)
        if let captionFile, !confirmReplacing(captionFile) { return }
        state = .exporting(0)
        task = Task {
            do {
                try await model.export(to: url, replacesCaptionFile: captionFile != nil) { value in
                    Task { @MainActor in if case .exporting = state { state = .exporting(value) } }
                }
                state = .done(url)
            } catch is CancellationError {
                state = .asking
            } catch {
                state = .failed(describe(error))
            }
        }
    }
}
