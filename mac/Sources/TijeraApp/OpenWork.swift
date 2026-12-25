import Foundation
import TijeraCore

/// Los trabajos abiertos en todas las ventanas. Evita que dos ventanas editen el mismo y una borre lo que hizo la otra.
@MainActor
final class OpenWork {
    private struct Window { weak var model: EditorModel? }
    private var windows: [Window] = []

    func add(_ model: EditorModel) {
        windows.removeAll { $0.model == nil || $0.model === model }
        windows.append(Window(model: model))
    }

    func remove(_ model: EditorModel) {
        windows.removeAll { $0.model == nil || $0.model === model }
    }

    func contains(_ id: UUID) -> Bool { find(id: id, url: nil) != nil }

    /// Trae al frente la ventana que ya tiene ese vídeo. Devuelve `false` si no hay ninguna.
    func reveal(_ url: URL, id: UUID? = nil, except model: EditorModel? = nil) -> Bool {
        guard let other = find(id: id, url: url, except: model) else { return false }
        other.bringToFront()
        return true
    }

    private func find(id: UUID?, url: URL?, except model: EditorModel? = nil) -> EditorModel? {
        let path = url?.resolvingSymlinksInPath().path
        return windows.lazy.compactMap(\.model).first {
            $0 !== model && !$0.acceptsNewVideo && ($0.projectID == id && id != nil || $0.sourceURL?.resolvingSymlinksInPath().path == path && path != nil)
        }
    }
}
