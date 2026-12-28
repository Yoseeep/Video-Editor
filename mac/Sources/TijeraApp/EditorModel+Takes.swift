import AVFoundation
import TijeraCore
import TijeraMedia

enum TakePhase: Equatable {
    case idle
    case countdown(Int)
    /// Segundos grabados.
    case recording(Double)
    /// Se escucha en su sitio. `extends` dice si tapa lo que hay después; `nil` si aún hay que decidirlo.
    case review(Take, extends: Bool?)
    case failed(String, needsPermission: Bool)

    /// Hay una toma a medias.
    var isBusy: Bool {
        switch self {
        case .idle, .failed: false
        default: true
        }
    }
}

/// Lo que hace falta para grabar. En las pruebas se cambia.
struct Recording {
    var requestAccess: @Sendable () async -> Bool = SystemMicrophone.requestAccess
    var microphone: @Sendable () -> any Microphone = { SystemMicrophone() }
    var countdownStep = Duration.seconds(1)
}

extension EditorModel {
    /// Lo que se sigue grabando después del final del tramo, por si la frase es más larga.
    private static let overtime = 5.0

    /// En la música y en el ambiente no hay voz que corregir.
    var canRecord: Bool {
        guard markedRange != nil, !isSeparating, missingVoices.isEmpty, let track = currentTrack else { return false }
        return switch track.id {
        case .original, .voice, .speaker: true
        case .music, .background, .fineMusic, .fineBackground: false
        }
    }

    /// Sin separar la voz, la toma sustituye todo el sonido del tramo.
    var takeReplacesEverything: Bool { if case .original = takeTarget?.track { true } else { false } }
    var takeRange: TimeRange? { takeTarget?.range }
    var canAcceptTake: Bool { if case .review(let take, let extends) = takePhase { extends != nil || take.fit == .fits } else { false } }

    // MARK: Teclas

    func isEnabledDuringTake(_ command: AppCommand) -> Bool {
        switch (command, takePhase) {
        case (.record, .recording), (.record, .review), (.playPause, .recording), (.playPause, .review), (.deselect, _): true
        default: false
        }
    }

    func performDuringTake(_ command: AppCommand) {
        switch (command, takePhase) {
        case (.record, .recording), (.playPause, .recording): finishTake()
        case (.record, .review): repeatTake()
        case (.playPause, .review): listenToTake()
        case (.deselect, _): discardTake()
        default: break
        }
    }

    /// Return acepta y Esc cierra un aviso. Devuelve `true` si la tecla ya ha hecho algo.
    func takeKey(_ code: UInt16) -> Bool {
        switch (code, takePhase) {
        case (36, .review), (76, .review):
            if canAcceptTake { acceptTake() }
            return true
        case (53, .failed):
            discardTake()
            return true
        default: return false
        }
    }

    // MARK: Grabar

    func startTake() {
        guard canRecord, let track = currentTrack, let range = markedRange else { return }
        startTake(on: track.id, range)
    }

    private func startTake(on track: TrackSource, _ range: TimeRange) {
        takeTask?.cancel()
        player.pause()
        takeTarget = (track, range)
        // Con otra pista sola no se oiría la toma.
        if solo != track { solo = nil }
        takePhase = .countdown(3)
        // Con un corte dentro del tramo, la imagen iría más deprisa que la voz.
        rebuildPreview(uncut: review.cuts.contains { $0.overlaps(range) })
        takeTask = Task {
            do {
                guard await recording.requestAccess() else { throw MediaError.microphoneDenied }
                try Task.checkCancellation()
                let recorder = TakeRecorder(microphone: recording.microphone())
                // Se abre antes de la cuenta atrás porque algunos micrófonos tardan en arrancar.
                try recorder.start()
                takeRecorder = recorder
                await settle()
                for seconds in [3, 2, 1] {
                    takePhase = .countdown(seconds)
                    try await Task.sleep(for: recording.countdownStep)
                    if recorder.isLost() { throw MediaError.noMicrophone }
                }
                takeMark = try await startVideo(at: range.start)
                try await follow(recorder, until: range.duration + Self.overtime)
            } catch {
                if !Task.isCancelled { failTake(error) }
            }
        }
    }

    /// Pone el vídeo en marcha, sin sonido, en un instante exacto del reloj, y devuelve ese instante.
    private func startVideo(at time: Double) async throws -> Double {
        let start = CMTime(seconds: previewTime(of: time), preferredTimescale: 90_000)
        await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .zero)
        for _ in 0..<100 where player.currentItem?.status != .readyToPlay { try await Task.sleep(for: .milliseconds(20)) }
        try Task.checkCancellation()
        // Sin sonido, para que no entre por el micrófono.
        player.isMuted = true
        let mark = TakeRecorder.now + 0.1
        if player.currentItem?.status == .readyToPlay {
            // Con la espera automática, macOS no admite una hora exacta.
            player.automaticallyWaitsToMinimizeStalling = false
            player.setRate(1, time: start, atHostTime: CMClockMakeHostTimeFromSystemUnits(AVAudioTime.hostTime(forSeconds: mark)))
        }
        takePhase = .recording(0)
        return mark
    }

    private func follow(_ recorder: TakeRecorder, until limit: Double) async throws {
        guard let mark = takeMark else { return }
        while true {
            try await Task.sleep(for: .milliseconds(50))
            if recorder.isLost(since: mark) { throw MediaError.noMicrophone }
            let elapsed = TakeRecorder.now - mark
            if elapsed >= limit { return finishTake() }
            takePhase = .recording(max(elapsed, 0))
        }
    }

    func finishTake() {
        guard case .recording = takePhase, let recorder = takeRecorder, let mark = takeMark, let target = takeTarget, let folder = audioFolder else { return }
        takeTask?.cancel()
        stopVideo()
        takeRecorder = nil
        let name = "toma-\(UUID().uuidString).m4a"
        let file = folder.appending(path: name)
        takeTask = Task {
            var isKept = false
            defer { if !isKept { try? FileManager.default.removeItem(at: file) } }
            do {
                // Una toma larga tarda en guardarse.
                let length = try await Task.detached { try recorder.finish(from: mark, to: file) }.value
                let envelope = try await AudioAnalyzer.envelope(of: AVURLAsset(url: file)) { _ in }
                try Task.checkCancellation()
                var take = Take(file: name, length: length, range: target.range)
                if let level = envelope?.speechLevel(), let voice = voiceLevel(around: target) { take.gain = matchingGain(take: level, voice: voice) }
                // Lo normal es tardar un poco en parar: si lo que sobra no lleva voz, se propone recortarlo.
                let isTailQuiet = envelope?.isQuiet(in: TimeRange(start: target.range.duration, end: max(length, target.range.duration))) == true
                takePhase = .review(take, extends: isTailQuiet && take.fit != .fits ? false : nil)
                isKept = true
                listenToTake()
            } catch {
                if !Task.isCancelled { failTake(error) }
            }
        }
    }

    /// Cómo de alto se habla cerca del tramo o, si ahí no se habla, en todo el vídeo.
    private func voiceLevel(around target: (track: TrackSource, range: TimeRange)) -> Float? {
        let envelope = envelope(of: target.track) ?? envelope
        return envelope?.speechLevel(in: TimeRange(start: target.range.start - 5, end: target.range.end + 5)) ?? envelope?.speechLevel()
    }

    private func failTake(_ error: any Error) {
        takeRecorder?.cancel()
        takeRecorder = nil
        stopVideo()
        takePhase = .failed(describe(error), needsPermission: error as? MediaError == .microphoneDenied)
        rebuildPreview()
    }

    private func stopVideo() {
        player.pause()
        player.isMuted = false
        player.automaticallyWaitsToMinimizeStalling = true
        takeMark = nil
    }

    /// Espera a que termine lo que esté haciendo la toma.
    func settleTake() async {
        await takeTask?.value
        await settle()
    }

    // MARK: Revisar

    /// Reproduce la toma en su sitio, con un poco de antes y de después.
    func listenToTake() {
        guard case .review(let take, _) = takePhase else { return }
        rebuildPreview(around: take.range)
    }

    /// Elige qué hacer con una toma más larga que el tramo.
    func fitTake(extending: Bool) {
        guard case .review(var take, _) = takePhase, let range = takeRange else { return }
        take.range = extending ? TimeRange(start: range.start, end: min(range.start + take.length, review.duration)) : range
        takePhase = .review(take, extends: extending)
        listenToTake()
    }

    func acceptTake() {
        guard canAcceptTake, case .review(let take, _) = takePhase, let target = takeTarget else { return }
        takePhase = .idle
        takeTarget = nil
        player.pause()
        editAudio { $0.add(take, to: target.track) }
        markedRange = nil
        lastTake = (take, history.current)
        // Si la app se cierra de golpe, la limpieza no debe tomarla por un archivo suelto.
        saveNow()
        let isSubtitled = captions?.captions.contains { $0.range.overlaps(take.range) } == true
        if canEditCaptions { asksToUpdateCaptions = isSubtitled } else { asksLater = isSubtitled }
    }

    func repeatTake() {
        guard let target = takeTarget else { return }
        deleteTakeFile()
        startTake(on: target.track, target.range)
    }

    /// Lo deja todo como estaba.
    func discardTake() {
        cancelTake()
        rebuildPreview()
    }

    func cancelTake() {
        guard takePhase != .idle else { return }
        takeTask?.cancel()
        takeRecorder?.cancel()
        takeRecorder = nil
        deleteTakeFile()
        stopVideo()
        takePhase = .idle
        takeTarget = nil
    }

    private func deleteTakeFile() {
        guard case .review(let take, _) = takePhase, let audioFolder else { return }
        try? FileManager.default.removeItem(at: audioFolder.appending(path: take.file))
    }

    // MARK: Subtítulos

    /// Escucha la última toma y cambia los subtítulos de su tramo.
    func updateCaptionsOfLastTake() {
        guard let (take, result) = lastTake, let language = captions?.language, canEditCaptions else { return }
        commitDraft()
        captionPhase = .working(.listening(0))
        let lineLength = CaptionRenderer.lineLength(for: videoSize)
        captionTask = Task {
            defer {
                if asksLater { asksToUpdateCaptions = !Task.isCancelled }
                asksLater = false
            }
            do {
                let words = try await self.words(in: take, language)
                try Task.checkCancellation()
                // Mejor los de antes que ninguno.
                guard !words.isEmpty else { return captionsFailed(L("take.captions.nothing")) }
                captionPhase = .idle
                // Mientras se escuchaba, la toma se ha podido deshacer.
                guard audio?.files.contains(take.file) == true else { return }
                // Si no se ha hecho nada más, se deshace junto con la toma.
                replaceCaptions(joining: history.current == result) { $0.replace(take.range, with: words, lineLength: lineLength) }
            } catch {
                if !Task.isCancelled { captionsFailed(describe(error)) }
            }
        }
    }

    /// El aviso está en el panel de subtítulos, que puede estar cerrado.
    private func captionsFailed(_ message: String) {
        captionPhase = .failed(message)
        showsCaptions = true
    }
}

extension AudioEdit {
    /// Una toma siempre se oye, aunque la pista estuviera silenciada.
    mutating func add(_ take: Take, to source: TrackSource) {
        update(source) {
            $0.add(take)
            $0.isMuted = false
        }
    }
}
