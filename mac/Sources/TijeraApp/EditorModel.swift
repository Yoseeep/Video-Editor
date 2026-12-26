import AppKit
import AVFoundation
import Observation
import TijeraCore
import TijeraMedia

/// Lo que se edita y se puede deshacer.
struct Edit: Equatable {
    var review: ReviewState
    var captions: CaptionTrack?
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
    /// Lo que se está escribiendo en un subtítulo y aún no es un paso que se pueda deshacer.
    var captionDraft: (id: UUID, text: String)?
    /// Los subtítulos con los tiempos de lo que suena ahora en la vista previa.
    private(set) var previewCaptions: [ShownCaption] = []
    /// El que toca en la posición actual. Solo cambia al pasar de uno a otro, para no rehacer la lista en cada fotograma.
    private(set) var shownCaption: ShownCaption?
    /// Tamaño de la imagen tal como se ve, ya girada.
    private(set) var videoSize = CGSize.zero

    let player = AVPlayer()
    /// Lo que marca el reloj: con los cortes puestos cuenta sobre el resultado, no sobre el original.
    var shownTime: (position: Double, total: Double) {
        if showsOriginal { return (position, review.duration) }
        let map = finalMap
        return (map.toOutput(position), map.outputDuration)
    }
    var review: ReviewState { history.current.review }
    var captions: CaptionTrack? { history.current.captions }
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

    private let store: ProjectStore
    private let openWork: OpenWork
    private let converterFolder: URL
    @ObservationIgnored private var lastStyleEdit: (part: PartialKeyPath<CaptionStyle>, result: Edit, time: ContinuousClock.Instant)?
    private var history = History(Edit(review: ReviewState(duration: 0)))
    private var project: Project?
    private(set) var asset: AVURLAsset? {
        didSet { stopLooking(); backdrops = Backdrops() }
    }
    /// Lo que hay en el vídeo detrás de los subtítulos, para elegir un color que se lea.
    private(set) var backdrops = Backdrops()
    @ObservationIgnored private var backdropTask: Task<Void, Never>?
    private var previewMap = CutMap(duration: 0, cuts: [])
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored var captionTask: Task<Void, Never>?
    @ObservationIgnored let transcribe: Transcribe
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [Any] = []

    init(store: ProjectStore, converterFolder: URL, openWork: OpenWork = OpenWork(),
         transcribe: @escaping Transcribe = { try await Transcriber.words(of: $0, language: $1, progress: $2) }) {
        self.transcribe = transcribe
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
        self.project = project
        sourceURL = url
        if project.review.duration > 0 { settings = project.settings }
        restoreEdit(of: project)
    }

    private func restoreEdit(of project: Project) {
        history = History(Edit(review: project.review, captions: project.captions))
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
        current.settings = settings
        await open(project: current, at: url)
    }

    /// Comprueba que el vídeo sigue en su sitio, por ejemplo al volver a la app.
    func checkSource() {
        guard phase == .ready, let sourceURL, !FileManager.default.fileExists(atPath: sourceURL.path) else { return }
        player.pause()
        cancelCaptions()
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
            self.envelope = envelope
            if project.review.duration > 0 {
                settings = project.settings
                restoreEdit(of: project)
            } else {
                settings.thresholdDB = envelope.map(SilenceDetector.suggestedThreshold) ?? settings.thresholdDB
                history = History(Edit(review: ReviewState(duration: duration)))
            }
            phase = .ready
            redetect()
            selection = (review.segments.first { $0.decision == .pending } ?? review.segments.first)?.id
            save(always: true)
            rebuildPreview()
        } catch {
            fail(error)
        }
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
        return switch command {
        case .undo: isTyping || history.canUndo
        case .redo: isTyping || history.canRedo
        case .cut: markedRange != nil || selectedSegment != nil
        case .keep, .previewJoin: markedRange == nil && selectedSegment != nil
        case .previous, .next: !review.segments.isEmpty
        case .cutAll: review.pendingCount > 0
        case .markRange: markedRange != nil
        case .export: outputDuration > 0
        // `hasItem` avisa a las vistas; el reproductor por sí solo no lo hace.
        case .playPause: hasItem || player.currentItem != nil
        case .markStart, .markEnd: true
        case .deselect: markedRange != nil || selectedSegment != nil
        case .toggleOriginal, .showShortcuts, .toggleCaptions: true
        case .splitCaption: splitTime != nil
        case .showCaptions: captions != nil && canEditCaptions
        case .mergeCaption: captionRange != nil && selectedCaption != captions?.captions.last?.id
        case .deleteCaption: captionRange != nil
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
        selection = segment.id
        markedRange = nil
        // Un poco antes, para oír cómo se llega al silencio.
        seek(to: max(segment.range.start - 1, 0))
    }

    private func change(_ edit: (inout ReviewState) -> Void) {
        let cuts = review.cuts
        history.apply { edit(&$0.review) }
        afterChange(from: cuts)
    }

    /// Con `merging`, los cambios seguidos de lo mismo forman un solo paso.
    func changeCaptions(merging part: PartialKeyPath<CaptionStyle>? = nil, _ edit: (inout CaptionTrack?) -> Void) {
        let before = history.current
        if let part, let last = lastStyleEdit, last.part == part, last.result == before, last.time.duration(to: .now) < .seconds(1) {
            history.amend { edit(&$0.captions) }
        } else {
            history.apply { edit(&$0.captions) }
        }
        lastStyleEdit = part.flatMap { history.current == before ? nil : ($0, history.current, .now) }
        refreshCaptions()
        scheduleSave()
    }

    /// Deshace o rehace y selecciona lo que ha cambiado, para que la siguiente tecla actúe sobre lo que se está viendo.
    private func moveInHistory(_ move: (inout History<Edit>) -> Void) {
        let before = review.segments, oldCaptions = captions
        move(&history)
        let after = review.segments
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

    /// Prepara el vídeo con los cortes aprobados. Con `joining`, reproduce solo los alrededores de esa unión.
    private func rebuildPreview(joining join: TimeRange? = nil) {
        guard let asset else { return }
        let cuts = showsOriginal && join == nil ? [] : review.cuts + (join.map { [$0] } ?? [])
        let map = CutMap(duration: review.duration, cuts: cuts)
        let resume = join == nil && !isPreviewingJoin && player.timeControlStatus != .paused
        previewTask?.cancel()
        previewTask = Task {
            guard !map.kept.isEmpty, let edited = try? await CompositionBuilder.build(from: asset, map: map), !Task.isCancelled else {
                if map.kept.isEmpty { player.replaceCurrentItem(with: nil) }
                return
            }
            let item = AVPlayerItem(asset: edited.composition)
            item.audioMix = edited.audioMix
            previewMap = map
            refreshCaptions()
            isPreviewingJoin = join != nil
            var start = map.toOutput(position)
            if let join {
                let point = map.toOutput(join.start)
                start = max(point - 1.5, 0)
                item.forwardPlaybackEndTime = CMTime(seconds: min(point + 1.5, map.outputDuration), preferredTimescale: 90_000)
            }
            player.replaceCurrentItem(with: item)
            await player.seek(to: CMTime(seconds: start, preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
            if !Task.isCancelled, resume || join != nil { player.play() }
        }
    }

    private func refreshCaptions() {
        previewCaptions = captions?.style.isVisible == true ? captions!.shown(in: previewMap) : []
        updateShownCaption()
        lookBehindCaptions()
    }

    /// Lo que hay detrás del subtítulo que se ve ahora.
    var shownSamples: [VideoSample] {
        guard captions?.style.adaptsColor == true, let shownCaption else { return [] }
        return backdrops.samples(for: shownCaption, map: previewMap)
    }

    /// Mira poco a poco lo que hay detrás de los subtítulos, empezando por los más cercanos a la reproducción.
    private func lookBehindCaptions() {
        guard backdropTask == nil, captions?.style.adaptsColor == true, let asset else { return }
        backdropTask = Task {
            while !Task.isCancelled, captions?.style.adaptsColor == true {
                let next = backdrops.missing(for: previewCaptions, map: previewMap).sorted { abs($0 - position) < abs($1 - position) }.prefix(15)
                guard !next.isEmpty else { break }
                var seen = backdrops
                await seen.load(next.sorted(), from: asset)
                guard !Task.isCancelled else { return }
                backdrops = seen
            }
            if !Task.isCancelled { backdropTask = nil }
        }
    }

    private func stopLooking() {
        backdropTask?.cancel()
        backdropTask = nil
    }

    /// Espera a que se haya mirado lo que hay detrás de todos los subtítulos.
    func settleBackdrops() async {
        await backdropTask?.value
    }

    private func updateShownCaption() {
        // Un redondeo no debe dejar fuera el principio exacto.
        let caption = previewCaptions.caption(at: previewMap.toOutput(position) + 0.001)
        if caption != shownCaption { shownCaption = caption }
    }

    /// Espera a que la vista previa refleje los últimos cambios.
    func settle() async {
        await previewTask?.value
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
        try await Exporter.export(asset, source: sourceURL, map: finalMap, to: destination, captions: captionOutput,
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
        stopLooking()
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

    /// Sin cambios no se escribe nada, salvo al abrir, que apunta la fecha.
    private func save(always: Bool = false) {
        guard review.duration > 0, var project else { return }
        guard always || project.settings != settings || project.review != review || project.captions != captions else { return }
        project.settings = settings
        project.review = review
        project.captions = captions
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
    case .transcriptionFailed(let detail): L("error.transcription", detail)
    case .captionFileExists: L("error.captionFileExists")
    case .captionFileFailed: L("error.captionFile")
    case nil: error.localizedDescription
    }
}
