import AVFoundation
import Observation
import TijeraCore
import TijeraMedia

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
    /// Posición de la reproducción en el tiempo del vídeo original.
    private(set) var position = 0.0
    private(set) var relocationFailed = false
    private(set) var isPreviewingJoin = false
    var selection: UUID?
    var markedRange: TimeRange?
    var showsShortcuts = false
    var showsExport = false
    var showsOriginal = false {
        didSet { if showsOriginal != oldValue { rebuildPreview() } }
    }
    var settings = SilenceSettings(thresholdDB: -40) {
        didSet { if settings != oldValue, phase == .ready { redetect(); scheduleSave() } }
    }

    let player = AVPlayer()
    var review: ReviewState { history.current }
    var outputDuration: Double { CutMap(duration: review.duration, cuts: review.cuts).outputDuration }
    var selectedSegment: Segment? { review.segments.first { $0.id == selection } }

    /// La ventana está libre y puede abrir otro vídeo sin perder nada.
    var acceptsNewVideo: Bool {
        switch phase {
        case .empty, .failed: true
        default: false
        }
    }

    private let store: ProjectStore
    private let converterFolder: URL
    private var history = History(ReviewState(duration: 0))
    private var project: Project?
    private var asset: AVURLAsset?
    private var previewMap = CutMap(duration: 0, cuts: [])
    @ObservationIgnored private var previewTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [Any] = []

    var bringToFront: () -> Void = {}
    func begin(_ work: @escaping (EditorModel) async -> Void) { Task { await work(self) } }
    func cancelOpening() async {}

    init(store: ProjectStore, converterFolder: URL, openWork: OpenWork = OpenWork()) {
        self.store = store
        self.converterFolder = converterFolder
        observePlayer()
    }

    // MARK: Abrir

    func open(_ url: URL) async {
        if let saved = store.find(sourcePath: url.path) {
            await open(project: saved, at: url)
        } else {
            let bookmark = (try? url.bookmarkData()) ?? Data()
            await open(project: Project(sourcePath: url.path, bookmark: bookmark, settings: settings, review: ReviewState(duration: 0)), at: url)
        }
    }

    func open(project: Project) async {
        var stale = false
        // El marcador encuentra el vídeo aunque se haya movido o renombrado.
        let found = try? URL(resolvingBookmarkData: project.bookmark, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        await open(project: project, at: found ?? URL(filePath: project.sourcePath))
    }

    private func open(project: Project, at url: URL) async {
        self.project = project
        sourceURL = url
        guard FileManager.default.fileExists(atPath: url.path) else {
            history = History(project.review)
            phase = project.review.duration > 0 ? .sourceMissing : .failed(L("error.missing"))
            return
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
        let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        // Un vídeo convertido puede no abrirse aquí; en ese caso se comprueba después de convertirlo.
        relocationFailed = duration > 0 && abs(duration - project.review.duration) > 0.5
        guard !relocationFailed else { return }
        var current = project
        current.review = review
        await open(project: current, at: url)
    }

    /// Comprueba que el vídeo sigue en su sitio, por ejemplo al volver a la app.
    func checkSource() {
        guard phase == .ready, let sourceURL, !FileManager.default.fileExists(atPath: sourceURL.path) else { return }
        player.pause()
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
            self.asset = asset
            self.envelope = envelope
            if project.review.duration > 0 {
                settings = project.settings
                history = History(project.review)
            } else {
                settings.thresholdDB = envelope.map(SilenceDetector.suggestedThreshold) ?? settings.thresholdDB
                history = History(ReviewState(duration: duration))
            }
            phase = .ready
            redetect()
            selection = (review.segments.first { $0.decision == .pending } ?? review.segments.first)?.id
            save()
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
        return converted
    }

    private func fail(_ error: any Error) {
        guard !(error is CancellationError) else { return }
        phase = .failed(describe(error))
    }

    // MARK: Decisiones

    func isEnabled(_ command: AppCommand) -> Bool {
        if command == .showShortcuts { return true }
        guard phase == .ready else { return false }
        return switch command {
        case .undo: history.canUndo
        case .redo: history.canRedo
        case .cut, .keep, .previewJoin: selectedSegment != nil
        case .previous, .next: !review.segments.isEmpty
        case .cutAll: review.pendingCount > 0
        case .markRange: markedRange != nil
        case .export: outputDuration > 0
        case .playPause: player.currentItem != nil
        case .toggleOriginal, .showShortcuts: true
        }
    }

    func perform(_ command: AppCommand) {
        guard isEnabled(command) else { return }
        switch command {
        case .playPause: togglePlayback()
        case .previous: moveSelection(by: -1)
        case .next: moveSelection(by: 1)
        case .cut: decide(.cut)
        case .keep: decide(.keep)
        case .cutAll: change { $0.cutAllPending() }
        case .markRange: cutMarkedRange()
        case .previewJoin: previewJoin()
        case .toggleOriginal: showsOriginal.toggle()
        case .undo: history.undo(); afterHistoryMove()
        case .redo: history.redo(); afterHistoryMove()
        case .export: player.pause(); showsExport = true
        case .showShortcuts: showsShortcuts.toggle()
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
        let current = segments.firstIndex { $0.id == selection }
        let index = current.map { min(max($0 + step, 0), segments.count - 1) } ?? 0
        select(segments[index])
    }

    func select(_ segment: Segment) {
        selection = segment.id
        // Un poco antes, para oír cómo se llega al silencio.
        seek(to: max(segment.range.start - 1, 0))
    }

    private func change(_ edit: (inout ReviewState) -> Void) {
        let cuts = review.cuts
        history.apply(edit)
        afterChange(from: cuts)
    }

    private func afterHistoryMove() {
        redetect()
        if selectedSegment == nil { selection = review.segments.first?.id }
        afterChange(from: nil)
    }

    private func afterChange(from cuts: [TimeRange]?) {
        scheduleSave()
        if cuts != review.cuts { rebuildPreview() }
    }

    private func redetect() {
        guard let envelope else { return }
        history.amend { $0.replaceDetected(SilenceDetector.detect(in: envelope, settings: settings)) }
        if selectedSegment == nil { selection = review.segments.first { $0.decision == .pending }?.id }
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

    func export(to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let asset, let sourceURL else { throw MediaError.sourceMissing }
        checkSource()
        guard phase == .ready else { throw MediaError.sourceMissing }
        try await Exporter.export(asset, source: sourceURL, map: CutMap(duration: review.duration, cuts: review.cuts), to: destination, progress: progress)
    }

    func close() async {
        previewTask?.cancel()
        player.pause()
        saveNow()
    }

    func saveNow() {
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

    private func save() {
        guard review.duration > 0, var project else { return }
        project.settings = settings
        project.review = review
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
    case nil: error.localizedDescription
    }
}
