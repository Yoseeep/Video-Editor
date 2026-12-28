import AppKit
import AVFoundation
import Foundation
import SwiftUI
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

    private func model(_ separate: @escaping SeparateVoice = fakeSeparation) -> EditorModel {
        EditorModel(store: store, converterFolder: store.root.appending(path: "Conversor"), separateVoice: separate)
    }

    /// Vídeo de 10 s con silencios en 2–3 y 6–8, ya abierto.
    private func opened(_ separate: @escaping SeparateVoice = fakeSeparation, secondTrack: [TimeRange]? = nil) async throws -> (EditorModel, URL) {
        let url = try await FixtureMaker.video(duration: 10, silences: [r(2, 3), r(6, 8)], secondTrack: secondTrack)
        let model = model(separate)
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
