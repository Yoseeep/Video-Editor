import SwiftUI
import TijeraCore
import TijeraMedia
import UniformTypeIdentifiers

/// Lo que comparten todas las ventanas.
@MainActor
final class AppServices {
    static let bundleID = "io.github.yoseeep.tijera"
    static let shared = AppServices()

    let folder = URL.applicationSupportDirectory.appending(path: bundleID, directoryHint: .isDirectory)
    var store: ProjectStore { ProjectStore(root: folder.appending(path: "Trabajos", directoryHint: .isDirectory)) }
    var converterFolder: URL { folder.appending(path: "Conversor", directoryHint: .isDirectory) }
    /// Lo mejorado con el modelo no lo necesita: se puede borrar cuando se quiera.
    var modelsFolder: URL { folder.appending(path: "Modelos", directoryHint: .isDirectory) }
    let openWork = OpenWork()
    var openWindow: ((URL) -> Void)?
    /// Los vídeos abiertos, para guardarlos al salir.
    let models = NSHashTable<EditorModel>.weakObjects()

    private init() {
        store.sweep()
        // Las ayudas al pasar el puntero salen antes de lo normal. Solo en memoria: no guarda ninguna preferencia.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 400])
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AppServices.shared.finish() }
        }
    }

    /// Primero se guarda todo: la limpieza borra los sonidos que ningún trabajo guardado menciona.
    private func finish() {
        models.allObjects.forEach { $0.stop() }
        store.sweep()
    }

    func open(_ url: URL) {
        if !openWork.reveal(url) { openWindow?(url) }
    }

    static func askForVideo() -> URL? {
        let panel = NSOpenPanel()
        // Algunos formatos, como MKV, no tienen un tipo conocido en macOS: se permite cualquier archivo.
        panel.allowsOtherFileTypes = true
        panel.canChooseDirectories = false
        return panel.runModal() == .OK ? panel.url : nil
    }
}

@main
struct TijeraApp: App {
    var body: some Scene {
        WindowGroup(for: URL.self) { $url in
            EditorView(services: .shared, initial: url)
                .modifier(WindowOpener())
        }
        .defaultSize(width: 1_080, height: 760)
        .commands { EditorCommands() }
    }
}

private struct WindowOpener: ViewModifier {
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content
            .onAppear { AppServices.shared.openWindow = { openWindow(value: $0) } }
    }
}

private struct EditorCommands: Commands {
    @FocusedValue(\.editor) private var model

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button(L("button.open")) {
                guard let url = AppServices.askForVideo() else { return }
                if let model, model.acceptsNewVideo { model.begin { await $0.open(url) } } else { AppServices.shared.open(url) }
            }
                .keyboardShortcut("o")
            item(.export)
        }
        CommandGroup(after: .appSettings) {
            if MusicImprover.isInstalled(in: AppServices.shared.modelsFolder) {
                Button(L("menu.removeMusicModel", Int64(MusicImprover.downloadBytes).formatted(.byteCount(style: .file)))) { try? MusicImprover.remove(from: AppServices.shared.modelsFolder) }
            }
            if SpeakerFinder.isInstalled(in: AppServices.shared.modelsFolder) {
                Button(L("menu.removeSpeakerModel", Int64(SpeakerFinder.downloadBytes).formatted(.byteCount(style: .file)))) { try? SpeakerFinder.remove(from: AppServices.shared.modelsFolder) }
            }
            Button(L("menu.uninstall")) { Uninstaller.confirmAndRun() }
        }
        CommandGroup(replacing: .undoRedo) {
            item(.undo)
            item(.redo)
        }
        CommandMenu(L("menu.edit")) {
            // Los atajos de una tecla los atiende la ventana; aquí se muestran junto al nombre.
            ForEach([AppCommand.playPause, .toggleOriginal, .previous, .next, .cut, .keep, .cutAll, .previewJoin, .markStart, .markEnd, .markRange, .deselect, .toggleCaptions, .showCaptions, .showShortcuts]) { command in
                Button("\(command.title)  (\(command.keyLabel))") { model?.perform(command) }
                    .disabled(model?.isEnabled(command) != true)
            }
            Divider()
            ForEach([AppCommand.separate, .improveMusic, .divideVoice, .nextTrack, .soloTrack, .muteTrack, .eraseInTrack, .removeTrack, .record, .removeTake].filter(AppCommand.offered.contains)) { command in
                Button("\(title(of: command))  (\(command.keyLabel))") { model?.perform(command) }
                    .disabled(model?.isEnabled(command) != true)
            }
            Divider()
            item(.splitCaption)
            item(.mergeCaption)
            item(.deleteCaption)
        }
    }

    /// Estas órdenes se deshacen con la misma tecla.
    private func title(of command: AppCommand) -> String {
        if command == .separate, let model { return model.separationTitle }
        if command == .divideVoice, model?.isDivided == true { return L("speakers.undo") }
        if command == .improveMusic, model?.hasFineMusic == true { return L("music.undo") }
        return command.title
    }

    private func item(_ command: AppCommand) -> some View {
        Button(command.title) { model?.perform(command) }
            .keyboardShortcut(KeyEquivalent(command.key.character), modifiers: command.key.shift ? [.command, .shift] : .command)
            .disabled(model?.isEnabled(command) != true)
    }
}
