import AVFoundation
import TijeraCore
import TijeraMedia

typealias SeparateVoice = @Sendable (AVAsset, Int32, URL, @escaping @Sendable (Double) -> Void) async throws -> [TrackSource]

/// El modelo que mejora la música, que se descarga aparte.
struct MusicModel: Sendable {
    var isOffered = true
    var isInstalled: @Sendable () -> Bool
    var install: @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
    /// Devuelve `false` si no hay música.
    var improve: @Sendable (AVAsset, Int32, URL, @escaping @Sendable (Double) -> Void) async throws -> Bool
}

extension MusicModel {
    init(folder: URL) {
        isOffered = MusicImprover.isPublished
        isInstalled = { MusicImprover.isInstalled(in: folder) }
        install = { try await MusicImprover.install(into: folder, progress: $0) }
        improve = { try await MusicImprover.improve($0, trackID: $1, in: $2, models: folder, progress: $3) }
    }
}

/// Los modelos que dicen quién habla, que se descargan aparte.
struct SpeakerModel: Sendable {
    var isInstalled: @Sendable () -> Bool
    var install: @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void
    var turns: @Sendable (_ voice: URL, _ progress: @escaping @Sendable (Double) -> Void) async throws -> [SpeakerTurn]
}

extension SpeakerModel {
    init(folder: URL) {
        isInstalled = { SpeakerFinder.isInstalled(in: folder) }
        install = { try await SpeakerFinder.install(into: folder, progress: $0) }
        turns = { try await SpeakerFinder.turns(in: $0, models: folder, progress: $1) }
    }
}

enum SeparationPhase: Equatable {
    case idle
    case working(Double)
    case downloading(Double)
    case improving(Double)
    case findingSpeakers(Double)
    case failed(String)
}

extension EditorModel {
    // MARK: Pistas

    /// Con una sola pista se ve la onda de siempre.
    var showsTracks: Bool { (audio?.tracks.count ?? 0) > 1 }
    var visibleTracks: [AudioTrack] { audio?.tracks.filter { !$0.isRemoved } ?? [] }

    /// La pista sobre la que actúan los botones y los atajos.
    var currentTrack: AudioTrack? { visibleTracks.first { $0.id == activeTrack } ?? visibleTracks.first }

    var isSplit: Bool { currentTrack.map { audio?.isSplit($0.id.number) == true } ?? false }
    var isSeparating: Bool { switch separation { case .working, .downloading, .improving, .findingSpeakers: true; case .idle, .failed: false } }
    var hasFineMusic: Bool { currentTrack.map { audio?.hasFineMusic($0.id.number) == true } ?? false }

    var isDivided: Bool { currentTrack.map { audio?.isDivided($0.id.number) == true } ?? false }

    /// Las pistas de cada persona comparten la onda de la voz.
    func envelope(of source: TrackSource) -> LevelEnvelope? {
        if case .speaker(let id, _) = source { trackEnvelopes[.voice(id)] } else { trackEnvelopes[source] }
    }

    /// El tramo marcado ya está borrado en la pista elegida.
    var isMarkErased: Bool { markedRange.map { currentTrack?.isErased($0) == true } ?? false }

    func name(of source: TrackSource) -> String {
        let numbers = Set(audio?.tracks.map(\.id.number) ?? []).sorted()
        let number = numbers.count > 1 ? " \((numbers.firstIndex(of: source.number) ?? 0) + 1)" : ""
        if let given = audio?[source]?.name { return given }
        return switch source {
        case .original: L("track.original") + number
        case .voice: L("track.voice") + number
        case .speaker(_, let person): L("track.speaker", person + 1) + (number.isEmpty ? "" : " (\(L("track.voice"))\(number))")
        case .music, .fineMusic: L("track.music") + number
        case .background, .fineBackground: L("track.background") + number
        }
    }

    // MARK: Editar

    func editAudio(merging part: String? = nil, _ change: (inout AudioEdit) -> Void) {
        guard !takePhase.isBusy else { return }
        let old = audio
        apply(merging: part.map { AnyHashable($0) }) { if $0.audio != nil { change(&$0.audio!) } }
        audioChanged(from: old)
    }

    /// Mover el control da muchos valores seguidos: cuentan como un solo paso.
    func setVolume(_ volume: Double, of source: TrackSource) {
        // Cerca del 100 % se queda en el original.
        editAudio(merging: "volumen \(source)") { $0.update(source) { $0.volume = abs(volume - 1) < 0.04 ? 1 : volume } }
    }

    func selectNextTrack() {
        let tracks = visibleTracks
        guard let index = tracks.firstIndex(where: { $0.id == currentTrack?.id }) else { return }
        activeTrack = tracks[(index + 1) % tracks.count].id
    }

    func toggleSolo(_ source: TrackSource) {
        guard !takePhase.isBusy else { return }
        solo = solo == source ? nil : source
    }

    func toggleMute(_ source: TrackSource) {
        editAudio { $0.update(source) { $0.isMuted.toggle() } }
    }

    func removeTrack(_ source: TrackSource) {
        guard visibleTracks.count > 1 else { return }
        editAudio { $0.update(source) { $0.isRemoved = true } }
    }

    /// Calla el tramo marcado solo en la pista elegida o, si ya lo estaba, lo recupera.
    func eraseMarkedRange() {
        guard let range = markedRange, let track = currentTrack else { return }
        let isErased = isMarkErased
        editAudio { $0.update(track.id) { if isErased { $0.restore(range) } else { $0.erase(range) } } }
    }

    // MARK: Separar

    /// Lo que ocupará la separación mientras se guarde el trabajo.
    var separationBytes: Int { VoiceSeparator.estimatedBytes(duration: review.duration) }

    /// Separa la pista elegida o vuelve al sonido original.
    func toggleSeparation() {
        guard let number = currentTrack?.id.number else { return }
        if !missingVoices.isEmpty {
            separate(missingVoices)
        } else if isSplit {
            editAudio { $0.join(number) }
        } else if [TrackSource.voice(number), .background(number)].allSatisfy(hasFile), trackEnvelopes[.voice(number)] != nil {
            // Ya se había separado antes: no hay que repetirlo.
            let hasMusic = hasFile(for: .music(number))
            editAudio { $0.split(number); $0.setMusic(hasMusic, in: number) }
        } else {
            asksToSeparate = true
        }
    }

    func separate() {
        guard let number = currentTrack?.id.number else { return }
        separate([number])
    }

    /// Lo que hace ahora la tecla de separar.
    var separationTitle: String {
        if !missingVoices.isEmpty { return L("separation.again") }
        return isSplit ? L("track.join") : AppCommand.separate.title
    }

    /// Mientras tanto se puede seguir editando.
    func separate(_ numbers: [Int32]) {
        guard phase == .ready, let asset, let folder = audioFolder else { return }
        let previous = separationTask
        previous?.cancel()
        separation = .working(0)
        separationTask = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            do {
                var found: Set<TrackSource> = []
                for number in numbers {
                    let sources = try await separateVoice(asset, number, folder) { [weak self] value in
                        Task { @MainActor in if case .working = self?.separation { self?.separation = .working(value) } }
                    }
                    for source in sources { try await loadEnvelope(of: source) }
                    found.formUnion(sources)
                }
                try Task.checkCancellation()
                separation = .idle
                if numbers.allSatisfy({ audio?.isSplit($0) == true }) {
                    // Los archivos se habían perdido o eran de una versión anterior: ya se puede oír lo editado.
                    amendAudio { edit in for number in numbers { edit.setFineMusic(false, in: number); edit.setMusic(found.contains(.music(number)), in: number) } }
                    voicesChanged()
                    rebuildPreview()
                } else {
                    editAudio { edit in for number in numbers { edit.split(number); edit.setMusic(found.contains(.music(number)), in: number) } }
                }
            } catch {
                if !Task.isCancelled { separation = .failed(describe(error)) }
            }
        }
    }

    // MARK: Dividir por persona

    /// Una pista para cada persona, o de nuevo una sola voz.
    func toggleDivision() {
        guard let number = currentTrack?.id.number, isSplit else { return }
        if isDivided {
            editAudio { $0.unite(number) }
        } else if speakerModel.isInstalled() {
            divideVoice()
        } else {
            asksToDivideVoice = true
        }
    }

    /// Descarga los modelos si hace falta. Mientras tanto se puede seguir editando.
    func divideVoice() {
        guard phase == .ready, isSplit, !isDivided, !isSeparating, let number = currentTrack?.id.number,
              let voice = audioFolder?.appending(path: TrackSource.voice(number).file!) else { return }
        separation = speakerModel.isInstalled() ? .findingSpeakers(0) : .downloading(0)
        let duration = review.duration
        separationTask = Task {
            do {
                if !speakerModel.isInstalled() {
                    try await speakerModel.install { [weak self] value in
                        Task { @MainActor in if case .downloading = self?.separation { self?.separation = .downloading(value) } }
                    }
                    try Task.checkCancellation()
                    separation = .findingSpeakers(0)
                }
                let turns = try await speakerModel.turns(voice) { [weak self] value in
                    Task { @MainActor in if case .findingSpeakers = self?.separation { self?.separation = .findingSpeakers(value) } }
                }.arranged(duration: duration)
                try Task.checkCancellation()
                let people = Set(turns.map(\.speaker)).count
                guard people > 1 else { separation = .failed(L(people == 1 ? "error.oneSpeaker" : "error.noSpeaker")); return }
                separation = .idle
                editAudio { $0.divide(number, by: turns) }
            } catch {
                if !Task.isCancelled { separation = .failed(describe(error)) }
            }
        }
    }

    /// Sin nombre, vuelve a «Persona 1».
    func rename(_ source: TrackSource, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != self.name(of: source) else { return }
        editAudio { $0.update(source) { $0.name = name.isEmpty ? nil : name } }
    }

    // MARK: Mejorar la música

    /// Lo que ocupará mientras se guarde el trabajo.
    var fineMusicBytes: Int { MusicImprover.estimatedBytes(duration: review.duration) }

    /// Cambia la música y el ambiente por los mejorados, o vuelve a los de antes.
    func toggleFineMusic() {
        guard let number = currentTrack?.id.number, isSplit else { return }
        if hasFineMusic {
            setFineMusic(false, in: number)
        } else if [TrackSource.fineMusic(number), .fineBackground(number)].allSatisfy(hasFile) {
            setFineMusic(true, in: number)
        } else {
            asksToImproveMusic = true
        }
    }

    /// La pista elegida y la que suena sola siguen siéndolo, para poder comparar.
    private func setFineMusic(_ isFine: Bool, in number: Int32) {
        let hadMusic = hasFile(for: .music(number)), active = activeTrack, solo = solo
        editAudio {
            $0.setFineMusic(isFine, in: number)
            if !isFine { $0.setMusic(hadMusic, in: number) }
        }
        let pairs: [(TrackSource, TrackSource)] = [(.music(number), .fineMusic(number)), (.background(number), .fineBackground(number))]
        func counterpart(_ source: TrackSource?) -> TrackSource? {
            let other = pairs.first { source == (isFine ? $0.0 : $0.1) }.map { isFine ? $0.1 : $0.0 } ?? source
            return other.flatMap { audio?[$0]?.isRemoved == false ? $0 : nil }
        }
        activeTrack = counterpart(active) ?? activeTrack
        self.solo = counterpart(solo)
    }

    /// Descarga el modelo si hace falta. Mientras tanto se puede seguir editando.
    func improveMusic() {
        guard phase == .ready, isSplit, !isSeparating, let number = currentTrack?.id.number, let asset, let folder = audioFolder else { return }
        separation = musicModel.isInstalled() ? .improving(0) : .downloading(0)
        separationTask = Task {
            do {
                if !musicModel.isInstalled() {
                    try await musicModel.install { [weak self] value in
                        Task { @MainActor in if case .downloading = self?.separation { self?.separation = .downloading(value) } }
                    }
                    try Task.checkCancellation()
                    separation = .improving(0)
                }
                let found = try await musicModel.improve(asset, number, folder) { [weak self] value in
                    Task { @MainActor in if case .improving = self?.separation { self?.separation = .improving(value) } }
                }
                guard found else {
                    if !Task.isCancelled { separation = .failed(L("error.noMusic")) }
                    return
                }
                for source in [TrackSource.fineMusic(number), .fineBackground(number)] { try await loadEnvelope(of: source) }
                try Task.checkCancellation()
                separation = .idle
                setFineMusic(true, in: number)
            } catch {
                if !Task.isCancelled { separation = .failed(describe(error)) }
            }
        }
    }

    func cancelSeparation() {
        separationTask?.cancel()
        if isSeparating { separation = .idle }
    }

    func settleSeparation() async {
        await separationTask?.value
    }

    // MARK: Archivos

    var audioFolder: URL? { projectID.map(store.folder(for:)) }

    /// Los cambios de sonido, si los hay y están todos sus archivos.
    var sound: Sound? {
        guard var audio, let audioFolder else { return nil }
        // La toma que se está escuchando aún no forma parte del trabajo.
        if case .review(let take, _) = takePhase, let takeTarget { audio.add(take, to: takeTarget.track) }
        guard audio != AudioEdit(originals: originalTracks), missingVoices.isEmpty else { return nil }
        return Sound(edit: audio, folder: audioFolder, solo: solo)
    }

    /// Pistas separadas cuyos archivos ya no están.
    var missingVoices: [Int32] {
        Set(audio?.tracks.map(\.id).filter { $0.file != nil && !hasFile(for: $0) }.map(\.number) ?? []).sorted()
    }

    private func hasFile(for source: TrackSource) -> Bool {
        guard let audioFolder, let file = source.file else { return false }
        return FileManager.default.fileExists(atPath: audioFolder.appending(path: file).path)
    }

    /// Al volver a unas pistas que no se habían usado desde que se abrió el trabajo, falta su onda.
    func loadMissingEnvelopes() {
        let missing = (audio?.tracks.map(\.id) ?? []).filter { $0.file != nil && envelope(of: $0) == nil && hasFile(for: $0) }
        guard !missing.isEmpty else { return }
        let previous = envelopeTask, project = projectID
        envelopeTask = Task {
            await previous?.value
            for source in missing where projectID == project && envelope(of: source) == nil { try? await loadEnvelope(of: source) }
        }
    }

    func loadEnvelope(of source: TrackSource) async throws {
        guard let asset, let audioFolder else { return }
        if case .speaker(let id, _) = source { return try await loadEnvelope(of: .voice(id)) }
        if let file = source.file {
            trackEnvelopes[source] = try await AudioAnalyzer.envelope(of: AVURLAsset(url: audioFolder.appending(path: file))) { _ in }
        } else {
            trackEnvelopes[source] = try await AudioAnalyzer.envelope(of: asset, trackID: source.number) { _ in }
        }
    }
}
