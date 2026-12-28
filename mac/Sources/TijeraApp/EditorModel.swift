import AppKit
import AVFoundation
import Observation
import TijeraCore
import TijeraMedia

/// Lo que se edita y se puede deshacer.
struct Edit: Equatable {
    var review: ReviewState
    var captions: CaptionTrack?
    /// `nil` si el vídeo no tiene sonido.
    var audio: AudioEdit?
}

/// Estado de una ventana: un vídeo, sus silencios y la vista previa.
@MainActor @Observable
final class EditorModel {
    enum Phase: Equatable {
        case empty
        case needsConverter(bytes: Int)
        case downloading(Double)
        case converting(Double)
        case analyzing(Double)
        case ready
        case sourceMissing
        case failed(String)
    }

    private(set) var phase = Phase.empty
    /// El sonido en el que se buscan los silencios: el de la voz, si está separada.
    private(set) var envelope: LevelEnvelope?
    private(set) var sourceURL: URL?
    private(set) var isPlaying = false
    private var hasItem = false
    /// Posición de la reproducción en el tiempo del vídeo original.
    private(set) var position = 0.0 {
        didSet { updateShownCaption() }
    }
    private(set) var relocationFailed = false
    private(set) var isPreviewingJoin = false
    var selection: UUID?
    var markedRange: TimeRange? {
        didSet { if markedRange != nil { selection = nil } }
    }
    var showsShortcuts = false
    var showsExport = false
    var showsOriginal = false {
        didSet { if showsOriginal != oldValue { rebuildPreview() } }
    }
    var settings = SilenceSettings(thresholdDB: -40) {
        didSet { if settings != oldValue, phase == .ready { redetect(); scheduleSave() } }
    }

    // Subtítulos. Lo que hacen está en EditorModel+Captions.swift.
    var captionPhase = CaptionPhase.idle
    /// Código del idioma, como «es-ES».
    var captionLanguage = "es-ES"
    var captionLanguages: [String] = []
    var captionExport = CaptionExport.burnedIn
    var selectedCaption: UUID?
    var showsCaptions = false
    /// Si el color inteligente ha cambiado la letra que se ve ahora. `nil` si no hay ninguna a la vista.
    var smartColorActs: Bool?
    /// Lo que se está escribiendo en un subtítulo y aún no es un paso que se pueda deshacer.
    var captionDraft: (id: UUID, text: String)?
    /// Los subtítulos con los tiempos de lo que suena ahora en la vista previa.
    private(set) var previewCaptions: [ShownCaption] = []
    /// El que toca en la posición actual. Solo cambia al pasar de uno a otro, para no rehacer la lista en cada fotograma.
    private(set) var shownCaption: ShownCaption?
    /// Tamaño de la imagen tal como se ve, ya girada.
    private(set) var videoSize = CGSize.zero

    // Pistas de sonido. Lo que hacen está en EditorModel+Audio.swift.
    var separation = SeparationPhase.idle
    var asksToSeparate = false
    var asksToImproveMusic = false
    var asksToDivideVoice = false
    var activeTrack: TrackSource?
    /// La única que se escucha. No se guarda ni cambia lo que se exporta.
    var solo: TrackSource? {
        didSet { if solo != oldValue { refreshMix() } }
    }
    // Regrabar. Lo que hace está en EditorModel+Takes.swift.
    var takePhase = TakePhase.idle
    /// Los subtítulos de un tramo recién regrabado se pueden poner al día.
    var asksToUpdateCaptions = false
    /// La pregunta espera a que termine la transcripción en marcha.
    @ObservationIgnored var asksLater = false
    @ObservationIgnored var takeTask: Task<Void, Never>?
    @ObservationIgnored var takeRecorder: TakeRecorder?
    @ObservationIgnored var takeMark: Double?
    @ObservationIgnored var takeTarget: (track: TrackSource, range: TimeRange)?
    @ObservationIgnored var lastTake: (take: Take, result: Edit)?
    @ObservationIgnored let recording: Recording
    var trackEnvelopes: [TrackSource: LevelEnvelope] = [:]
    private var mixedEnvelope: LevelEnvelope?
    /// Las pistas de sonido del vídeo.
    private(set) var originalTracks: [Int32] = []

    let player = AVPlayer()
    /// Lo que marca el reloj: con los cortes puestos cuenta sobre el resultado, no sobre el original.
    var shownTime: (position: Double, total: Double) {
        if showsOriginal { return (position, review.duration) }
        let map = finalMap
        return (map.toOutput(position), map.outputDuration)
    }
    var review: ReviewState { history.current.review }
    var captions: CaptionTrack? { history.current.captions }
    var audio: AudioEdit? { history.current.audio }
    /// Los cortes aprobados, sean cuales sean los que se están viendo.
    var finalMap: CutMap { CutMap(duration: review.duration, cuts: review.cuts) }
    var outputDuration: Double { finalMap.outputDuration }
    var selectedSegment: Segment? { review.segments.first { $0.id == selection } }

    /// La ventana está libre y puede abrir otro vídeo sin perder nada.
    var acceptsNewVideo: Bool {
        switch phase {
        case .empty, .failed: true
        default: false
        }
    }

    var projectID: UUID? { project?.id }
    /// Lo pone la ventana; se usa cuando se intenta abrir otra vez el mismo vídeo.
    @ObservationIgnored var bringToFront: () -> Void = {}

    let store: ProjectStore
    private let openWork: OpenWork
    private let converterFolder: URL
    @ObservationIgnored private var lastMergedEdit: (part: AnyHashable, result: Edit, time: ContinuousClock.Instant)?
    private(set) var history = History(Edit(review: ReviewState(duration: 0)))
    private var project: Project?
    private(set) var asset: AVURLAsset?
    private var previewMap = CutMap(duration: 0, cuts: [])
    @ObservationIgnored private var previewMedia: EditedMedia?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored var captionTask: Task<Void, Never>?
    @ObservationIgnored let transcribe: Transcribe
    @ObservationIgnored var separationTask: Task<Void, Never>?
    @ObservationIgnored var envelopeTask: Task<Void, Never>?
    @ObservationIgnored let separateVoice: SeparateVoice
    @ObservationIgnored let musicModel: MusicModel
    @ObservationIgnored let speakerModel: SpeakerModel
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [Any] = []

    init(store: ProjectStore, converterFolder: URL, openWork: OpenWork = OpenWork(),
         transcribe: @escaping Transcribe = { try await Transcriber.words(of: $0, language: $1, progress: $2) },
         separateVoice: @escaping SeparateVoice = { try await VoiceSeparator.separate($0, trackID: $1, into: $2, progress: $3) },
         musicModel: MusicModel? = nil,
         speakerModel: SpeakerModel? = nil,
         recording: Recording = Recording()) {
        self.recording = recording
        self.transcribe = transcribe
        self.separateVoice = separateVoice
        let models = converterFolder.deletingLastPathComponent().appending(path: "Modelos", directoryHint: .isDirectory)
        self.musicModel = musicModel ?? MusicModel(folder: models)
        self.speakerModel = speakerModel ?? SpeakerModel(folder: models)
        self.store = store
        self.openWork = openWork
        self.converterFolder = converterFolder
        observePlayer()
    }

    // MARK: Abrir

    /// Empieza a abrir un vídeo. A diferencia de llamar a `open`, se puede cancelar y se para al cerrar la ventana.
    func begin(_ work: @escaping (EditorModel) async -> Void) {
        let previous = openTask
        previous?.cancel()
        openTask = Task {
            await previous?.value
            if !Task.isCancelled { await work(self) }
        }
    }

    /// Deja la ventana como si no se hubiera abierto nada.
    func cancelOpening() async {
        openTask?.cancel()
        await openTask?.value
        guard phase != .ready else { return }
        project = nil
        sourceURL = nil
        history = History(Edit(review: ReviewState(duration: 0)))
        relocationFailed = false
        phase = .empty
    }

    func open(_ url: URL) async {
        if let saved = store.find(sourcePath: url.path, stamp: SourceStamp(of: url)) {
            await open(project: saved, at: url)
        } else {
            await open(project: newProject(for: url), at: url)
        }
    }

    private func newProject(for url: URL) -> Project {
        Project(sourcePath: url.path, bookmark: (try? url.bookmarkData()) ?? Data(), settings: settings, review: ReviewState(duration: 0))
    }

    func open(project: Project) async {
        var stale = false
        // El marcador encuentra el vídeo aunque se haya movido o renombrado.
        let found = try? URL(resolvingBookmarkData: project.bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        let url = found ?? URL(filePath: project.sourcePath)
        if let expected = project.stamp, let stamp = SourceStamp(of: url), stamp != expected {
            guard project.review.duration > 0 else { return await open(url) }
            guard !openWork.reveal(url, id: project.id, except: self) else { return }
            // En su sitio hay ahora otro vídeo: sus cortes no valen para él.
            restore(project, at: url)
            relocationFailed = true
            phase = .sourceMissing
            return
        }
        await open(project: project, at: url)
    }

    /// Recupera lo guardado aunque el vídeo no esté disponible.
    private func restore(_ project: Project, at url: URL) {
        openWork.add(self)
        cancelCaptions()
        captionPhase = .idle
        captionDraft = nil
        cancelSeparation()
        cancelTake()
        separation = .idle
        solo = nil
        activeTrack = nil
        trackEnvelopes = [:]
        self.project = project
        sourceURL = url
        if project.review.duration > 0 { settings = project.settings }
        restoreEdit(of: project)
    }

    private func restoreEdit(of project: Project) {
        history = History(Edit(review: project.review, captions: project.captions, audio: project.audio))
        if let language = project.captions?.language { captionLanguage = language }
    }

    private func open(project: Project, at url: URL) async {
        guard !openWork.reveal(url, id: project.id, except: self) else { return }
        restore(project, at: url)
        guard FileManager.default.fileExists(atPath: url.path) else {
            phase = project.review.duration > 0 ? .sourceMissing : .failed(L("error.missing"))
            return
        }
        phase = .analyzing(0)
        let stamp = SourceStamp(of: url)
        if project.stamp != stamp {
            // La copia convertida era de otro archivo.
            if project.stamp != nil { self.project?.convertedFile = nil }
            self.project?.stamp = stamp
        }
        if project.sourcePath != url.path {
            self.project?.sourcePath = url.path
            self.project?.bookmark = (try? url.bookmarkData()) ?? project.bookmark
        }
        await prepare()
    }

    func installConverterAndContinue() async {
        phase = .downloading(0)
        do {
            _ = try await Converter.install(into: converterFolder) { [weak self] value in
                Task { @MainActor in if case .downloading = self?.phase { self?.phase = .downloading(value) } }
            }
            await prepare()
        } catch {
            fail(error)
        }
    }

    func relocate(to url: URL) async {
        guard let project else { return }
        if let stamp = project.stamp, stamp == SourceStamp(of: url) {
            relocationFailed = false
        } else {
            // Si macOS no sabe cuánto dura, no se puede asegurar que sea el mismo.
            let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
            relocationFailed = abs(duration - project.review.duration) > 0.5
        }
        guard !relocationFailed else { return }
        var current = project
        current.review = review
        current.captions = captions
        current.audio = savedAudio
        current.settings = settings
        await open(project: current, at: url)
    }

    /// Comprueba que el vídeo sigue en su sitio, por ejemplo al volver a la app.
    func checkSource() {
        guard phase == .ready, let sourceURL, !FileManager.default.fileExists(atPath: sourceURL.path) else { return }
        player.pause()
        cancelCaptions()
        cancelSeparation()
        cancelTake()
        commitDraft()
        phase = .sourceMissing
    }

    private func prepare() async {
        guard let sourceURL, let project else { return }
        do {
            let media = try await playableFile(for: sourceURL, project: project)
            guard let media else { return }
            let asset = AVURLAsset(url: media, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            phase = .analyzing(0)
            let duration = try await asset.load(.duration).seconds
            let envelope = try await AudioAnalyzer.envelope(of: asset) { [weak self] value in
                Task { @MainActor in if case .analyzing = self?.phase { self?.phase = .analyzing(value) } }
            }
            try Task.checkCancellation()
            if let track = try await asset.loadTracks(withMediaType: .video).first {
                let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                let seen = CGRect(origin: .zero, size: size).applying(transform)
                videoSize = seen.size
            }
            self.asset = asset
            mixedEnvelope = envelope
            originalTracks = try await CompositionBuilder.audioTracks(of: asset)
            if project.review.duration > 0 {
                settings = project.settings
                restoreEdit(of: project)
            } else {
                settings.thresholdDB = envelope.map(SilenceDetector.suggestedThreshold) ?? settings.thresholdDB
                history = History(Edit(review: ReviewState(duration: duration)))
            }
            try await prepareAudio()
            phase = .ready
            redetect()
            selection = (review.segments.first { $0.decision == .pending } ?? review.segments.first)?.id
            save(always: true)
            rebuildPreview()
            if !missingVoices.isEmpty { separate(missingVoices) }
        } catch {
            fail(error)
        }
    }

    /// Comprueba que lo guardado sobre el sonido corresponde a este vídeo y mide cada pista.
    private func prepareAudio() async throws {
        let fresh = originalTracks.isEmpty ? nil : AudioEdit(originals: originalTracks)
        var audio = history.current.audio
        if Set(audio?.tracks.map(\.id.number) ?? []) != Set(originalTracks) { audio = fresh }
        let files = audioFolder.map { folder in Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) } ?? []
        for track in audio?.tracks ?? [] {
            // Sin su grabación, una toma dejaría un hueco: mejor la voz original.
            for take in track.takes where !files.contains(take.file) { audio?.update(track.id) { $0.removeTake(take.id) } }
        }
        history.amend { $0.audio = audio }
        if showsTracks {
            for track in audio?.tracks ?? [] where track.id.file.map(files.contains) ?? true && envelope(of: track.id) == nil { try await loadEnvelope(of: track.id) }
        }
        updateEnvelope()
    }

    private func updateEnvelope() {
        let voices = originalTracks.compactMap { audio?.isSplit($0) == true ? trackEnvelopes[.voice($0)] : nil }
        envelope = voices.isEmpty ? mixedEnvelope : voices.dropFirst().reduce(voices[0]) { $0.loudest($1) }
    }

    /// El propio vídeo o su copia convertida. Devuelve `nil` si antes hay que descargar el conversor.
    private func playableFile(for source: URL, project: Project) async throws -> URL? {
        if let name = project.convertedFile {
            let converted = store.folder(for: project.id).appending(path: name)
            if FileManager.default.fileExists(atPath: converted.path) { return converted }
        }
        phase = .analyzing(0)
        if case .ready(let url) = try await MediaOpener.inspect(source) { return url }
        try Task.checkCancellation()
        guard let converter = Converter.installed(in: converterFolder) else {
            phase = .needsConverter(bytes: Converter.downloadBytes)
            return nil
        }
        phase = .converting(0)
        let folder = store.folder(for: project.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let converted = try await converter.convert(source, into: folder) { [weak self] value in
            Task { @MainActor in if case .converting = self?.phase { self?.phase = .converting(value) } }
        }
        self.project?.convertedFile = converted.lastPathComponent
        // Se apunta ya: si algo falla después, no hay que volver a convertir ni queda un archivo suelto.
        if let project = self.project { try store.save(project) }
        return converted
    }

    private func fail(_ error: any Error) {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        phase = .failed(describe(error))
    }

    // MARK: Decisiones

    func isEnabled(_ command: AppCommand) -> Bool {
        if command == .showShortcuts { return true }
        guard phase == .ready else { return false }
        // Con una toma a medias, cualquier otra cosa la estropearía.
        if takePhase.isBusy { return isEnabledDuringTake(command) }
        return switch command {
        case .undo: isTyping || history.canUndo
        case .redo: isTyping || history.canRedo
        case .cut: markedRange != nil || selectedSegment != nil
        case .keep, .previewJoin: markedRange == nil && selectedSegment != nil
        case .previous, .next: !review.segments.isEmpty
        case .cutAll: review.pendingCount > 0
        case .markRange: markedRange != nil
        // Si se han perdido la voz y el fondo, se espera a tenerlos: sin ellos saldría sin los cambios.
        case .export: outputDuration > 0 && missingVoices.isEmpty
        // `hasItem` avisa a las vistas; el reproductor por sí solo no lo hace.
        case .playPause: hasItem || player.currentItem != nil
        case .markStart, .markEnd: true
        case .deselect: markedRange != nil || selectedSegment != nil
        case .toggleOriginal, .showShortcuts, .toggleCaptions: true
        case .splitCaption: splitTime != nil
        case .showCaptions: captions != nil && canEditCaptions
        case .mergeCaption: captionRange != nil && selectedCaption != captions?.captions.last?.id
        case .deleteCaption: captionRange != nil
        // Sin los archivos, la misma tecla los vuelve a hacer.
        case .separate: currentTrack != nil && !isSeparating
        case .divideVoice: isSplit && !isSeparating && missingVoices.isEmpty
        case .improveMusic: musicModel.isOffered && isSplit && !isSeparating && missingVoices.isEmpty
        case .nextTrack, .removeTrack: visibleTracks.count > 1
        case .soloTrack, .muteTrack: showsTracks
        case .eraseInTrack: markedRange != nil && currentTrack != nil
        case .record: canRecord
        case .removeTake: markedRange.map { currentTrack?.hasTakes(in: $0) == true } ?? false
        }
    }

    func perform(_ command: AppCommand) {
        guard isEnabled(command) else { return }
        // Mientras se escribe, deshacer es cosa del texto. Cualquier otra acción guarda antes lo escrito.
        if isTyping {
            if command == .undo || command == .redo {
                NSApplication.shared.sendAction(Selector((command == .undo ? "undo:" : "redo:")), to: nil, from: nil)
                return
            }
            commitDraft()
        }
        if takePhase.isBusy { return performDuringTake(command) }
        switch command {
        case .playPause: togglePlayback()
        case .previous: moveSelection(by: -1)
        case .markStart: markStart()
        case .markEnd: markEnd()
        case .deselect: markedRange = nil; selection = nil
        case .next: moveSelection(by: 1)
        case .cut: if markedRange != nil { cutMarkedRange() } else { decide(.cut) }
        case .keep: decide(.keep)
        case .cutAll: change { $0.cutAllPending() }
        case .markRange: cutMarkedRange()
        case .previewJoin: previewJoin()
        case .toggleOriginal: showsOriginal.toggle()
        case .undo: moveInHistory { $0.undo() }
        case .redo: moveInHistory { $0.redo() }
        case .export: player.pause(); showsExport = true
        case .showShortcuts: showsShortcuts.toggle()
        case .toggleCaptions: showsCaptions.toggle()
        case .showCaptions: editCaptions { $0.style.isVisible.toggle() }
        case .splitCaption: splitCaption()
        case .mergeCaption: mergeCaption()
        case .deleteCaption: deleteCaption()
        case .separate: toggleSeparation()
        case .improveMusic: toggleFineMusic()
        case .divideVoice: toggleDivision()
        case .nextTrack: selectNextTrack()
        case .soloTrack: if let currentTrack { toggleSolo(currentTrack.id) }
        case .muteTrack: if let currentTrack { toggleMute(currentTrack.id) }
        case .removeTrack: if let currentTrack { removeTrack(currentTrack.id) }
        case .eraseInTrack: eraseMarkedRange()
        case .record: startTake()
        case .removeTake: if let markedRange, let currentTrack { editAudio { $0.update(currentTrack.id) { $0.removeTakes(in: markedRange) } } }
        }
    }

    func setRange(_ id: UUID, _ range: TimeRange) {
        change { $0.setRange(id, range) }
    }

    private func decide(_ decision: Decision) {
        guard let segment = selectedSegment else { return }
        change { $0.decide(segment.id, decision) }
        if let next = review.segments.first(where: { $0.decision == .pending && $0.range.start > segment.range.start })
            ?? review.segments.first(where: { $0.decision == .pending }) {
            select(next)
        }
    }

    private func cutMarkedRange() {
        guard let range = markedRange else { return }
        change { $0.addManualCut(range) }
        markedRange = nil
        selection = review.segments.first { $0.range.overlaps(range) && $0.decision == .cut }?.id
    }

    private func moveSelection(by step: Int) {
        let segments = review.segments
        if let current = segments.firstIndex(where: { $0.id == selection }) {
            select(segments[min(max(current + step, 0), segments.count - 1)])
        } else if step > 0 {
            // Sin nada elegido se sigue desde donde va la reproducción.
            select(segments.first { $0.range.start > position } ?? segments[segments.count - 1])
        } else {
            select(segments.last { $0.range.start < position } ?? segments[0])
        }
    }

    /// Un tramo nuevo dura un segundo hasta que se marca el otro extremo.
    private func markStart() {
        let start = min(position, review.duration - 0.05)
        let end = markedRange.map(\.end).flatMap { $0 > start ? $0 : nil }
        markedRange = TimeRange(start: start, end: end ?? min(start + 1, review.duration))
    }

    private func markEnd() {
        let end = max(position, 0.05)
        let start = markedRange.map(\.start).flatMap { $0 < end ? $0 : nil }
        markedRange = TimeRange(start: start ?? max(end - 1, 0), end: end)
    }

    func select(_ segment: Segment) {
        guard !takePhase.isBusy else { return }
        selection = segment.id
        markedRange = nil
        // Un poco antes, para oír cómo se llega al silencio.
        seek(to: max(segment.range.start - 1, 0))
    }

    private func change(_ edit: (inout ReviewState) -> Void) {
        guard !takePhase.isBusy else { return }
        let cuts = review.cuts
        history.apply { edit(&$0.review) }
        afterChange(from: cuts)
    }

    /// Con `merging`, los cambios seguidos de lo mismo forman un solo paso.
    func changeCaptions(merging part: PartialKeyPath<CaptionStyle>? = nil, _ edit: (inout CaptionTrack?) -> Void) {
        apply(merging: part.map { AnyHashable($0) }) { edit(&$0.captions) }
        refreshCaptions()
        scheduleSave()
    }

    /// Con `joining`, forma parte del último paso de deshacer.
    func replaceCaptions(joining: Bool, _ edit: (inout CaptionTrack) -> Void) {
        func change(_ state: inout Edit) { if state.captions != nil { edit(&state.captions!) } }
        if joining { history.amend(change) } else { history.apply(change) }
        refreshCaptions()
        scheduleSave()
    }

    /// El momento de la vista previa que corresponde a uno del original.
    func previewTime(of time: Double) -> Double { previewMap.toOutput(time) }

    func apply(merging part: AnyHashable?, _ edit: (inout Edit) -> Void) {
        let before = history.current
        if let part, let last = lastMergedEdit, last.part == part, last.result == before, last.time.duration(to: .now) < .seconds(1) {
            history.amend(edit)
        } else {
            history.apply(edit)
        }
        lastMergedEdit = part.flatMap { history.current == before ? nil : ($0, history.current, .now) }
    }

    /// Pone al día las pistas sin que cuente como un cambio de quien edita. También en lo que se puede deshacer: los archivos ya son otros.
    func amendAudio(_ change: (inout AudioEdit) -> Void) {
        history.amendAll { if $0.audio != nil { change(&$0.audio!) } }
        scheduleSave()
    }

    /// Pone al día lo que depende del sonido: los volúmenes al momento y, si han cambiado los archivos, el vídeo entero.
    func audioChanged(from old: AudioEdit?) {
        guard let audio, audio != old else { return }
        scheduleSave()
        if solo.map({ audio[$0]?.isRemoved ?? true }) == true { solo = nil }
        // Dividir la voz o mejorar la música no la cambia: la sensibilidad elegida se queda.
        if originalTracks.contains(where: { audio.isSplit($0) != (old?.isSplit($0) ?? false) }) { voicesChanged() }
        loadMissingEnvelopes()
        if audio.files != old?.files || audio.tracks.map(\.takes) != old?.tracks.map(\.takes) { rebuildPreview() } else { refreshMix() }
    }

    /// Con otra voz, los silencios que quedan sin revisar se buscan de nuevo. Lo decidido se conserva.
    func voicesChanged() {
        updateEnvelope()
        if let envelope { settings.thresholdDB = SilenceDetector.suggestedThreshold(for: envelope) }
        redetect()
    }

    private func refreshMix() {
        guard let previewMedia, let item = player.currentItem else { return }
        // Mientras falten los archivos de la voz suena el original.
        item.audioMix = previewMedia.mix(sound?.edit ?? AudioEdit(originals: originalTracks), solo: solo)
    }

    /// Deshace o rehace y selecciona lo que ha cambiado, para que la siguiente tecla actúe sobre lo que se está viendo.
    private func moveInHistory(_ move: (inout History<Edit>) -> Void) {
        let before = review.segments, oldCaptions = captions, oldAudio = audio
        move(&history)
        let after = review.segments
        if audio != oldAudio {
            audioChanged(from: oldAudio)
            // Al separar cambian también los silencios sin revisar, pero nadie los ha tocado.
            if captions == oldCaptions { selection = review.segments.first { $0.id == selection }?.id; return }
        }
        if captions != oldCaptions {
            refreshCaptions()
            if before == after {
                scheduleSave()
                selectChangedCaption(from: oldCaptions)
                return
            }
        }
        let vanished = before.filter { old in !after.contains { $0.id == old.id } }
        let changed = after.first { new in before.contains { $0.id == new.id && $0 != new } }
            ?? after.first { new in !before.contains { $0.id == new.id } && vanished.contains { $0.range.overlaps(new.range) } }
            ?? after.first { new in new.decision != .pending && !before.contains { $0.id == new.id } }
        let selected = selection
        redetect()
        if let changed, let target = review.segments.first(where: { $0.id == changed.id }) ?? review.segments.first(where: { $0.range.overlaps(changed.range) }) {
            select(target)
        } else {
            selection = review.segments.first { $0.id == selected }?.id
        }
        afterChange(from: nil)
    }

    private func afterChange(from cuts: [TimeRange]?) {
        scheduleSave()
        if cuts != review.cuts { rebuildPreview() }
    }

    private func redetect() {
        guard let envelope else { return }
        history.amend { $0.review.replaceDetected(SilenceDetector.detect(in: envelope, settings: settings)) }
        if selection != nil, selectedSegment == nil { selection = review.segments.first { $0.decision == .pending }?.id }
    }

    // MARK: Vista previa

    func seek(to time: Double) {
        guard !takePhase.isBusy else { return }
        position = min(max(time, 0), review.duration)
        if isPreviewingJoin { rebuildPreview(); return }
        player.seek(to: CMTime(seconds: previewMap.toOutput(position), preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func togglePlayback() {
        if player.timeControlStatus == .paused {
            if let item = player.currentItem, item.currentTime() >= item.duration { seek(to: 0) }
            player.play()
        } else {
            player.pause()
        }
    }

    private func previewJoin() {
        guard let segment = selectedSegment else { return }
        rebuildPreview(joining: segment.range)
    }

    /// Prepara el vídeo con los cortes aprobados. Con `joining`, reproduce solo los alrededores de esa unión; con `around`, los de una toma.
    func rebuildPreview(joining join: TimeRange? = nil, around take: TimeRange? = nil, uncut: Bool = false) {
        guard let asset else { return }
        let cuts = uncut || showsOriginal && join == nil ? [] : review.cuts + (join.map { [$0] } ?? [])
        let map = CutMap(duration: review.duration, cuts: cuts)
        let resume = join == nil && take == nil && !takePhase.isBusy && !isPreviewingJoin && player.timeControlStatus != .paused
        let sound = sound
        previewTask?.cancel()
        previewTask = Task {
            guard !map.kept.isEmpty, let edited = try? await CompositionBuilder.build(from: asset, map: map, sound: sound), !Task.isCancelled else {
                if map.kept.isEmpty { player.replaceCurrentItem(with: nil) }
                return
            }
            let item = AVPlayerItem(asset: edited.composition)
            previewMedia = edited
            previewMap = map
            refreshCaptions()
            isPreviewingJoin = join != nil
            var start = map.toOutput(position)
            if let join {
                let point = map.toOutput(join.start)
                start = max(point - 1.5, 0)
                item.forwardPlaybackEndTime = CMTime(seconds: min(point + 1.5, map.outputDuration), preferredTimescale: 90_000)
            } else if let take {
                start = max(map.toOutput(take.start) - 1.5, 0)
                item.forwardPlaybackEndTime = CMTime(seconds: min(map.toOutput(take.end) + 1.5, map.outputDuration), preferredTimescale: 90_000)
            }
            player.replaceCurrentItem(with: item)
            // El volumen puede haber cambiado mientras se preparaba.
            refreshMix()
            await player.seek(to: CMTime(seconds: start, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
            if !Task.isCancelled, resume || join != nil || take != nil { player.play() }
        }
    }

    private func refreshCaptions() {
        previewCaptions = captions?.style.isVisible == true ? captions!.shown(in: previewMap) : []
        updateShownCaption()
    }

    private func updateShownCaption() {
        // Un redondeo no debe dejar fuera el principio exacto.
        let caption = previewCaptions.caption(at: previewMap.toOutput(position) + 0.001)
        if caption != shownCaption { shownCaption = caption }
    }

    /// Espera a que la vista previa refleje los últimos cambios.
    func settle() async {
        await previewTask?.value
        await envelopeTask?.value
    }

    private func observePlayer() {
        observers.append(player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.player.currentItem != nil, self.player.timeControlStatus != .paused else { return }
                self.position = self.previewMap.toSource(time.seconds)
            }
        })
        observers.append(player.observe(\.currentItem) { [weak self] player, _ in
            let hasItem = player.currentItem != nil
            Task { @MainActor in self?.hasItem = hasItem }
        })
        observers.append(player.observe(\.timeControlStatus) { [weak self] player, _ in
            let playing = player.timeControlStatus != .paused
            Task { @MainActor in self?.isPlaying = playing }
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main) { [weak self] note in
            let finished = note.object as? AVPlayerItem
            MainActor.assumeIsolated {
                guard let self, let finished, finished === self.player.currentItem, self.isPreviewingJoin else { return }
                self.position = self.selectedSegment?.range.start ?? self.position
                self.rebuildPreview()
            }
        })
    }

    // MARK: Exportar y guardar

    var suggestedFileName: String {
        L("export.filename", sourceURL?.deletingPathExtension().lastPathComponent ?? "video") + ".mp4"
    }

    func export(to destination: URL, replacesCaptionFile: Bool = false, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let asset, let sourceURL else { throw MediaError.sourceMissing }
        checkSource()
        guard phase == .ready else { throw MediaError.sourceMissing }
        commitDraft()
        var sound = sound
        sound?.solo = nil
        try await Exporter.export(asset, source: sourceURL, map: finalMap, to: destination, sound: sound, captions: captionOutput,
                                  replacesCaptionFile: replacesCaptionFile, progress: progress)
    }

    func close() async {
        previewTask?.cancel()
        player.pause()
        stop()
        openWork.remove(self)
    }

    /// Para lo que esté en marcha, incluido el conversor, y guarda. Al salir de la app no hay tiempo para esperar.
    func stop() {
        openTask?.cancel()
        cancelCaptions()
        cancelSeparation()
        cancelTake()
        saveNow()
    }

    func saveNow() {
        commitDraft()
        saveTask?.cancel()
        save()
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(500))
            if !Task.isCancelled { save() }
        }
    }

    /// Si nadie ha tocado el sonido no hay nada que guardar.
    private var savedAudio: AudioEdit? { audio == AudioEdit(originals: originalTracks) ? nil : audio }

    /// Sin cambios no se escribe nada, salvo al abrir, que apunta la fecha.
    private func save(always: Bool = false) {
        guard review.duration > 0, var project else { return }
        guard always || project.settings != settings || project.review != review || project.captions != captions || project.audio != savedAudio else { return }
        project.settings = settings
        project.review = review
        project.captions = captions
        project.audio = savedAudio
        project.updatedAt = Date()
        self.project = project
        try? store.save(project)
    }
}

func describe(_ error: any Error) -> String {
    switch error as? MediaError {
    case .sourceMissing: L("error.missing")
    case .noVideo: L("error.noVideo")
    case .nothingLeft: L("error.nothingLeft")
    case .wouldOverwriteSource: L("error.overwrite")
    case .cannotWrite: L("error.write")
    case .downloadFailed: L("error.download")
    case .unreadable(let detail): L("error.unreadable", detail)
    case .conversionFailed(let detail): L("error.conversion", detail)
    case .exportFailed(let detail): L("error.export", detail)
    case .noAudio: L("error.noAudio")
    case .languageUnavailable: L("error.language")
    case .modelDownloadFailed: L("error.model")
    case .modelNotSaved: L("error.modelNotSaved")
    case .speakersFailed(let detail): L("error.speakers", detail)
    case .transcriptionFailed(let detail): L("error.transcription", detail)
    case .captionFileExists: L("error.captionFileExists")
    case .captionFileFailed: L("error.captionFile")
    case .separationFailed(let detail): L("error.separation", detail)
    case .diskFull: L("error.diskFull")
    case .microphoneDenied: L("error.microphoneDenied")
    case .noMicrophone: L("error.noMicrophone")
    case .recordingFailed(let detail): L("error.recording", detail)
    case nil: error.localizedDescription
    }
}
