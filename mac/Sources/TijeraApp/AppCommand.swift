import SwiftUI
import TijeraMedia

/// Una pulsación de teclado. Los símbolos se escriben igual en todos los idiomas.
struct KeyStroke: Hashable {
    var character: Character
    var command = false
    var shift = false
}

/// Todas las acciones con atajo. Botones, menús, barra inferior y panel de atajos salen de aquí.
enum AppCommand: String, CaseIterable, Identifiable {
    case playPause, toggleOriginal, previous, next, cut, keep, cutAll, previewJoin, markStart, markEnd, markRange, deselect, toggleCaptions, showCaptions, splitCaption, mergeCaption, deleteCaption, separate, improveMusic, divideVoice, nextTrack, soloTrack, muteTrack, eraseInTrack, removeTrack, record, removeTake, undo, redo, export, showShortcuts

    var id: Self { self }
    var title: String { L("command.\(rawValue)") }

    /// Dejar la tecla pulsada solo repite los movimientos: así no se decide sobre silencios que nadie ha mirado.
    var repeats: Bool { self == .previous || self == .next }

    var key: KeyStroke {
        switch self {
        case .playPause: KeyStroke(character: " ")
        case .previous: KeyStroke(character: "\u{F700}")
        case .next: KeyStroke(character: "\u{F701}")
        case .cut: KeyStroke(character: "c")
        case .keep: KeyStroke(character: "d")
        case .cutAll: KeyStroke(character: "c", shift: true)
        case .markStart: KeyStroke(character: "i")
        case .markEnd: KeyStroke(character: "f")
        case .markRange: KeyStroke(character: "m")
        case .deselect: KeyStroke(character: "\u{1B}")
        case .previewJoin: KeyStroke(character: "e")
        case .toggleOriginal: KeyStroke(character: "o")
        case .toggleCaptions: KeyStroke(character: "s")
        case .showCaptions: KeyStroke(character: "s", shift: true)
        case .splitCaption: KeyStroke(character: "d", command: true)
        case .mergeCaption: KeyStroke(character: "j", command: true)
        case .deleteCaption: KeyStroke(character: "\u{8}", command: true, shift: true)
        case .separate: KeyStroke(character: "v")
        case .improveMusic: KeyStroke(character: "v", shift: true)
        case .divideVoice: KeyStroke(character: "p")
        case .nextTrack: KeyStroke(character: "t")
        case .soloTrack: KeyStroke(character: "a")
        case .muteTrack: KeyStroke(character: "x")
        case .eraseInTrack: KeyStroke(character: "\u{8}")
        case .removeTrack: KeyStroke(character: "\u{8}", shift: true)
        case .record: KeyStroke(character: "r")
        case .removeTake: KeyStroke(character: "r", shift: true)
        case .undo: KeyStroke(character: "z", command: true)
        case .redo: KeyStroke(character: "z", command: true, shift: true)
        case .export: KeyStroke(character: "e", command: true)
        case .showShortcuts: KeyStroke(character: "?")
        }
    }

    var keyLabel: String {
        let name = switch key.character {
        case " ": L("key.space")
        case "\u{1B}": "Esc"
        case "\u{8}": "⌫"
        case "\u{F700}": "↑"
        case "\u{F701}": "↓"
        default: String(key.character).uppercased()
        }
        return (key.shift ? "⇧" : "") + (key.command ? "⌘" : "") + name
    }

    /// Las que se enseñan en los menús y en la lista de atajos.
    static let offered = allCases.filter { $0 != .improveMusic || MusicImprover.isPublished }

    static func matching(characters: String, command: Bool = false, shift: Bool = false) -> AppCommand? {
        guard var character = characters.lowercased().first else { return nil }
        // La tecla de borrar llega con otro código.
        if character == "\u{7F}" { character = "\u{8}" }
        // En muchos teclados «?» se escribe con Mayúsculas.
        let stroke = KeyStroke(character: character, command: command, shift: shift && character != "?")
        return allCases.first { $0.key == stroke }
    }
}
