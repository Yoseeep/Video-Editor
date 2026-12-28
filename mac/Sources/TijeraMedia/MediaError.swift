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
    case noAudio
    case languageUnavailable
    case modelDownloadFailed
    /// Descargado, pero no se ha podido colocar en su carpeta.
    case modelNotSaved
    case speakersFailed(String)
    case transcriptionFailed(String)
    /// Ya hay un `.srt` con ese nombre y nadie ha dicho que se sustituya.
    case captionFileExists
    /// El vídeo sí se ha guardado.
    case captionFileFailed
    case separationFailed(String)
    case diskFull
    case microphoneDenied
    /// No hay ninguno, o se ha desconectado.
    case noMicrophone
    case recordingFailed(String)
}
