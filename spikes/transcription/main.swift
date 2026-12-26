// Prueba desechable: qué ofrece el transcriptor de macOS. Uso: transcribir <idioma> <audio>...
import AVFoundation
import Speech

@main struct Spike {
    static func main() async {
        print("SpeechTranscriber disponible: \(SpeechTranscriber.isAvailable)")
        let supported = await SpeechTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
        print("Idiomas SpeechTranscriber (\(supported.count)): \(supported.joined(separator: " "))")
        let dictation = await DictationTranscriber.supportedLocales.map { $0.identifier(.bcp47) }.sorted()
        print("Idiomas DictationTranscriber (\(dictation.count)): \(dictation.joined(separator: " "))")
        let arguments = CommandLine.arguments.dropFirst()
        guard let language = arguments.first else { return }
        for path in arguments.dropFirst() {
            for useDictation in [false, true] {
                do { try await transcribe(URL(filePath: path), language, useDictation) } catch { print("FALLO \(useDictation ? "dictado" : "transcriptor"): \(error)") }
            }
        }
    }

    static func transcribe(_ url: URL, _ language: String, _ useDictation: Bool) async throws {
        print("--- \(url.lastPathComponent) \(useDictation ? "DictationTranscriber" : "SpeechTranscriber")")
        let wanted = Locale(identifier: language), clock = ContinuousClock()
        let file = try AVAudioFile(forReading: url)
        let duration = Double(file.length) / file.processingFormat.sampleRate
        if useDictation {
            guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) else { return print("idioma no admitido") }
            let module = DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation], reportingOptions: [], attributeOptions: [.audioTimeRange])
            try await install(module)
            let start = clock.now
            async let texts = module.results.reduce(into: [AttributedString]()) { $0.append($1.text) }
            try await run(module, file)
            show(try await texts, duration, clock.now - start)
        } else {
            guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { return print("idioma no admitido") }
            let module = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
            try await install(module)
            let start = clock.now
            async let texts = module.results.reduce(into: [AttributedString]()) { $0.append($1.text) }
            try await run(module, file)
            show(try await texts, duration, clock.now - start)
        }
    }

    static func install(_ module: any SpeechModule) async throws {
        print("estado: \(await AssetInventory.status(forModules: [module]))")
        let start = ContinuousClock.now
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
            print("modelo instalado en \(ContinuousClock.now - start)")
        }
    }

    static func run(_ module: any SpeechModule, _ file: AVAudioFile) async throws {
        let analyzer = SpeechAnalyzer(modules: [module])
        if let last = try await analyzer.analyzeSequence(from: file) { try await analyzer.finalizeAndFinish(through: last) } else { await analyzer.cancelAndFinishNow() }
    }

    static func show(_ texts: [AttributedString], _ duration: Double, _ time: Duration) {
        print("MEDIDA \(duration) s de audio en \(time)")
        for text in texts {
            print("TEXTO \(String(text.characters))")
            print("TRAMOS " + text.runs.map { run in
                let range = run.audioTimeRange
                return "[\(String(text[run.range].characters))|\(range.map { String(format: "%.2f-%.2f", $0.start.seconds, $0.end.seconds) } ?? "-")]"
            }.joined())
        }
    }
}
