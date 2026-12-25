import SwiftUI
import TijeraCore

struct WelcomeView: View {
    let model: EditorModel
    let store: ProjectStore
    let openWork: OpenWork
    let openVideo: () -> Void
    @State private var recents: [(project: Project, bytes: Int)] = []
    @State private var deleting: Project?
    @State private var isInUse = false

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 12) {
                Image(systemName: "film.stack").font(.system(size: 44)).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(L("welcome.title")).font(.title2.bold())
                Text(L("welcome.subtitle")).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
                Button(action: openVideo) { HStack(spacing: 6) { Text(L("button.open")); KeyCap("⌘O") } }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity)
            .padding(36)
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 2, dash: [8, 6])) }
            if !recents.isEmpty { list }
        }
        .padding(28)
        .frame(maxWidth: 720, maxHeight: .infinity)
        .onAppear(perform: reload)
        .alert(L("welcome.inUse"), isPresented: $isInUse) {}
        .confirmationDialog(L("welcome.delete.title", deleting.map(name) ?? ""), isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } }, presenting: deleting) { project in
            Button(L("button.delete"), role: .destructive) { try? store.delete(project.id); reload() }
        } message: { _ in Text(L("welcome.delete.message")) }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("welcome.recents")).font(.headline)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(recents, id: \.project.id) { item in
                        HStack {
                            Button { model.begin { await $0.open(project: item.project) } } label: {
                                HStack {
                                    Text(name(item.project)).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(item.project.updatedAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
                                    Text(Int64(item.bytes).formatted(.byteCount(style: .file))).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            Button { if openWork.contains(item.project.id) { isInUse = true } else { deleting = item.project } } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("\(L("button.delete")) \(name(item.project))")
                                .help(L("button.delete"))
                        }
                        .padding(8)
                        .background(.quinary, in: .rect(cornerRadius: 6))
                    }
                }
            }
            .frame(maxHeight: 220)
        }
    }

    private func name(_ project: Project) -> String { URL(filePath: project.sourcePath).lastPathComponent }
    private func reload() { recents = store.list() }
}
