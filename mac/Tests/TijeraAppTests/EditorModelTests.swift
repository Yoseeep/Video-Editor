import AVFoundation
import Foundation
import Testing
import TijeraCore
import TijeraMedia
@testable import TijeraApp

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

@MainActor @Suite(.timeLimit(.minutes(4))) final class EditorModelTests {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appending(path: "tijera-app-\(UUID().uuidString)"))

    private func model() -> EditorModel { EditorModel(store: store, converterFolder: store.root.appending(path: "Conversor")) }

    /// Vídeo de 10 s con silencios en 2–3 y 6–8.
    private func opened(_ silences: [TimeRange]? = [r(2, 3), r(6, 8)]) async throws -> (EditorModel, URL) {
        let url = try await FixtureMaker.video(duration: 10, silences: silences)
        let model = model()
        await model.open(url)
        await model.settle()
        return (model, url)
    }

    private func itemDuration(_ model: EditorModel) async throws -> Double {
        try await #require(model.player.currentItem).asset.load(.duration).seconds
    }

    @Test func openFindsSilencesAllPending() async throws {
        let (model, _) = try await opened()
        #expect(model.phase == .ready)
        #expect(model.review.pendingCount == 2 && model.review.cuts.isEmpty)
        #expect(model.selection == model.review.segments.first?.id)
        #expect(model.outputDuration == model.review.duration)
    }

    @Test func reopeningSameVideoRestoresDecisions() async throws {
        let (first, url) = try await opened()
        first.perform(.cut)
        first.settings.thresholdDB += 1
        await first.close()
        let second = model()
        await second.open(url)
        #expect(second.review.cuts.count == 1)
        #expect(second.settings == first.settings)
        #expect(store.list().count == 1)
    }

    @Test func thresholdChangeKeepsDecisions() async throws {
        let (model, _) = try await opened()
        model.perform(.cut)
        let cut = model.review.cuts
        model.settings.thresholdDB = -5 // todo parece silencio
        #expect(model.review.cuts == cut)
        #expect(!model.isEnabled(.redo) && model.isEnabled(.undo))
    }

    @Test func undoAfterThresholdChangeUsesCurrentDetection() async throws {
        let (model, _) = try await opened()
        model.perform(.cut)
        model.settings.minimumDuration = 1.5 // solo queda el silencio 6–8
        model.perform(.undo)
        #expect(model.review.cuts.isEmpty)
        #expect(model.review.segments.count == 1)
    }

    @Test func previewSkipsOnlyApprovedCuts() async throws {
        let (model, _) = try await opened()
        model.perform(.cut)
        await model.settle()
        #expect(abs(try await itemDuration(model) - model.outputDuration) < 0.05)
        #expect(model.outputDuration < 9.5 && model.outputDuration > 9.2)
        model.showsOriginal = true
        await model.settle()
        #expect(abs(try await itemDuration(model) - 10) < 0.05)
    }

    @Test func previewJoinPlaysAroundPending() async throws {
        let (model, _) = try await opened()
        let segment = try #require(model.review.segments.first)
        let clock = ContinuousClock(), began = clock.now
        model.perform(.previewJoin)
        await model.settle()
        let item = try #require(model.player.currentItem)
        // Ya está sonando: puede haber avanzado, pero no más que el tiempo que ha pasado.
        let advanced = item.currentTime().seconds - (segment.range.start - 1.5)
        #expect(advanced > -0.1 && advanced < (clock.now - began) / .seconds(1) + 0.1)
        #expect(abs(item.forwardPlaybackEndTime.seconds - (segment.range.start + 1.5)) < 0.05)
        #expect(abs(try await itemDuration(model) - (10 - segment.range.duration)) < 0.05)
        #expect(model.review.pendingCount == 2)
    }

    @Test func decidingSelectsNextPending() async throws {
        let (model, _) = try await opened()
        let ids = model.review.segments.map(\.id)
        model.perform(.keep)
        #expect(model.selection == ids[1])
        model.perform(.cut)
        #expect(model.selection == ids[1]) // no quedan pendientes: se queda donde está
        model.perform(.previous)
        #expect(model.selection == ids[0])
    }

    @Test func missingSourceKeepsWork() async throws {
        let (model, url) = try await opened()
        model.perform(.cut)
        let cuts = model.review.cuts
        let moved = try FixtureMaker.folder().appending(path: "otro.mov")
        try FileManager.default.moveItem(at: url, to: moved)
        model.checkSource()
        #expect(model.phase == .sourceMissing)
        #expect(model.review.cuts == cuts)
        await model.relocate(to: moved)
        #expect(model.phase == .ready)
        #expect(model.review.cuts == cuts)
    }

    @Test func relocateRejectsADifferentVideo() async throws {
        let (model, url) = try await opened()
        try FileManager.default.removeItem(at: url)
        model.checkSource()
        await model.relocate(to: try await FixtureMaker.video(duration: 3))
        #expect(model.phase == .sourceMissing)
        #expect(model.relocationFailed)
    }

    @Test func movedVideoIsFoundFromRecents() async throws {
        let (model, url) = try await opened()
        model.perform(.cut)
        await model.close()
        let moved = url.deletingLastPathComponent().appending(path: "renombrado.mov")
        try FileManager.default.moveItem(at: url, to: moved)
        let second = self.model()
        await second.open(project: try #require(store.list().first).project)
        #expect(second.phase == .ready)
        #expect(second.review.cuts.count == 1)
    }

    @Test func noAudioStillAllowsManualCut() async throws {
        let (model, _) = try await opened(nil)
        #expect(model.phase == .ready && model.envelope == nil && model.review.segments.isEmpty)
        #expect(!model.isEnabled(.markRange))
        model.markedRange = r(1, 2)
        model.perform(.markRange)
        #expect(model.review.cuts == [r(1, 2)])
        #expect(model.markedRange == nil)
    }

    @Test func exportDisabledWhenNothingLeft() async throws {
        let (model, _) = try await opened()
        #expect(model.isEnabled(.export))
        model.markedRange = r(0, 10)
        model.perform(.markRange)
        #expect(!model.isEnabled(.export))
        model.perform(.undo)
        #expect(model.isEnabled(.export))
    }

    @Test func exportWritesWhatThePreviewShows() async throws {
        let (model, _) = try await opened()
        model.perform(.cutAll)
        let output = try FixtureMaker.folder().appending(path: "fin.mp4")
        try await model.export(to: output) { _ in }
        #expect(abs(try await AVURLAsset(url: output).load(.duration).seconds - model.outputDuration) < 0.1)
    }

    @Test func unsupportedFormatAsksBeforeDownloading() async throws {
        let url = URL(filePath: #filePath).appending(path: "../../../../shared/fixtures/video/h264-aac.mkv").standardized
        let model = model()
        await model.open(url)
        #expect(model.phase == .needsConverter(bytes: Converter.downloadBytes))
        await model.installConverterAndContinue()
        #expect(model.phase == .ready)
        #expect(model.review.pendingCount == 1)
    }

    @Test func unreadableFileExplainsWhy() async throws {
        let model = model()
        await model.open(URL(filePath: "/no/existe.mp4"))
        #expect(model.phase == .failed(L("error.missing")))
    }

    // MARK: Que nada se corte sin querer

    @Test func anotherVideoWithTheSameNameStartsFresh() async throws {
        let (first, url) = try await opened()
        first.perform(.cut)
        await first.close()
        _ = try FileManager.default.replaceItemAt(url, withItemAt: try await FixtureMaker.video(duration: 14, silences: [r(2, 3)]))
        let second = model()
        await second.open(url)
        #expect(second.phase == .ready)
        #expect(second.review.cuts.isEmpty && abs(second.review.duration - 14) < 0.1)
        let third = model()
        await third.open(project: try #require(store.list().last).project)
        #expect(third.phase == .sourceMissing && third.relocationFailed)
        #expect(third.review.cuts.count == 1)
    }

    @Test func markedRangeIsWhatGetsCut() async throws {
        let (model, _) = try await opened()
        model.markedRange = r(4, 5)
        #expect(!model.isEnabled(.keep) && !model.isEnabled(.previewJoin))
        model.perform(.cut)
        #expect(model.review.cuts == [r(4, 5)])
        #expect(model.review.pendingCount == 2)
        model.markedRange = r(4, 5)
        model.perform(.next)
        #expect(model.markedRange == nil)
    }

    @Test func undoReturnsToWhatItRestored() async throws {
        let (model, _) = try await opened()
        let ids = model.review.segments.map(\.id)
        model.perform(.keep)
        #expect(model.selection == ids[1])
        model.perform(.undo)
        #expect(model.selection == ids[0])
        model.perform(.redo)
        #expect(model.selection == ids[0])
    }

    @Test func undoingAManualCutSelectsNothingElse() async throws {
        let (model, _) = try await opened()
        model.markedRange = r(4, 5)
        model.perform(.cut)
        model.perform(.undo)
        #expect(model.selection == nil)
        #expect(!model.isEnabled(.cut))
    }

    // MARK: Que no se pierda trabajo

    @Test func sameVideoOpensInOneWindowOnly() async throws {
        let windows = OpenWork()
        let url = try await FixtureMaker.video(duration: 10, silences: [r(2, 3)])
        let first = EditorModel(store: store, converterFolder: store.root, openWork: windows)
        var shown = 0
        first.bringToFront = { shown += 1 }
        await first.open(url)
        let second = EditorModel(store: store, converterFolder: store.root, openWork: windows)
        await second.open(url)
        #expect(second.phase == .empty && shown == 1)
        await second.open(project: try #require(store.list().first).project)
        #expect(second.phase == .empty && shown == 2)
        #expect(windows.contains(try #require(store.list().first).project.id))
        await first.close()
        await second.open(url)
        #expect(second.phase == .ready)
    }

    @Test func closingWithoutChangesDoesNotWrite() async throws {
        let (model, _) = try await opened()
        let project = try #require(store.list().first).project
        try store.delete(project.id)
        await model.close()
        #expect(store.list().isEmpty)
    }

    @Test func missingSourceKeepsSettings() async throws {
        let (first, url) = try await opened()
        first.settings.minimumDuration = 1.5
        first.perform(.cut)
        let settings = first.settings
        await first.close()
        try FileManager.default.removeItem(at: url)
        let second = model()
        await second.open(project: try #require(store.list().first).project)
        #expect(second.phase == .sourceMissing)
        await second.close()
        #expect(store.list().first?.project.settings == settings)
    }

    @Test func openingCanBeCancelled() async throws {
        let model = model()
        let url = try await FixtureMaker.video(duration: 1_200)
        model.begin { await $0.open(url) }
        while model.phase == .empty { try await Task.sleep(for: .milliseconds(1)) }
        await model.cancelOpening()
        #expect(model.phase == .empty && model.sourceURL == nil)
        #expect(store.list().isEmpty)
        let other = try await FixtureMaker.video(duration: 4)
        await model.open(other)
        #expect(model.phase == .ready)
    }

    // MARK: Marcar y deseleccionar

    @Test func escapeClearsTheMarkOrTheSelection() async throws {
        let (model, _) = try await opened()
        #expect(model.isEnabled(.deselect))
        model.perform(.deselect)
        #expect(model.selection == nil && !model.isEnabled(.cut) && !model.isEnabled(.deselect))
        model.settings.minimumDuration = 0.4
        #expect(model.selection == nil) // cambiar la sensibilidad no vuelve a elegir por su cuenta
        model.markedRange = r(4, 5)
        model.perform(.deselect)
        #expect(model.markedRange == nil && model.review.cuts.isEmpty)
    }

    @Test func markingReplacesTheSelection() async throws {
        let (model, _) = try await opened()
        model.markedRange = r(4, 5)
        #expect(model.selection == nil)
    }

    @Test func arrowsContinueFromThePlayhead() async throws {
        let (model, _) = try await opened()
        let ids = model.review.segments.map(\.id)
        model.perform(.deselect)
        model.seek(to: 5)
        model.perform(.next)
        #expect(model.selection == ids[1])
        model.perform(.deselect)
        model.seek(to: 5)
        model.perform(.previous)
        #expect(model.selection == ids[0])
    }

    @Test func rangeCanBeMarkedWithTheKeyboard() async throws {
        let (model, _) = try await opened()
        model.seek(to: 4)
        model.perform(.markStart)
        #expect(model.markedRange == r(4, 5))
        model.seek(to: 5.5)
        model.perform(.markEnd)
        #expect(model.markedRange == r(4, 5.5))
        model.seek(to: 3.5)
        model.perform(.markStart)
        #expect(model.markedRange == r(3.5, 5.5))
        // Un inicio posterior al final empieza otro tramo.
        model.seek(to: 9.5)
        model.perform(.markStart)
        #expect(model.markedRange == TimeRange(start: 9.5, end: model.review.duration))
        model.seek(to: 0.4)
        model.perform(.markEnd)
        #expect(model.markedRange == r(0, 0.4))
    }

    @Test func clockFollowsWhatIsPlaying() async throws {
        let (model, _) = try await opened()
        model.markedRange = r(1, 3)
        model.perform(.cut)
        model.seek(to: 5)
        #expect(abs(model.shownTime.position - 3) < 0.01 && abs(model.shownTime.total - 8) < 0.05)
        model.perform(.toggleOriginal)
        #expect(abs(model.shownTime.position - 5) < 0.01 && abs(model.shownTime.total - 10) < 0.05)
    }
}
