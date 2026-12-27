import AppKit
import AVFoundation
import Foundation
import Testing
import TijeraCore
import TijeraMedia
@testable import TijeraApp

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

@MainActor @Suite(.timeLimit(.minutes(4))) final class TakeModelTests {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appending(path: "tijera-tomas-\(UUID().uuidString)"))

    /// Un tono de 2000 Hz. El micrófono simulado lo entrega de golpe, como si llevara sonando desde que se abrió.
    private func opened(seconds: Double = 60, allowed: Bool = true, error: MediaError? = nil, isUnplugged: Bool = false,
                        words: [Word] = []) async throws -> EditorModel {
        let recording = Recording(requestAccess: { allowed }, microphone: {
            FakeMicrophone(Sounds.tone(2_000, seconds), error: error, isUnplugged: isUnplugged) { TakeRecorder.now }
        }, countdownStep: .milliseconds(20))
        let model = EditorModel(store: store, converterFolder: store.root.appending(path: "Conversor"),
                                transcribe: { asset, _, _ in
                                    // El vídeo dura 10 s; una toma, otra cosa.
                                    abs(try await asset.load(.duration).seconds - 10) < 0.2 ? [Word(text: "Hola", range: r(1, 2)), Word(text: "mundo.", range: r(3, 4))] : words
                                }, recording: recording)
        await model.open(try await FixtureMaker.video(duration: 10))
        await model.settle()
        return model
    }

    private func wait(_ model: EditorModel, until condition: (TakePhase) -> Bool) async throws {
        for _ in 0..<500 where !condition(model.takePhase) { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(model.takePhase), "\(model.takePhase)")
    }

    private func isRecording(_ phase: TakePhase) -> Bool { if case .recording = phase { true } else { false } }

    /// Graba sobre 3–5 hasta que se escucha en su sitio. El micrófono simulado da siempre más sonido del que cabe.
    private func reviewed(_ model: EditorModel, _ range: TimeRange = r(3, 5)) async throws -> Take {
        model.markedRange = range
        #expect(model.isEnabled(.record))
        model.perform(.record)
        try await wait(model, until: isRecording)
        model.perform(.record)
        await model.settleTake()
        guard case .review(let take, _) = model.takePhase else { throw MediaError.recordingFailed("\(model.takePhase)") }
        return take
    }

    private func heard(_ model: EditorModel) async throws -> [Float] {
        let item = try #require(model.player.currentItem)
        nonisolated(unsafe) let (asset, mix) = (item.asset, item.audioMix)
        return try await Sounds.heard(in: asset, mix: mix)
    }

    private func files(_ model: EditorModel) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: model.audioFolder!.path)) ?? []).filter { $0.hasPrefix("toma-") }
    }

    @Test func acceptedTakeReplacesTheVoice() async throws {
        let model = try await opened()
        let take = try await reviewed(model)
        #expect(take.range == r(3, 5) && take.fit != .fits && files(model) == [take.file])
        // Dura más que el tramo: hay que elegir antes de aceptar.
        #expect(!model.canAcceptTake)
        model.acceptTake()
        #expect(model.takePhase != .idle)
        model.fitTake(extending: false)
        await model.settle()
        var sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3.1, 4.9) > -30 && Sounds.tone(440, in: sound, 3.1, 4.9) < -60)
        #expect(model.takeKey(36))
        await model.settle()
        #expect(model.takePhase == .idle && model.audio?.tracks[0].takes.map(\.range) == [r(3, 5)] && model.markedRange == nil)
        sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3.1, 4.9) > -30 && Sounds.tone(2_000, in: sound, 5.1, 9) < -60 && Sounds.tone(440, in: sound, 5.1, 9) > -14)
        model.perform(.undo)
        await model.settle()
        #expect(model.audio?.tracks[0].takes.isEmpty == true)
        sound = try await heard(model)
        #expect(Sounds.tone(440, in: sound, 3.1, 4.9) > -14)
    }

    /// Al regrabar una pista silenciada hay que poder oír cómo queda.
    @Test func aTakeOnAMutedTrackIsHeard() async throws {
        let model = try await opened()
        model.toggleMute(try #require(model.currentTrack).id)
        _ = try await reviewed(model)
        model.fitTake(extending: false)
        await model.settle()
        var sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3.1, 4.9) > -30)
        model.acceptTake()
        await model.settle()
        sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3.1, 4.9) > -30)
        model.perform(.undo)
        #expect(model.audio?.tracks[0].isMuted == true)
    }

    /// La toma y la voz de alrededor suenan igual de fuerte.
    @Test func takeMatchesTheVoiceLevel() async throws {
        let model = try await opened()
        _ = try await reviewed(model)
        model.fitTake(extending: false)
        await model.settle()
        let sound = try await heard(model)
        #expect(abs(Sounds.level(sound, 3.2, 4.8) - Sounds.level(sound, 6, 9)) < 1)
    }

    @Test func extendingCoversExactlyTheTake() async throws {
        let model = try await opened()
        let take = try await reviewed(model)
        model.fitTake(extending: true)
        guard case .review(let extended, true) = model.takePhase else { Issue.record("\(model.takePhase)"); return }
        #expect(extended.range.start == 3)
        // La toma entera, sin salirse del vídeo.
        #expect(abs(extended.range.duration - min(take.length, 7)) < 0.001)
        #expect(model.canAcceptTake)
        model.acceptTake()
        #expect(model.audio?.tracks[0].takes.first?.range == extended.range)
    }

    @Test func discardingLeavesEverythingAsItWas() async throws {
        let model = try await opened()
        let before = model.history.current
        _ = try await reviewed(model)
        model.perform(.deselect)
        await model.settle()
        #expect(model.takePhase == .idle && model.history.current == before && files(model).isEmpty && model.markedRange == r(3, 5))
        let sound = try await heard(model)
        #expect(!model.player.isMuted && Sounds.tone(440, in: sound, 3.1, 4.9) > -14)
    }

    @Test func repeatingReplacesTheTake() async throws {
        let model = try await opened()
        let first = try await reviewed(model)
        model.perform(.record)
        try await wait(model, until: isRecording)
        model.perform(.playPause)
        await model.settleTake()
        #expect(files(model).count == 1 && files(model) != [first.file])
    }

    /// Un clic suelto en la línea de tiempo o en las pistas no toca nada.
    @Test func clicksDoNotDisturbATake() async throws {
        let model = try await opened(), before = model.history.current
        let take = try await reviewed(model)
        let view = TimelineNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 100))
        view.model = model
        view.mouseDown(with: try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 900, y: 50), modifierFlags: [], timestamp: 0,
                                                             windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        let track = try #require(model.currentTrack).id
        model.toggleMute(track)
        model.toggleSolo(track)
        model.setVolume(0.3, of: track)
        #expect(files(model) == [take.file] && model.history.current == before && model.solo == nil && model.markedRange == r(3, 5))
        guard case .review = model.takePhase else { Issue.record("\(model.takePhase)"); return }
    }

    @Test func acceptedTakeIsSavedAtOnceAndCanBeRemoved() async throws {
        let model = try await opened()
        let take = try await reviewed(model)
        model.fitTake(extending: false)
        model.acceptTake()
        store.sweep()
        #expect(files(model) == [take.file])
        #expect(!model.isEnabled(.removeTake))
        model.markedRange = r(4, 4.5)
        model.perform(.removeTake)
        await model.settle()
        #expect(model.audio?.tracks[0].takes.isEmpty == true)
        let sound = try await heard(model)
        #expect(Sounds.tone(440, in: sound, 3.1, 4.9) > -14)
    }

    @Test func captionsGeneratedLaterHearTheTake() async throws {
        let model = try await opened(words: [Word(text: "gente.", range: r(0.2, 0.9))])
        _ = try await reviewed(model, r(3, 4))
        model.fitTake(extending: false)
        model.acceptTake()
        #expect(!model.asksToUpdateCaptions)
        model.generateCaptions()
        await model.settleCaptions()
        #expect(model.captions?.captions.map(\.text) == ["Hola", "gente."])
    }

    @Test func captionsStayIfNothingIsHeard() async throws {
        let model = try await opened()
        model.generateCaptions()
        await model.settleCaptions()
        _ = try await reviewed(model, r(3, 4))
        model.fitTake(extending: false)
        model.acceptTake()
        model.updateCaptionsOfLastTake()
        await model.settleCaptions()
        #expect(model.captions?.captions.map(\.text) == ["Hola", "mundo."] && model.showsCaptions)
        #expect(model.captionPhase == .failed(L("take.captions.nothing")))
    }

    @Test func videoIsSilentWhileRecordingAndNothingElseWorks() async throws {
        let model = try await opened()
        model.markedRange = r(3, 5)
        model.perform(.record)
        try await wait(model, until: isRecording)
        #expect(model.player.isMuted && !model.isEnabled(.markRange) && !model.isEnabled(.undo) && !model.isEnabled(.export))
        for _ in 0..<200 where model.position < 3.2 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.position >= 3.2 && model.position < 9)
        await model.close()
        #expect(files(model).isEmpty && model.takePhase == .idle)
    }

    @Test func deniedMicrophoneLeavesTheRestWorking() async throws {
        let model = try await opened(allowed: false)
        model.markedRange = r(3, 5)
        model.perform(.record)
        await model.settleTake()
        guard case .failed(_, needsPermission: true) = model.takePhase else { Issue.record("\(model.takePhase)"); return }
        #expect(model.isEnabled(.markRange) && model.isEnabled(.export) && model.isEnabled(.record))
        #expect(model.takeKey(53) && model.takePhase == .idle)
    }

    @Test(arguments: [true, false]) func missingMicrophoneIsExplained(isUnplugged: Bool) async throws {
        let model = try await opened(error: isUnplugged ? nil : .noMicrophone, isUnplugged: isUnplugged)
        model.markedRange = r(3, 5)
        model.perform(.record)
        await model.settleTake()
        #expect(model.takePhase == .failed(describe(MediaError.noMicrophone), needsPermission: false))
        #expect(files(model).isEmpty && !model.player.isMuted)
    }

    @Test func cutInsideTheRangeIsShownWhileRecording() async throws {
        let model = try await opened()
        model.markedRange = r(3.5, 4)
        model.perform(.markRange)
        await model.settle()
        _ = try await reviewed(model)
        model.fitTake(extending: false)
        model.acceptTake()
        await model.settle()
        #expect(model.review.cuts == [r(3.5, 4)] && abs(model.outputDuration - 9.5) < 0.01)
        let sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3.05, 4.45) > -30 && Sounds.tone(2_000, in: sound, 4.6, 9) < -50)
    }

    @Test func captionsOfTheTakeAreReplacedAndUndoneTogether() async throws {
        let model = try await opened(words: [Word(text: "gente.", range: r(0.2, 0.9))])
        model.generateCaptions()
        await model.settleCaptions()
        #expect(model.captions?.captions.map(\.text) == ["Hola", "mundo."])
        _ = try await reviewed(model, r(3, 4))
        model.fitTake(extending: false)
        model.acceptTake()
        #expect(model.asksToUpdateCaptions)
        model.updateCaptionsOfLastTake()
        await model.settleCaptions()
        #expect(model.captions?.captions.map(\.text) == ["Hola", "gente."])
        #expect(abs((model.captions?.captions.last?.range.start ?? 0) - 3.2) < 0.01)
        model.perform(.undo)
        #expect(model.captions?.captions.map(\.text) == ["Hola", "mundo."] && model.audio?.tracks[0].takes.isEmpty == true)
    }
}
