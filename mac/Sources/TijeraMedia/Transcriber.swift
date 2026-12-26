import AVFoundation
import Speech
import TijeraCore

public enum TranscriptionStep: Equatable, Sendable {
    case downloading(Double)
    case listening(Double)
}

/// Convierte la voz de un vídeo en palabras con su tiempo, sin salir del Mac.
///
/// Usa el transcriptor general de Apple y, si el Mac o el idioma no lo admiten, el de dictado.
/// Los modelos los descarga y guarda macOS, que los comparte con otras apps.
public enum Transcriber {
    /// Los idiomas que se pueden usar en este Mac, ordenados por su nombre.
    public static func languages() async -> [Locale] {
        let all = await SpeechTranscriber.supportedLocales + DictationTranscriber.supportedLocales
        var seen = Set<String>()
        // Estos se escriben sin espacios entre palabras, y todavía no se saben repartir en subtítulos.
        let unspaced = ["ja", "zh", "yue"]
        return all.filter { !unspaced.contains($0.language.languageCode?.identifier ?? "") && seen.insert($0.identifier(.bcp47)).inserted }
            .sorted { name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending }
    }

    public static func name(of language: Locale) -> String {
        Locale.current.localizedString(forIdentifier: language.identifier) ?? language.identifier(.bcp47)
    }

    public static func needsDownload(_ language: Locale) async -> Bool {
        guard let engine = await Engine.make(for: language) else { return false }
        return await AssetInventory.status(forModules: [engine.module]) != .installed
    }

    /// Renuncia a los modelos descargados. macOS los borra más adelante si nadie más los usa.
    public static func releaseModels() async {
        for locale in await AssetInventory.reservedLocales { _ = await AssetInventory.release(reservedLocale: locale) }
    }

    /// Las palabras de las pistas que suenan, en el tiempo del vídeo original.
    public static func words(of asset: AVAsset, language: Locale,
                             progress: @escaping @Sendable (TranscriptionStep) -> Void) async throws -> [Word] {
        let tracks = try await TrackSelection.tracks(of: asset, .audio)
        guard !tracks.isEmpty else { throw MediaError.noAudio }
        guard let engine = await Engine.make(for: language) else { throw MediaError.languageUnavailable }
        try await install(engine.module, progress: progress)
        try Task.checkCancellation()

        progress(.listening(0))
        let duration = max(try await asset.load(.duration).seconds, 0.01)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [engine.module]) else {
            throw MediaError.languageUnavailable
        }
        let audio = try AudioFeed(asset: asset, tracks: tracks, format: format)
        let analyzer = SpeechAnalyzer(modules: [engine.module])
        do {
            return try await withTaskCancellationHandler {
                async let texts = engine.texts { if $0.isFinite { progress(.listening(min(max($0 / duration, 0), 1))) } }
                do {
                    if let end = try await analyzer.analyzeSequence(AsyncStream { await audio.next() }) {
                        try await analyzer.finalizeAndFinish(through: end)
                    } else {
                        await analyzer.cancelAndFinishNow()
                    }
                    try audio.check()
                } catch {
                    // Sin esto, quien espera los textos no terminaría nunca.
                    await analyzer.cancelAndFinishNow()
                    throw error
                }
                let result = words(from: try await texts)
                try Task.checkCancellation()
                return result
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            try Task.checkCancellation()
            throw error is MediaError ? error : MediaError.transcriptionFailed(error.localizedDescription)
        }
    }

    private static func install(_ module: any SpeechModule, progress: @escaping @Sendable (TranscriptionStep) -> Void) async throws {
        do {
            guard let request = try await installationRequest(for: module) else { return }
            progress(.downloading(0))
            // Solo se consulta, algo que `Progress` permite desde cualquier hilo.
            nonisolated(unsafe) let state = request.progress
            let monitor = Task {
                while !Task.isCancelled {
                    progress(.downloading(state.fractionCompleted))
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { monitor.cancel() }
            try await withTaskCancellationHandler { try await request.downloadAndInstall() } onCancel: { state.cancel() }
        } catch {
            try Task.checkCancellation()
            throw MediaError.modelDownloadFailed
        }
    }

    private static func installationRequest(for module: any SpeechModule) async throws -> AssetInstallationRequest? {
        do {
            return try await AssetInventory.assetInstallationRequest(supporting: [module])
        } catch {
            // Cada app puede reservar unos pocos idiomas: si están todos ocupados, se deja libre el primero.
            let reserved = await AssetInventory.reservedLocales
            guard reserved.count >= AssetInventory.maximumReservedLocales, let first = reserved.first else { throw error }
            _ = await AssetInventory.release(reservedLocale: first)
            return try await AssetInventory.assetInstallationRequest(supporting: [module])
        }
    }

    // MARK: Del texto a las palabras

    private struct Token {
        var text = ""
        var start: Double?
        var end: Double?
        var isPunctuation: Bool { !text.contains { $0.isLetter || $0.isNumber || $0.isSymbol } }
    }

    /// Separa los textos en palabras. La puntuación suelta va con su palabra y nada sin tiempo se pierde.
    static func words(from texts: [AttributedString]) -> [Word] {
        var words: [Word] = []
        var prefix = ""
        for token in texts.flatMap(tokens) {
            if token.isPunctuation {
                if words.isEmpty || token.text.allSatisfy({ "¿¡([{«“‘\"".contains($0) }) { prefix += token.text } else { words[words.count - 1].text += token.text }
            } else if let start = token.start, let end = token.end {
                let from = max(start, words.last?.range.end ?? 0)
                words.append(Word(text: prefix + token.text, range: TimeRange(start: from, end: max(end, from + 0.01))))
                prefix = ""
            } else if words.isEmpty {
                prefix += token.text + " "
            } else {
                words[words.count - 1].text += " " + prefix + token.text
                prefix = ""
            }
        }
        if !prefix.isEmpty, !words.isEmpty { words[words.count - 1].text += prefix }
        return words
    }

    private static func tokens(in text: AttributedString) -> [Token] {
        var tokens: [Token] = []
        var current = Token()
        for run in text.runs {
            let characters = Array(text[run.range].characters)
            let time = run.audioTimeRange.flatMap { $0.start.isNumeric && $0.duration.isNumeric ? $0 : nil }
            for (index, character) in characters.enumerated() {
                if character.isWhitespace {
                    if !current.text.isEmpty { tokens.append(current) }
                    current = Token()
                    continue
                }
                current.text.append(character)
                // El tiempo de un signo suelto no dice cuándo se pronuncia nada.
                guard let time, character.isLetter || character.isNumber || character.isSymbol else { continue }
                let share = time.duration.seconds / Double(characters.reversed().drop(while: \.isWhitespace).count)
                let start = time.start.seconds + Double(index) * share
                current.start = min(current.start ?? start, start)
                current.end = max(current.end ?? 0, start + share)
            }
        }
        if !current.text.isEmpty { tokens.append(current) }
        return tokens
    }
}

/// Uno de los dos motores de Apple, con la misma forma de usarse.
private struct Engine: Sendable {
    let module: any SpeechModule
    /// Los textos definitivos, en orden. Avisa de hasta qué segundo se ha escuchado.
    let texts: @Sendable (_ heard: @escaping @Sendable (Double) -> Void) async throws -> [AttributedString]

    static func make(for language: Locale) async -> Engine? {
        if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language) {
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return Engine(module: module) { heard in
                try await module.results.reduce(into: []) { $0.append($1.text); heard($1.range.end.seconds) }
            }
        }
        if let locale = await DictationTranscriber.supportedLocale(equivalentTo: language) {
            let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return Engine(module: module) { heard in
                try await module.results.reduce(into: []) { $0.append($1.text); heard($1.range.end.seconds) }
            }
        }
        return nil
    }
}

/// Lee el sonido del vídeo por partes, según lo va pidiendo el motor.
// Todo se usa solo desde `queue`.
private final class AudioFeed: @unchecked Sendable {
    private let reader: AVAssetReader
    private let output: AVAssetReaderAudioMixOutput
    private let format: AVAudioFormat
    // Leer bloquea el hilo, así que no se hace en los de Swift.
    private let queue = DispatchQueue(label: "tijera.transcripcion", qos: .userInitiated)
    private var isStarted = false
    private var expected: CMTimeValue?

    init(asset: AVAsset, tracks: [AVAssetTrack], format: AVAudioFormat) throws {
        self.format = format
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: format.settings)
        reader.add(output)
    }

    deinit { reader.cancelReading() }

    func next() async -> AnalyzerInput? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.read()) }
        }
    }

    /// El motor ve un error de lectura como el final del sonido: aquí se distingue.
    func check() throws {
        let (status, error) = queue.sync { (reader.status, reader.error) }
        if status == .failed { throw MediaError.unreadable(error?.localizedDescription ?? "") }
    }

    private func read() -> AnalyzerInput? {
        if !isStarted {
            isStarted = true
            guard reader.startReading() else { return nil }
        }
        while let sample = output.copyNextSampleBuffer() {
            let count = sample.numSamples
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { continue }
            buffer.frameLength = AVAudioFrameCount(count)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList) == noErr else { continue }
            let rate = CMTimeScale(format.sampleRate)
            var start = CMTimeValue((sample.presentationTimeStamp.seconds * format.sampleRate).rounded())
            // Un redondeo no debe parecer un hueco ni un solape.
            if let expected, abs(start - expected) < CMTimeValue(rate / 100) || start < expected { start = expected }
            expected = start + CMTimeValue(count)
            return AnalyzerInput(buffer: buffer, bufferStartTime: CMTime(value: max(start, 0), timescale: rate))
        }
        return nil
    }
}
