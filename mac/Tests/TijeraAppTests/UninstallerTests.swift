import Foundation
import Testing
@testable import TijeraApp

@Suite final class UninstallerTests {
    let home = FileManager.default.temporaryDirectory.appending(path: "tijera-home-\(UUID().uuidString)")
    let id = "io.github.yoseeep.tijera"
    deinit { try? FileManager.default.removeItem(at: home) }

    private var library: URL { home.appending(path: "Library") }
    private var uninstaller: Uninstaller { Uninstaller(home: home, bundleID: id) }

    private func create(_ path: String) throws -> URL {
        let url = home.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test func removesEveryKnownPath() throws {
        let own = try ["Application Support/\(id)/Trabajos/a/project.json", "Caches/\(id)/c", "HTTPStorages/\(id)/h",
                       "Preferences/\(id).plist", "Saved Application State/\(id).savedState/s"].map { try create("Library/" + $0) }
        let other = try ["Application Support/\(id)2/a", "Preferences/\(id).otra.plist", "Preferences/com.apple.finder.plist"].map { try create("Library/" + $0) }
        try uninstaller.removeData()
        #expect(own.allSatisfy { !exists($0) })
        #expect(other.allSatisfy(exists))
        let left = try FileManager.default.subpathsOfDirectory(atPath: library.path).filter { $0.contains(id) }
        #expect(left.count == 3, "\(left)")
    }

    @Test func removesItsCrashReportsOnly() throws {
        let logs = "Library/Logs/DiagnosticReports", crashes = "Library/Application Support/CrashReporter"
        let header = #"{"app_name":"Tijera","bundleID":"io.github.yoseeep.tijera"}"#
        let own = [try create("\(logs)/Tijera-2026-12-25-130000.ips"), try create("\(logs)/Retired/Tijera-2026-12-24-130000.ips")]
        for report in own { try Data(header.utf8).write(to: report) }
        let record = try create("\(crashes)/Tijera_0A1B2C3D-0000-1111-2222-333344445555.plist")
        // Otra app con el mismo nombre, y otra que solo empieza igual.
        let others = [try create("\(logs)/Tijera-2026-12-23-130000.ips"), try create("\(logs)/Safari-2026-12-25-130000.ips"), try create("\(crashes)/Tijeras_0A1B2C3D-0000-1111-2222-333344445555.plist")]
        try Data(header.replacingOccurrences(of: id, with: "com.otra.tijera").utf8).write(to: others[0])
        try uninstaller.removeData()
        #expect(!own.contains(where: exists) && !exists(record))
        #expect(others.allSatisfy(exists))
    }

    @Test func missingPathsAreFine() throws {
        try uninstaller.removeData()
    }

    @Test func neverTouchesExports() throws {
        let video = try create("Movies/\(id).mp4")
        try uninstaller.removeData()
        #expect(exists(video))
        #expect(uninstaller.paths.allSatisfy { $0.path.hasPrefix(library.path + "/") && $0.lastPathComponent.hasPrefix(id) })
    }

    @Test func cleansFilesRewrittenOnExit() async throws {
        let app = Process()
        app.executableURL = URL(filePath: "/bin/sleep")
        app.arguments = ["60"]
        try app.run()
        try uninstaller.scheduleFinalCleanup(afterExitOf: app.processIdentifier)
        // macOS vuelve a escribir las preferencias mientras la app se cierra.
        let rewritten = try create("Library/Preferences/\(id).plist"), neighbour = try create("Library/Preferences/\(id)2.plist")
        try await Task.sleep(for: .seconds(1))
        #expect(exists(rewritten)) // mientras la app vive, no se toca nada
        app.terminate()
        app.waitUntilExit()
        for _ in 0..<50 where exists(rewritten) { try await Task.sleep(for: .milliseconds(200)) }
        #expect(!exists(rewritten))
        #expect(exists(neighbour))
    }

    private struct CannotMove: Error {}

    @Test @MainActor func givesUpTheVoicesOnlyIfItGoesAhead() async throws {
        var released = 0
        _ = try await uninstaller.run(moveApp: { throw CannotMove() }, removeDataAnyway: { false }, releaseVoices: { released += 1 })
        #expect(released == 0)
        _ = try await uninstaller.run(moveApp: {}, removeDataAnyway: { false }, releaseVoices: { released += 1 })
        #expect(released == 1)
    }

    /// macOS solo olvida el permiso mientras la app sigue en su sitio.
    @Test @MainActor func forgetsTheMicrophonePermission() async throws {
        var steps: [String] = []
        _ = try await uninstaller.run(resetPermissions: { steps.append("permiso"); throw CannotMove() },
                                      moveApp: { steps.append("app") }, removeDataAnyway: { false })
        #expect(steps == ["permiso", "app"])
    }

    @Test @MainActor func canStillRemoveDataWhenTheAppCannotBeMoved() async throws {
        let work = try create("Library/Application Support/\(id)/Trabajos/a/project.json")
        #expect(try await !uninstaller.run(moveApp: { throw CannotMove() }, removeDataAnyway: { false }))
        #expect(exists(work))
        #expect(try await uninstaller.run(moveApp: { throw CannotMove() }, removeDataAnyway: { true }))
        #expect(!exists(work))
    }

    @Test @MainActor func doesNotAskWhenTheAppCanBeMoved() async throws {
        let work = try create("Library/Application Support/\(id)/Trabajos/a/project.json")
        #expect(try await uninstaller.run(moveApp: {}, removeDataAnyway: { Issue.record("no debe preguntar"); return false }))
        #expect(!exists(work))
    }
}
