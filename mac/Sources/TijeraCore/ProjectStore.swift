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

    /// STUB
    public func find(sourcePath: String, stamp: SourceStamp?) -> Project? { find(sourcePath: sourcePath) }
    public func sweep() {}

    public func find(sourcePath: String) -> Project? {
        list().first { $0.project.sourcePath == sourcePath }?.project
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
