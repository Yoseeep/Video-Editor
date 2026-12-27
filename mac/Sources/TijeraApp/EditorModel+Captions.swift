import AVFoundation
import TijeraCore
import TijeraMedia

typealias Transcribe = @Sendable (AVAsset, Locale, @escaping @Sendable (TranscriptionStep) -> Void) async throws -> [Word]

enum CaptionPhase: Equatable {
    case idle
    case working(TranscriptionStep)
    case failed(String)
    case nothingHeard
}

/// Qué se hace con los subtítulos al exportar.
enum CaptionExport: String, CaseIterable {
    case none, burnedIn, file, both
    var burnsIn: Bool { self == .burnedIn || self == .both }
    var writesFile: Bool { self == .file || self == .both }
}

extension EditorModel {
    // MARK: Generar

    /// Escucha el vídeo entero, sin tener en cuenta los cortes, y las tomas que se hayan regrabado. Mientras tanto se puede seguir editando.
    func generateCaptions() {
        guard phase == .ready, let asset else { return }
        commitDraft()
        let previous = captionTask, language = captionLanguage
        previous?.cancel()
        captionPhase = .working(.listening(0))
        let lineLength = CaptionRenderer.lineLength(for: videoSize)
        captionTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                var words = try await self.words(in: asset, language), heard: Set<UUID> = []
                // También las que se acepten mientras tanto.
                while let take = audibleTakes.first(where: { !heard.contains($0.id) }) {
                    heard.insert(take.id)
                    words = words.replacing(take.range, with: try await self.words(in: take, language))
                }
                try Task.checkCancellation()
                asksLater = false
                guard !words.isEmpty else { captionPhase = .nothingHeard; return }
                commitDraft()
                changeCaptions { track in
                    track = CaptionTrack(language: language, captions: CaptionBuilder.build(words, lineLength: lineLength), style: track?.style ?? CaptionStyle())
                    // Quien los genera quiere verlos.
                    track?.style.isVisible = true
                }
                selectedCaption = nil
                captionPhase = .idle
            } catch {
                if !Task.isCancelled { captionPhase = .failed(describe(error)) }
            }
        }
    }

    private func words(in asset: AVAsset, _ language: String) async throws -> [Word] {
        // Un vídeo abierto se puede leer desde varios hilos.
        nonisolated(unsafe) let asset = asset
        return try await transcribe(asset, Locale(identifier: language)) { [weak self] step in
            Task { @MainActor in if case .working = self?.captionPhase { self?.captionPhase = .working(step) } }
        }
    }

    /// Lo que se dice en una toma, con los tiempos del vídeo.
    func words(in take: Take, _ language: String) async throws -> [Word] {
        guard let audioFolder else { return [] }
        return try await words(in: AVURLAsset(url: audioFolder.appending(path: take.file)), language).compactMap { word in
            let start = max(word.range.start - take.offset + take.range.start, take.range.start)
            let end = min(word.range.end - take.offset + take.range.start, take.range.end)
            return end > start ? Word(text: word.text, range: TimeRange(start: start, end: end)) : nil
        }
    }

    private var audibleTakes: [Take] { audio?.tracks.filter { !$0.isRemoved && !$0.isMuted }.flatMap(\.takes) ?? [] }

    func cancelCaptions() {
        captionTask?.cancel()
        if case .working = captionPhase { captionPhase = .idle }
    }

    /// Espera a que termine o se cancele la transcripción en marcha.
    func settleCaptions() async {
        await captionTask?.value
    }

    // MARK: Idioma

    func loadCaptionLanguages() async {
        guard captionLanguages.isEmpty else { return }
        captionLanguages = await Transcriber.languages().map { $0.identifier(.bcp47) }
        if captions == nil { captionLanguage = Self.bestLanguage(for: Locale.preferredLanguages, in: captionLanguages) }
    }

    /// El primero de sus idiomas que se pueda transcribir; si no hay ninguno, español.
    static func bestLanguage(for preferred: [String], in available: [String]) -> String {
        func code(_ identifier: String) -> Substring { identifier.prefix { $0 != "-" } }
        for language in preferred + ["es-ES"] {
            if available.contains(language) { return language }
            let similar = available.filter { code($0) == code(language) }
            let usual = ["es-ES", "en-US"].first(where: similar.contains)
            if let found = usual ?? similar.first { return found }
        }
        return available.first ?? "es-ES"
    }

    // MARK: Corregir

    var isTyping: Bool { captionDraft != nil }
    /// Mientras se vuelve a generar no se corrige nada: se perdería al terminar.
    var canEditCaptions: Bool { if case .working = captionPhase { false } else { true } }

    /// El tramo del subtítulo elegido, si se está viendo el panel.
    var captionRange: TimeRange? {
        showsCaptions && canEditCaptions ? captions?.captions.first { $0.id == selectedCaption }?.range : nil
    }

    func editCaptions(_ change: (inout CaptionTrack) -> Void) {
        changeCaptions { if $0 != nil { change(&$0!) } }
    }

    func type(_ text: String, in id: UUID) {
        guard canEditCaptions else { return }
        if captionDraft?.id != id { commitDraft() }
        // Entrar y salir de un campo sin tocarlo no es escribir.
        if captionDraft == nil, captions?.captions.first(where: { $0.id == id })?.text == text { return }
        captionDraft = (id, text)
    }

    /// Convierte lo escrito en un paso que se puede deshacer.
    func commitDraft() {
        guard let draft = captionDraft else { return }
        captionDraft = nil
        editCaptions { $0.setText(draft.id, draft.text) }
    }

    /// Cambia el aspecto. Arrastrar un control o elegir un color da muchos valores seguidos: cuentan como un solo paso.
    func editStyle(_ part: PartialKeyPath<CaptionStyle>, _ change: (inout CaptionStyle) -> Void) {
        guard canEditCaptions else { return }
        commitDraft()
        changeCaptions(merging: part) { if $0 != nil { change(&$0!.style) } }
    }

    /// Coloca los subtítulos donde se han soltado sobre el vídeo.
    func moveCaptions(to place: CaptionStyle.Place) {
        guard canEditCaptions else { return }
        commitDraft()
        editCaptions { $0.style.move(to: place) }
    }

    func selectCaption(_ id: UUID) {
        if captionDraft?.id != id { commitDraft() }
        guard let caption = captions?.captions.first(where: { $0.id == id }) else { return }
        // Con dos cosas elegidas no se sabría sobre cuál actúan los atajos.
        selection = nil
        selectedCaption = id
        seek(to: caption.range.start)
    }

    func setCaptionRange(_ id: UUID, start: Double? = nil, end: Double? = nil) {
        guard canEditCaptions else { return }
        commitDraft()
        guard let range = captions?.captions.first(where: { $0.id == id })?.range else { return }
        let new = TimeRange(start: start ?? range.start, end: min(end ?? range.end, review.duration))
        // Más corto que esto no se podría leer ni volver a agarrar.
        guard new.duration >= 0.1 else { return }
        editCaptions { $0.setRange(id, new) }
    }

    /// Por dónde se partiría el subtítulo elegido.
    var splitTime: Double? {
        guard captionRange != nil, let selectedCaption else { return nil }
        return captions?.splitTime(of: selectedCaption, near: position)
    }

    func splitCaption() {
        guard let selectedCaption, let splitTime else { return }
        editCaptions { $0.split(selectedCaption, at: splitTime) }
    }

    func mergeCaption() {
        guard let selectedCaption else { return }
        editCaptions { $0.merge(selectedCaption) }
    }

    func deleteCaption() {
        guard let selectedCaption, let index = captions?.captions.firstIndex(where: { $0.id == selectedCaption }) else { return }
        editCaptions { $0.remove(selectedCaption) }
        let left = captions?.captions ?? []
        self.selectedCaption = left.isEmpty ? nil : left[min(index, left.count - 1)].id
    }

    /// Después de deshacer, lleva a lo que ha cambiado.
    func selectChangedCaption(from old: CaptionTrack?) {
        guard let new = captions?.captions, let old = old?.captions else { selectedCaption = nil; return }
        if let changed = new.first(where: { !old.contains($0) }) {
            selectCaption(changed.id)
        } else if !new.contains(where: { $0.id == selectedCaption }) {
            selectedCaption = nil
        }
    }

    // MARK: Exportar

    /// Los subtítulos que quedan después de los cortes, aunque estén ocultos.
    var uncutCaptions: [ShownCaption] { captions?.shown(in: finalMap) ?? [] }

    /// Los que saldrán en el resultado.
    var finalCaptions: [ShownCaption] { captions?.style.isVisible == true ? uncutCaptions : [] }

    var captionOutput: CaptionOutput? {
        guard let captions, captionExport != .none else { return nil }
        return CaptionOutput(captions: finalCaptions, style: captions.style, burnsIn: captionExport.burnsIn, writesFile: captionExport.writesFile)
    }

    /// El `.srt` que ya existe y habría que sustituir al guardar ahí el vídeo.
    func captionFileInTheWay(of video: URL) -> URL? {
        guard captionExport.writesFile, !finalCaptions.isEmpty else { return nil }
        let file = Exporter.captionFile(for: video)
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
