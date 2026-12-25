import Foundation

/// Huella rápida del contenido de un vídeo: su tamaño y lo que hay al principio y al final.
public struct SourceStamp: Codable, Equatable, Sendable {
    let size: UInt64
    let hash: UInt64

    /// `nil` si no se puede leer.
    public init?(of url: URL) {
        let part = 65_536
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let size = try? file.seekToEnd() else { return nil }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325 // FNV-1a
        for offset in [0, size > UInt64(part) ? size - UInt64(part) : 0] {
            guard (try? file.seek(toOffset: offset)) != nil, let data = try? file.read(upToCount: part) ?? Data() else { return nil }
            for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        }
        self.size = size
        self.hash = hash
    }
}
