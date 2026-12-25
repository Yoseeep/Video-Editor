public enum MediaError: Error, Equatable {
    case unreadable(String)
    case noVideo
    case sourceMissing
    /// Los cortes se llevan el vídeo entero.
    case nothingLeft
    case wouldOverwriteSource
    case cannotWrite
    case conversionFailed(String)
    case downloadFailed
    case exportFailed(String)
}
