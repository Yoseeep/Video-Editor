import Foundation

/// El trabajo guardado sobre un vídeo. Nunca contiene el vídeo original.
public struct Project: Codable, Identifiable, Equatable, Sendable {
    public let version: Int
    public let id: UUID
    public var sourcePath: String
    public var bookmark: Data
    /// Para no aplicar los cortes a otro vídeo guardado con el mismo nombre.
    public var stamp: SourceStamp?
    /// Nombre de la copia convertida dentro de la carpeta del trabajo, si hizo falta.
    public var convertedFile: String?
    public var settings: SilenceSettings
    public var review: ReviewState
    /// Falta en los trabajos guardados antes de que hubiera subtítulos.
    public var captions: CaptionTrack?
    /// Falta si nadie ha tocado las pistas de sonido.
    public var audio: AudioEdit?
    public var updatedAt: Date

    public init(id: UUID = UUID(), sourcePath: String, bookmark: Data, convertedFile: String? = nil,
                settings: SilenceSettings, review: ReviewState, updatedAt: Date = Date()) {
        version = 1
        self.id = id
        self.sourcePath = sourcePath
        self.bookmark = bookmark
        self.convertedFile = convertedFile
        self.settings = settings
        self.review = review
        self.updatedAt = updatedAt
    }
}
