import Foundation

/// Guarda cada trabajo en su propia carpeta.
public final class ProjectStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    public func folder(for id: UUID) -> URL {
        root.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public func save(_ project: Project) throws {
        try FileManager.default.createDirectory(at: folder(for: project.id), withIntermediateDirectories: true)
        try JSONEncoder().encode(project).write(to: file(for: project.id), options: .atomic)
    }

    public func load(_ id: UUID) throws -> Project {
        try JSONDecoder().decode(Project.self, from: Data(contentsOf: file(for: id)))
    }

    /// Del más reciente al más antiguo. Un trabajo dañado se omite, pero no se borra.
    public func list() -> [(project: Project, bytes: Int)] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
            .compactMap { try? load($0) }
            .map { ($0, size(of: folder(for: $0.id))) }
            .sorted { $0.0.updatedAt > $1.0.updatedAt }
    }

    /// El trabajo de ese vídeo. Con `stamp`, se descarta si el contenido del archivo ya es otro.
    public func find(sourcePath: String, stamp: SourceStamp? = nil) -> Project? {
        list().map(\.project).first { $0.sourcePath == sourcePath && (stamp == nil || $0.stamp == nil || $0.stamp == stamp) }
    }

    /// Borra las conversiones que quedaron a medias, por ejemplo si se cerró la app. Un trabajo dañado no se toca.
    public func sweep() {
        let files = FileManager.default
        for folder in (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            guard let id = UUID(uuidString: folder.lastPathComponent) else { continue }
            guard files.fileExists(atPath: file(for: id).path) else { try? files.removeItem(at: folder); continue }
            guard let project = try? load(id) else { continue }
            for item in (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            where item.lastPathComponent.hasPrefix("convertido-") && item.lastPathComponent != project.convertedFile {
                try? files.removeItem(at: item)
            }
        }
    }

    public func delete(_ id: UUID) throws {
        try FileManager.default.removeItem(at: folder(for: id))
    }

    private func file(for id: UUID) -> URL {
        folder(for: id).appending(path: "project.json")
    }

    private func size(of folder: URL) -> Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        return files?.reduce(0) { total, item in
            total + (((item as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }) ?? 0)
        } ?? 0
    }
}
