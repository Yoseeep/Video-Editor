import AppKit

/// Quita todo lo que la app deja en la Biblioteca. Solo toca rutas exactas con su identificador.
struct Uninstaller {
    let home: URL
    let bundleID: String

    var paths: [URL] {
        ["Application Support/\(bundleID)", "Caches/\(bundleID)", "HTTPStorages/\(bundleID)",
         "Preferences/\(bundleID).plist", "Saved Application State/\(bundleID).savedState"]
            .map { home.appending(path: "Library/\($0)") }
    }

    @MainActor func run(moveApp: () async throws -> Void, removeDataAnyway: () -> Bool) async throws -> Bool {
        do { try await moveApp() } catch { return false }
        try removeData()
        return true
    }

    func removeData() throws {
        for path in paths where FileManager.default.fileExists(atPath: path.path) {
            try FileManager.default.removeItem(at: path)
        }
    }

    /// macOS puede volver a escribir las preferencias al cerrar la app, así que se repite la limpieza cuando ya ha terminado.
    func scheduleFinalCleanup(afterExitOf pid: Int32) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // macOS guarda las preferencias en memoria y puede volver a escribirlas: hay que pedirle que las olvide antes de borrar.
        let forget = home.standardizedFileURL == URL.homeDirectory.standardizedFileURL ? bundleID : ""
        process.arguments = ["-c", #"""
            pid=$1; domain=$2; shift 2
            while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
            for wait in 1 3 6; do
              sleep "$wait"
              [ -n "$domain" ] && /usr/bin/defaults delete "$domain" >/dev/null 2>&1
              rm -rf -- "$@"
            done
            """#, "tijera", String(pid), forget] + paths.map(\.path)
        try process.run()
    }

    @MainActor static func confirmAndRun() {
        let alert = NSAlert()
        alert.messageText = L("uninstall.title")
        alert.informativeText = L("uninstall.message")
        alert.addButton(withTitle: L("button.cancel"))
        alert.addButton(withTitle: L("uninstall.confirm")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        Task {
            let uninstaller = Uninstaller(home: .homeDirectory, bundleID: AppServices.bundleID)
            do {
                // Primero la app: si no se puede mover, no se pierde ningún trabajo.
                _ = try await NSWorkspace.shared.recycle([Bundle.main.bundleURL])
                try uninstaller.scheduleFinalCleanup(afterExitOf: ProcessInfo.processInfo.processIdentifier)
                UserDefaults.standard.removePersistentDomain(forName: AppServices.bundleID)
                try uninstaller.removeData()
                NSApp.terminate(nil)
            } catch {
                let failure = NSAlert(error: error)
                failure.messageText = L("uninstall.failed", error.localizedDescription)
                failure.runModal()
            }
        }
    }
}
