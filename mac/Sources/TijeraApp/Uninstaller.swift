import AppKit
import TijeraMedia

/// Quita todo lo que la app deja en la Biblioteca. Solo toca rutas exactas con su identificador.
struct Uninstaller {
    let home: URL
    let bundleID: String

    var paths: [URL] {
        ["Application Support/\(bundleID)", "Caches/\(bundleID)", "HTTPStorages/\(bundleID)",
         "Preferences/\(bundleID).plist", "Saved Application State/\(bundleID).savedState"]
            .map { home.appending(path: "Library/\($0)") }
    }

    /// Los informes que macOS guarda si la app se cierra de golpe. Están en carpetas compartidas con las demás apps,
    /// así que se comprueba a quién pertenece cada uno.
    var crashReports: [URL] {
        func files(in folder: String) -> [URL] {
            (try? FileManager.default.contentsOfDirectory(at: home.appending(path: "Library/\(folder)"), includingPropertiesForKeys: nil)) ?? []
        }
        let reports = (files(in: "Logs/DiagnosticReports") + files(in: "Logs/DiagnosticReports/Retired")).filter { file in
            file.lastPathComponent.hasPrefix("Tijera-") && file.pathExtension == "ips"
                && (try? String(contentsOf: file, encoding: .utf8))?.contains("\"bundleID\":\"\(bundleID)\"") == true
        }
        let records = files(in: "Application Support/CrashReporter").filter { $0.lastPathComponent.wholeMatch(of: /Tijera_[0-9A-F-]{36}\.plist/) != nil }
        return reports + records
    }

    /// Primero la app: si no se puede mover, por ejemplo porque se abrió desde el instalador, se pregunta antes de borrar nada.
    /// Devuelve `false` si al final no se ha quitado nada.
    /// Los permisos van antes porque macOS solo los olvida mientras aún conoce la app. Si no puede, no impide desinstalar.
    @MainActor func run(resetPermissions: () throws -> Void = {}, moveApp: () async throws -> Void, removeDataAnyway: () -> Bool,
                        releaseVoices: () async -> Void = {}) async throws -> Bool {
        try? resetPermissions()
        do {
            try await moveApp()
        } catch {
            guard removeDataAnyway() else { return false }
        }
        await releaseVoices()
        try removeData()
        return true
    }

    /// Quita la app de la lista de permisos del micrófono.
    func forgetMicrophone() throws {
        let process = try Process.run(URL(filePath: "/usr/bin/tccutil"), arguments: ["reset", "Microphone", bundleID])
        process.waitUntilExit()
    }

    func removeData() throws {
        for path in paths + crashReports where FileManager.default.fileExists(atPath: path.path) {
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
            """#, "tijera", String(pid), forget] + (paths + crashReports).map(\.path)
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
                guard try await uninstaller.run(
                    resetPermissions: uninstaller.forgetMicrophone,
                    moveApp: { _ = try await NSWorkspace.shared.recycle([Bundle.main.bundleURL]) },
                    removeDataAnyway: confirmOnlyData,
                    // Las guarda macOS, no la app: solo se le puede decir que ya no hacen falta.
                    releaseVoices: Transcriber.releaseModels
                ) else { return }
                try uninstaller.scheduleFinalCleanup(afterExitOf: ProcessInfo.processInfo.processIdentifier)
                UserDefaults.standard.removePersistentDomain(forName: AppServices.bundleID)
                NSApp.terminate(nil)
            } catch {
                let failure = NSAlert(error: error)
                failure.messageText = L("uninstall.failed", error.localizedDescription)
                failure.runModal()
            }
        }
    }

    @MainActor private static func confirmOnlyData() -> Bool {
        let alert = NSAlert()
        alert.messageText = L("uninstall.title")
        alert.informativeText = L("uninstall.onlyData")
        alert.addButton(withTitle: L("button.cancel"))
        alert.addButton(withTitle: L("button.delete")).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
}
