import SwiftUI

struct ShortcutsPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("shortcuts.title")).font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                ForEach(AppCommand.allCases) { command in
                    GridRow {
                        Text(command.title)
                        KeyCap(command.keyLabel).accessibilityHidden(false)
                    }
                }
            }
            Text(L("shortcuts.hint")).font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .shadow(radius: 12)
    }
}
