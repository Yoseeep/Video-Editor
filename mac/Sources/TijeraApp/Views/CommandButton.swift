import SwiftUI

/// Botón que siempre enseña su atajo.
struct CommandButton: View {
    let command: AppCommand
    let model: EditorModel
    var tint: Color?
    /// Un nombre más corto, cuando el sitio ya dice de qué se trata.
    var title: String?

    var body: some View {
        Button { model.perform(command) } label: {
            HStack(spacing: 6) {
                Text(title ?? command.title)
                KeyCap(command.keyLabel)
            }
        }
        .tint(tint)
        .disabled(!model.isEnabled(command))
        .help("\(command.title) (\(command.keyLabel))")
        .accessibilityLabel(command.title)
        .fixedSize()
    }
}

struct KeyCap: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(label)
            .font(.caption.monospaced())
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.quaternary, in: .rect(cornerRadius: 4))
            .accessibilityHidden(true)
    }
}
