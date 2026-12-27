import Foundation
import Testing
@testable import TijeraApp

@Suite struct AppCommandTests {
    @Test func shortcutsAreUnique() {
        #expect(Set(AppCommand.allCases.map(\.key)).count == AppCommand.allCases.count)
    }

    @Test func holdingAKeyOnlyRepeatsMovement() {
        #expect(AppCommand.allCases.filter(\.repeats) == [.previous, .next])
    }

    @Test func keysFindTheirCommand() {
        #expect(AppCommand.matching(characters: " ") == .playPause)
        #expect(AppCommand.matching(characters: "c") == .cut)
        #expect(AppCommand.matching(characters: "C", shift: true) == .cutAll)
        #expect(AppCommand.matching(characters: "C") == .cut) // Bloq Mayús activado
        #expect(AppCommand.matching(characters: "?", shift: true) == .showShortcuts)
        #expect(AppCommand.matching(characters: "z", command: true) == .undo)
        #expect(AppCommand.matching(characters: "z", command: true, shift: true) == .redo)
        #expect(AppCommand.matching(characters: "\u{F700}") == .previous)
        #expect(AppCommand.matching(characters: "\u{1B}") == .deselect)
        #expect(AppCommand.matching(characters: "i") == .markStart && AppCommand.matching(characters: "f") == .markEnd)
        #expect(AppCommand.matching(characters: "\u{7F}") == .eraseInTrack && AppCommand.matching(characters: "\u{7F}", shift: true) == .removeTrack)
        #expect(AppCommand.matching(characters: "k") == nil)
        #expect(AppCommand.matching(characters: "c", command: true) == nil)
    }

    private func strings(_ language: String) throws -> [String: String] {
        let url = try #require(Bundle.module.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language))
        return try #require(NSDictionary(contentsOf: url) as? [String: String])
    }

    @Test func bothLanguagesHaveEveryText() throws {
        let spanish = try strings("es"), english = try strings("en")
        #expect(Set(spanish.keys) == Set(english.keys))
        #expect(!spanish.values.contains("") && !english.values.contains(""))
        for command in AppCommand.allCases { #expect(spanish["command.\(command.rawValue)"] != nil, "\(command)") }
        // Cada texto que pide el código existe.
        let sources = URL(filePath: #filePath).appending(path: "../../../Sources/TijeraApp").standardized
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            for match in try String(contentsOf: file, encoding: .utf8).matches(of: /\bL\("([a-z][A-Za-z.]+)"/) {
                #expect(spanish[String(match.1)] != nil, "Falta \(match.1) en \(file.lastPathComponent)")
            }
        }
    }

    @Test func timesReadNaturally() {
        let spanish = Locale(identifier: "es_ES")
        #expect(formatTime(21.44, locale: spanish) == "0:21,4")
        #expect(formatTime(3_725.0, tenths: false, locale: spanish) == "1:02:05")
        #expect(formatTime(59.96, locale: spanish) == "1:00,0")
        #expect(formatTime(59.96, tenths: false, locale: spanish) == "1:00")
    }
}
