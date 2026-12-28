import AppKit
import AVFoundation
import Foundation
import SwiftUI
import Synchronization
import Testing
import TijeraCore
import TijeraMedia
@testable import TijeraApp

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

/// Una separación simulada: la voz (1000 Hz) calla en 1–2 y 5–8; el fondo (3000 Hz) suena siempre.
private func fakeSeparation(_ asset: AVAsset, _ id: Int32, _ folder: URL, _ progress: @Sendable (Double) -> Void) async throws -> [TrackSource] {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var voice = Sounds.tone(1_000, 10)
    for range in [48_000..<96_000, 240_000..<384_000] { for index in range { voice[index] = 0 } }
    try Sounds.write([voice], to: folder.appending(path: "voz-\(id).m4a"), compressed: true)
    try Sounds.write([Sounds.tone(3_000, 10)], to: folder.appending(path: "ambiente-\(id).m4a"), compressed: true)
    progress(1)
    return [.voice(id), .background(id)]
}

/// Lo mismo, con música (2000 Hz).
private func fakeSeparationWithMusic(_ asset: AVAsset, _ id: Int32, _ folder: URL, _ progress: @Sendable (Double) -> Void) async throws -> [TrackSource] {
    _ = try await fakeSeparation(asset, id, folder, progress)
    try Sounds.write([Sounds.tone(2_000, 10)], to: folder.appending(path: "musica-\(id).m4a"), compressed: true)
    return [.voice(id), .music(id), .background(id)]
}

private actor Calls {
    private(set) var count = 0
    func add() { count += 1 }
}

@MainActor @Suite(.timeLimit(.minutes(4))) final class AudioModelTests {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appending(path: "tijera-pistas-\(UUID().uuidString)"))

    private func model(_ separate: @escaping SeparateVoice = fakeSeparation, music: MusicModel? = nil, speakers: SpeakerModel? = nil) -> EditorModel {
        EditorModel(store: store, converterFolder: store.root.appending(path: "Conversor"), separateVoice: separate, musicModel: music, speakerModel: speakers)
    }

    /// Vídeo de 10 s con silencios en 2–3 y 6–8, ya abierto.
    private func opened(_ separate: @escaping SeparateVoice = fakeSeparation, secondTrack: [TimeRange]? = nil, music: MusicModel? = nil, speakers: SpeakerModel? = nil) async throws -> (EditorModel, URL) {
        let url = try await FixtureMaker.video(duration: 10, silences: [r(2, 3), r(6, 8)], secondTrack: secondTrack)
        let model = model(separate, music: music, speakers: speakers)
        await model.open(url)
        await model.settle()
        return (model, url)
    }

    private func separated() async throws -> (EditorModel, Int32) {
        let (model, _) = try await opened()
        model.separate()
        await model.settleSeparation()
        await model.settle()
        return (model, try #require(model.currentTrack).id.number)
    }

    private func heard(_ model: EditorModel) async throws -> [Float] {
        let item = try #require(model.player.currentItem)
        nonisolated(unsafe) let (asset, mix) = (item.asset, item.audioMix)
        return try await Sounds.heard(in: asset, mix: mix)
    }

    @Test func singleTrackLooksAsBefore() async throws {
        let (model, _) = try await opened()
        #expect(!model.showsTracks && model.isEnabled(.separate) && !model.isEnabled(.nextTrack) && !model.isEnabled(.muteTrack))
        model.perform(.separate)
        #expect(model.asksToSeparate && !model.isSeparating)
    }

    @Test func videoWithoutSoundHasNoTracks() async throws {
        let model = model()
        await model.open(try await FixtureMaker.video(duration: 2, silences: nil))
        #expect(model.audio == nil && !model.isEnabled(.separate) && !model.isEnabled(.eraseInTrack))
    }

    @Test func separatingKeepsDecisionsAndMeasuresTheVoice() async throws {
        let (model, _) = try await opened()
        model.perform(.keep)
        let kept = try #require(model.review.segments.first)
        #expect(kept.decision == .keep)
        model.separate()
        #expect(model.isSeparating && model.isEnabled(.cut))
        await model.settleSeparation()
        #expect(model.separation == .idle && model.showsTracks)
        #expect(model.visibleTracks.map(\.id) == [.voice(model.originalTracks[0]), .background(model.originalTracks[0])])
        #expect(model.review.segments.contains(kept))
        let pending = model.review.segments.filter { $0.decision == .pending }.map(\.range)
        #expect(pending.count == 2 && abs(pending[0].start - 1.2) < 0.05 && abs(pending[1].start - 5.2) < 0.05 && abs(pending[1].end - 7.8) < 0.05, "\(pending)")
        #expect(model.trackEnvelopes.count == 2)
    }

    @Test func undoGoesBackToTheOriginalSound() async throws {
        let (model, id) = try await separated()
        model.perform(.undo)
        await model.settle()
        #expect(!model.showsTracks && model.review.segments.map { ($0.range.start * 10).rounded() } == [22, 62])
        model.perform(.redo)
        await model.settle()
        #expect(model.audio?.isSplit(id) == true)
        model.perform(.separate)
        #expect(!model.showsTracks)
        // Los archivos siguen ahí: no hay que esperar otra vez.
        model.perform(.separate)
        #expect(model.showsTracks && !model.asksToSeparate)
    }

    @Test func oneUndoForCutsAndAudio() async throws {
        let (model, id) = try await separated()
        model.perform(.cut)
        let cuts = model.review.cuts
        model.editAudio { $0.update(.voice(id)) { $0.volume = 0.5 } }
        model.perform(.undo)
        #expect(model.audio?[.voice(id)]?.volume == 1 && model.review.cuts == cuts)
        model.perform(.undo)
        #expect(model.review.cuts.isEmpty && model.audio?.isSplit(id) == true)
    }

    @Test func volumeDragIsOneStepAndIsHeardAtOnce() async throws {
        let (model, id) = try await separated()
        let item = model.player.currentItem
        for step in (0...9).reversed() { model.setVolume(Double(step) / 10, of: .background(id)) }
        #expect(model.player.currentItem === item)
        let sound = try await heard(model)
        #expect(Sounds.tone(3_000, in: sound, 0.2, 0.8) < -60 && Sounds.tone(1_000, in: sound, 0.2, 0.8) > -14)
        model.perform(.undo)
        #expect(model.audio?[.background(id)]?.volume == 1)
        model.setVolume(1.02, of: .voice(id))
        #expect(model.audio?[.voice(id)]?.volume == 1)
    }

    @Test func eraseActsOnTheActiveTrackOnly() async throws {
        let (model, id) = try await separated()
        #expect(!model.isEnabled(.eraseInTrack))
        model.perform(.nextTrack)
        #expect(model.currentTrack?.id == .background(id))
        model.markedRange = r(3, 4)
        model.perform(.eraseInTrack)
        #expect(model.audio?[.background(id)]?.erased == [r(3, 4)] && model.audio?[.voice(id)]?.erased == [])
        let sound = try await heard(model)
        #expect(Sounds.tone(3_000, in: sound, 3.1, 3.9) < -60 && Sounds.tone(1_000, in: sound, 3.1, 3.9) > -14)
        #expect(model.isMarkErased && model.outputDuration > 9.9)
        model.perform(.eraseInTrack)
        #expect(model.audio?[.background(id)]?.erased == [])
    }

    @Test func soloIsNotExportedNorSaved() async throws {
        let (model, id) = try await separated()
        model.setVolume(0.5, of: .voice(id))
        model.activeTrack = .background(id)
        model.perform(.soloTrack)
        var sound = try await heard(model)
        #expect(Sounds.tone(1_000, in: sound, 3, 4) < -60 && Sounds.tone(3_000, in: sound, 3, 4) > -14)
        let output = try FixtureMaker.folder().appending(path: "salida.mp4")
        try await model.export(to: output) { _ in }
        sound = try await Sounds.heard(in: AVURLAsset(url: output))
        #expect(Sounds.tone(1_000, in: sound, 3, 4) > -20 && Sounds.tone(3_000, in: sound, 3, 4) > -14)
        #expect(model.solo == .background(id))
        model.perform(.soloTrack)
        #expect(model.solo == nil)
    }

    @Test func lastTrackCannotBeRemoved() async throws {
        let (model, id) = try await separated()
        model.solo = .voice(id)
        model.perform(.removeTrack)
        #expect(model.visibleTracks.map(\.id) == [.background(id)] && model.solo == nil && !model.isEnabled(.removeTrack))
        model.perform(.undo)
        #expect(model.visibleTracks.count == 2)
    }

    @Test func reopeningRestoresTracks() async throws {
        let (model, url) = try await opened()
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number
        model.setVolume(0.5, of: .background(id))
        await model.close()
        store.sweep()
        let calls = Calls()
        let other = self.model { asset, id, folder, progress in await calls.add(); return try await fakeSeparation(asset, id, folder, progress) }
        await other.open(url)
        await other.settle()
        #expect(other.audio?[.background(id)]?.volume == 0.5 && other.trackEnvelopes.count == 2 && other.isEnabled(.export))
        #expect(await calls.count == 0)
    }

    @Test func musicHasItsOwnTrack() async throws {
        let (model, _) = try await opened(fakeSeparationWithMusic)
        model.separate()
        await model.settleSeparation()
        await model.settle()
        let id = try #require(model.currentTrack).id.number
        #expect(model.visibleTracks.map(\.id) == [.voice(id), .music(id), .background(id)] && model.trackEnvelopes.count == 3)
        #expect(Set(model.visibleTracks.map { model.name(of: $0.id) }).count == 3)
        model.toggleMute(.music(id))
        let sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3, 4) < -60 && Sounds.tone(1_000, in: sound, 3, 4) > -14 && Sounds.tone(3_000, in: sound, 3, 4) > -14)
        // Solo se regraba la voz.
        model.markedRange = r(3, 4)
        for (source, records) in [(TrackSource.voice(id), true), (.music(id), false), (.background(id), false)] {
            model.activeTrack = source
            #expect(model.canRecord == records)
        }
        // Volver al original y separar otra vez no pierde la música ni repite el trabajo.
        model.perform(.separate)
        #expect(!model.showsTracks)
        model.perform(.separate)
        #expect(model.visibleTracks.count == 3 && !model.asksToSeparate)
    }

    // MARK: Dividir por persona

    private func fakeSpeakers(installed: Bool = true, _ turns: [SpeakerTurn]) -> SpeakerModel {
        let ready = Mutex(installed)
        return SpeakerModel(isInstalled: { ready.withLock { $0 } }, install: { _ in ready.withLock { $0 = true } }, turns: { voice, _ in
            guard voice.lastPathComponent.hasPrefix("voz-"), FileManager.default.fileExists(atPath: voice.path) else { throw MediaError.sourceMissing }
            return turns
        })
    }

    @Test func everyPersonHasATrack() async throws {
        let turns = [SpeakerTurn(speaker: 0, range: r(0, 3)), SpeakerTurn(speaker: 1, range: r(3, 5)), SpeakerTurn(speaker: 0, range: r(8, 10))]
        let (model, url) = try await opened(speakers: fakeSpeakers(installed: false, turns))
        #expect(!model.isEnabled(.divideVoice))
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number, silences = model.review.segments
        model.perform(.divideVoice)
        #expect(model.asksToDivideVoice && !model.isSeparating)
        model.divideVoice()
        #expect(model.separation == .downloading(0) && model.isEnabled(.cut))
        await model.settleSeparation()
        await model.settle()
        #expect(model.isDivided && model.visibleTracks.map(\.id) == [.speaker(id, 0), .speaker(id, 1), .background(id)])
        #expect(model.review.segments == silences && model.envelope(of: .speaker(id, 1)) != nil)

        // Callar a una persona no calla a la otra ni al ambiente.
        model.toggleMute(.speaker(id, 1))
        var sound = try await heard(model)
        #expect(Sounds.tone(1_000, in: sound, 3.2, 4.8) < -60 && Sounds.tone(1_000, in: sound, 2.2, 2.8) > -14 && Sounds.tone(3_000, in: sound, 3.2, 4.8) > -14)
        model.activeTrack = .speaker(id, 0)
        model.markedRange = r(2, 3)
        #expect(model.canRecord)

        // El nombre se guarda, y se deshace como lo demás.
        model.rename(.speaker(id, 1), to: "  Ana ")
        #expect(model.name(of: .speaker(id, 1)) == "Ana")
        model.perform(.undo)
        #expect(model.name(of: .speaker(id, 1)) == L("track.speaker", 2))
        model.perform(.redo)
        model.stop()
        store.sweep()
        let other = self.model()
        await other.open(url)
        await other.settle()
        #expect(other.isDivided && other.name(of: .speaker(id, 1)) == "Ana" && other.missingVoices.isEmpty)

        // Con una sola voz, quien estaba callado sigue callado.
        other.perform(.divideVoice)
        await other.settle()
        #expect(other.visibleTracks.map(\.id) == [.voice(id), .background(id)])
        sound = try await heard(other)
        #expect(Sounds.tone(1_000, in: sound, 3.2, 4.4) < -60 && Sounds.tone(1_000, in: sound, 2.2, 2.8) > -14)
    }

    @Test func onePersonIsNotDivided() async throws {
        let (model, _) = try await opened(speakers: fakeSpeakers([SpeakerTurn(speaker: 0, range: r(0, 9))]))
        model.separate()
        await model.settleSeparation()
        let before = model.audio
        model.perform(.divideVoice)
        #expect(!model.asksToDivideVoice && model.separation == .findingSpeakers(0))
        await model.settleSeparation()
        #expect(model.separation == .failed(L("error.oneSpeaker")) && model.audio == before)
    }

    // MARK: Mejorar la música

    /// Un modelo simulado que saca la música a 2500 Hz y el ambiente a 3500 Hz.
    private func fakeMusic(installed: Bool = false, installs: Calls = Calls(), finds: Bool = true) -> MusicModel {
        let ready = Mutex(installed)
        return MusicModel(isInstalled: { ready.withLock { $0 } }, install: { progress in
            await installs.add()
            progress(1)
            ready.withLock { $0 = true }
        }, improve: { _, id, folder, _ in
            guard finds else { return false }
            try Sounds.write([Sounds.tone(2_500, 10)], to: folder.appending(path: "musica-fina-\(id).m4a"), compressed: true)
            try Sounds.write([Sounds.tone(3_500, 10)], to: folder.appending(path: "ambiente-fino-\(id).m4a"), compressed: true)
            return true
        })
    }

    @Test func improvedMusicReplacesTheEarlierAndGoesBack() async throws {
        let installs = Calls(), (model, url) = try await opened(fakeSeparationWithMusic, music: fakeMusic(installs: installs))
        #expect(!model.isEnabled(.improveMusic))
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number
        model.toggleMute(.background(id))
        model.perform(.improveMusic)
        #expect(model.asksToImproveMusic && !model.isSeparating)
        model.improveMusic()
        #expect(model.separation == .downloading(0) && model.isEnabled(.cut) && !model.isEnabled(.improveMusic))
        await model.settleSeparation()
        await model.settle()
        #expect(await installs.count == 1 && model.separation == .idle && model.hasFineMusic)
        #expect(model.visibleTracks.map(\.id) == [.voice(id), .fineMusic(id), .fineBackground(id)])
        #expect(model.name(of: .fineMusic(id)) == model.name(of: .music(id)))
        var sound = try await heard(model)
        #expect(Sounds.tone(2_500, in: sound, 3, 4) > -14 && Sounds.tone(2_000, in: sound, 3, 4) < -60 && Sounds.tone(3_500, in: sound, 3, 4) < -60)

        // Se deshace como todo, y también con su botón, sin repetir el trabajo.
        model.perform(.undo)
        #expect(!model.hasFineMusic && model.audio?[.background(id)]?.isMuted == true)
        model.asksToImproveMusic = false
        model.perform(.improveMusic)
        #expect(model.hasFineMusic && !model.asksToImproveMusic)
        model.perform(.improveMusic)
        await model.settle()
        #expect(model.visibleTracks.map(\.id) == [.voice(id), .music(id), .background(id)])
        sound = try await heard(model)
        #expect(Sounds.tone(2_000, in: sound, 3, 4) > -14 && Sounds.tone(2_500, in: sound, 3, 4) < -60)

        // Al cerrar y volver a abrir sigue ahí.
        model.perform(.improveMusic)
        model.stop()
        store.sweep()
        let other = self.model(music: fakeMusic(installed: true))
        await other.open(url)
        await other.settle()
        #expect(other.hasFineMusic && other.missingVoices.isEmpty && !other.isSeparating)

        // Y se vuelve a la de antes con sus ondas, que no se habían cargado al abrir.
        other.perform(.improveMusic)
        await other.settle()
        #expect(other.visibleTracks.map(\.id) == [.voice(id), .music(id), .background(id)])
        #expect(other.visibleTracks.allSatisfy { other.envelope(of: $0.id) != nil })
    }

    /// Al comparar una música con la otra, sigue elegida y sonando sola la misma pista.
    @Test func comparingMusicKeepsSoloAndSelection() async throws {
        let (model, _) = try await opened(fakeSeparationWithMusic, music: fakeMusic(installed: true))
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number
        model.activeTrack = .music(id)
        model.solo = .music(id)
        model.improveMusic()
        await model.settleSeparation()
        #expect(model.solo == .fineMusic(id) && model.currentTrack?.id == .fineMusic(id))
        model.perform(.improveMusic)
        #expect(model.solo == .music(id) && model.currentTrack?.id == .music(id))
    }

    /// Ni dividir la voz ni mejorar la música tocan la sensibilidad que se haya elegido.
    @Test func dividingKeepsTheChosenSensitivity() async throws {
        let turns = [SpeakerTurn(speaker: 0, range: r(0, 5)), SpeakerTurn(speaker: 1, range: r(5, 10))]
        let (model, _) = try await opened(fakeSeparationWithMusic, music: fakeMusic(installed: true), speakers: fakeSpeakers(turns))
        model.separate()
        await model.settleSeparation()
        model.settings.thresholdDB = -33
        model.perform(.divideVoice)
        await model.settleSeparation()
        #expect(model.isDivided && model.settings.thresholdDB == -33)
        model.improveMusic()
        await model.settleSeparation()
        #expect(model.hasFineMusic && model.settings.thresholdDB == -33)
        model.perform(.divideVoice)
        #expect(!model.isDivided && model.settings.thresholdDB == -33)
    }

    /// Mientras el modelo no se pueda descargar, no se ofrece un botón que fallaría.
    @Test func musicIsNotImprovedWithoutAModelToDownload() async throws {
        var music = fakeMusic()
        music.isOffered = false
        let (model, _) = try await opened(fakeSeparationWithMusic, music: music)
        model.separate()
        await model.settleSeparation()
        #expect(!model.isEnabled(.improveMusic) && AppCommand.offered.contains(.improveMusic) == MusicImprover.isPublished)
    }

    @Test func videoWithoutMusicSaysSo() async throws {
        let (model, _) = try await opened(music: fakeMusic(installed: true, finds: false))
        model.separate()
        await model.settleSeparation()
        let before = model.audio
        model.improveMusic()
        #expect(model.separation == .improving(0))
        await model.settleSeparation()
        #expect(model.separation == .failed(L("error.noMusic")) && model.audio == before && model.isEnabled(.improveMusic))
    }

    /// Un trabajo de la versión anterior: el fondo llevaba la música dentro y su archivo se llamaba de otra manera.
    @Test func oldProjectIsSeparatedAgainAndKeepsItsEdits() async throws {
        let (model, url) = try await opened()
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number, folder = try #require(model.audioFolder)
        model.editAudio { $0.update(.background(id)) { $0.isMuted = true; $0.erase(r(3, 4)) } }
        await model.close()
        try FileManager.default.moveItem(at: folder.appending(path: "ambiente-\(id).m4a"), to: folder.appending(path: "fondo-limpio-\(id).m4a"))
        let other = self.model(fakeSeparationWithMusic)
        await other.open(url)
        #expect(other.isSeparating)
        await other.settleSeparation()
        await other.settle()
        for source in [TrackSource.music(id), .background(id)] { #expect(other.audio?[source]?.isMuted == true && other.audio?[source]?.erased == [r(3, 4)]) }
        #expect(other.isEnabled(.export) && !other.isEnabled(.undo))
    }

    /// Lo editado mientras se vuelve a separar se puede deshacer sin perder la música.
    @Test func undoingAfterSeparatingAgainKeepsTheMusic() async throws {
        let (model, url) = try await opened()
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number, folder = try #require(model.audioFolder)
        await model.close()
        try FileManager.default.removeItem(at: folder.appending(path: "ambiente-\(id).m4a"))
        let other = self.model(fakeSeparationWithMusic)
        await other.open(url)
        #expect(other.isSeparating)
        other.toggleMute(.voice(id))
        await other.settleSeparation()
        other.perform(.undo)
        await other.settle()
        #expect(other.audio?[.voice(id)]?.isMuted == false)
        #expect(other.visibleTracks.map(\.id) == [.voice(id), .music(id), .background(id)])
        // Sin cambios sonaría el original; al quitar el ambiente se oyen las pistas.
        other.toggleMute(.background(id))
        await other.settle()
        #expect(Sounds.tone(2_000, in: try await heard(other), 3, 4) > -14)
    }

    /// Si falla, no se queda sin salida: la misma tecla lo repite.
    @Test func separatingAgainCanBeRetried() async throws {
        let (model, url) = try await opened()
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number, folder = try #require(model.audioFolder)
        await model.close()
        try FileManager.default.removeItem(at: folder.appending(path: "voz-\(id).m4a"))
        let fails = Mutex(true)
        let other = self.model { asset, id, folder, progress in
            if fails.withLock({ let now = $0; $0 = false; return now }) { throw MediaError.diskFull }
            return try await fakeSeparation(asset, id, folder, progress)
        }
        await other.open(url)
        await other.settleSeparation()
        #expect(!other.isEnabled(.export) && other.isEnabled(.separate) && other.separationTitle == L("separation.again"))
        other.perform(.separate)
        #expect(other.isSeparating && !other.asksToSeparate)
        await other.settleSeparation()
        #expect(other.isEnabled(.export) && other.isSplit && other.separationTitle == L("track.join"))
    }

    /// Lo que se descarga no es siempre el conversor.
    @Test func downloadErrorsNameNoOtherPart() {
        #expect(!describe(MediaError.downloadFailed).localizedCaseInsensitiveContains("conver"))
        #expect(describe(MediaError.modelNotSaved) == L("error.modelNotSaved") && describe(MediaError.speakersFailed("x")).contains("x"))
    }

    @Test func missingVoiceFileIsRebuilt() async throws {
        let (model, url) = try await opened()
        model.separate()
        await model.settleSeparation()
        let id = try #require(model.currentTrack).id.number, folder = try #require(model.audioFolder)
        model.setVolume(0, of: .background(id))
        await model.close()
        try FileManager.default.removeItem(at: folder.appending(path: "voz-\(id).m4a"))
        let other = self.model()
        await other.open(url)
        #expect(other.isSeparating && !other.isEnabled(.export))
        await other.settleSeparation()
        await other.settle()
        #expect(other.isEnabled(.export) && other.audio?[.background(id)]?.volume == 0)
        #expect(Sounds.tone(1_000, in: try await heard(other), 3, 4) > -14)
    }

    @Test func closingWhileSeparatingStopsIt() async throws {
        let started = AsyncStream.makeStream(of: Void.self)
        let (model, _) = try await opened { _, _, _, _ in
            started.continuation.yield()
            try await Task.sleep(for: .seconds(60))
            return []
        }
        model.separate()
        for await _ in started.stream { break }
        await model.close()
        await model.settleSeparation()
        #expect(model.separation == .idle && !model.showsTracks)
        #expect(try store.load(try #require(model.projectID)).audio == nil)
    }

    @Test func failureLeavesTheRestWorking() async throws {
        let (model, _) = try await opened { _, _, _, _ in throw MediaError.diskFull }
        model.separate()
        await model.settleSeparation()
        guard case .failed = model.separation else { Issue.record("\(model.separation)"); return }
        #expect(model.isEnabled(.cut) && model.isEnabled(.export) && model.isEnabled(.separate) && !model.showsTracks)
    }

    @Test func fileWithTwoTracksShowsBoth() async throws {
        let (model, _) = try await opened(secondTrack: [r(0, 5)])
        #expect(model.visibleTracks.count == 2 && model.trackEnvelopes.count == 2)
        #expect(Set(model.visibleTracks.map { model.name(of: $0.id) }).count == 2)
        model.perform(.muteTrack)
        #expect(model.audio?.audible().count == 1)
    }

    /// La ventana entera, con dos pistas: pulsar en la onda de abajo elige esa pista.
    @Test func clickingALaneSelectsItsTrack() async throws {
        let (model, id) = try await separated()
        let view = TimelineNSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: TimelineNSView.height(lanes: 2)))
        view.model = model
        let lanes = model.visibleTracks.map { TimelineNSView.Lane(id: $0.id, envelope: model.trackEnvelopes[$0.id], erased: [r(3, 4)], takes: [r(8, 9)]) }
        view.update(segments: model.review.segments, selection: nil, marked: r(4, 5), envelope: model.envelope, duration: 10, position: 0, skipsCuts: true,
                    lanes: lanes, active: .voice(id))
        for (y, expected) in [(100.0, TrackSource.background(id)), (40, .voice(id))] {
            // Las vistas invertidas cuentan desde arriba; los eventos, desde abajo.
            let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: view.convert(NSPoint(x: 450, y: y), to: nil), modifierFlags: [], timestamp: 0,
                                                       windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            view.mouseDown(with: event)
            view.mouseUp(with: event)
            #expect(model.activeTrack == expected)
        }
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
    }
}
