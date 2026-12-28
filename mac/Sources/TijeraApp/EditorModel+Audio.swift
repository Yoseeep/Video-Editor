import AVFoundation
import TijeraCore
import TijeraMedia

typealias SeparateVoice = @Sendable (AVAsset, Int32, URL, @escaping @Sendable (Double) -> Void) async throws -> [TrackSource]

enum SeparationPhase: Equatable {
    case idle
    case working(Double)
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
    var isSeparating: Bool { if case .working = separation { true } else { false } }

    /// El tramo marcado ya está borrado en la pista elegida.
    var isMarkErased: Bool { markedRange.map { currentTrack?.isErased($0) == true } ?? false }

    func name(of source: TrackSource) -> String {
        let numbers = Set(audio?.tracks.map(\.id.number) ?? []).sorted()
        let number = numbers.count > 1 ? " \((numbers.firstIndex(of: source.number) ?? 0) + 1)" : ""
        return switch source {
        case .original: L("track.original") + number
        case .voice: L("track.voice") + number
        case .music: L("track.music") + number
        case .background: L("track.background") + number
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
        if isSplit {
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
                    amendAudio { edit in for number in numbers { edit.setMusic(found.contains(.music(number)), in: number) } }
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

    func loadEnvelope(of source: TrackSource) async throws {
        guard let asset, let audioFolder else { return }
        if let file = source.file {
            trackEnvelopes[source] = try await AudioAnalyzer.envelope(of: AVURLAsset(url: audioFolder.appending(path: file))) { _ in }
        } else {
            trackEnvelopes[source] = try await AudioAnalyzer.envelope(of: asset, trackID: source.number) { _ in }
        }
    }
}
