import Foundation

/// Una palabra dicha en el vídeo, con su puntuación pegada y sin espacios alrededor.
public struct Word: Codable, Equatable, Sendable {
    public var text: String
    public var range: TimeRange

    public init(text: String, range: TimeRange) {
        self.text = text
        self.range = range
    }
}

/// Un subtítulo, con los tiempos del vídeo original.
public struct Caption: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public internal(set) var range: TimeRange
    public internal(set) var words: [Word]
    /// Si no es `nil`, el usuario lo ha corregido y manda sobre las palabras.
    public internal(set) var correctedText: String?

    init(range: TimeRange, words: [Word], correctedText: String? = nil) {
        id = UUID()
        self.range = range
        self.words = words
        self.correctedText = correctedText
    }

    public var text: String { correctedText ?? words.map(\.text).joined(separator: " ") }
}
