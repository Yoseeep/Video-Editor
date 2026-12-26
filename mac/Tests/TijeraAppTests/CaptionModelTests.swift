import AVFoundation
import Foundation
import Testing
import TijeraCore
import TijeraMedia
@testable import TijeraApp

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

/// Deja la transcripción en espera hasta que la prueba lo diga.
private actor Gate {
    private var isOpen = false
    private(set) var wasCancelled = false
    func open() { isOpen = true }
    func wait() async throws {
        while !isOpen {
            do { try await Task.sleep(for: .milliseconds(5)) } catch { wasCancelled = true; throw error }
        }
    }
}

private actor Counter {
    private var count = 0
    func next() -> Int { count += 1; return count }
}

@MainActor @Suite(.timeLimit(.minutes(4))) final class CaptionModelTests {
    let store = ProjectStore(root: FileManager.default.temporaryDirectory.appending(path: "tijera-subtitulos-\(UUID().uuidString)"))

    private nonisolated static let words = [
        Word(text: "Hola", range: r(0, 1)), Word(text: "a", range: r(1, 1.5)), Word(text: "todos.", range: r(1.5, 2)),
        Word(text: "Hoy", range: r(3, 4)), Word(text: "cortamos", range: r(4, 5)), Word(text: "vídeos.", range: r(5, 6)),
        Word(text: "Adiós.", range: r(8.5, 9.8)),
    ]

    private func model(_ transcribe: @escaping Transcribe) -> EditorModel {
        EditorModel(store: store, converterFolder: store.root.appending(path: "Conversor"), transcribe: transcribe)
    }

    /// Vídeo de 10 s con silencios en 2–3 y 6–8, ya abierto.
    private func opened(_ transcribe: @escaping Transcribe = { _, _, _ in CaptionModelTests.words }, size: CGSize = CGSize(width: 160, height: 90)) async throws -> (EditorModel, URL) {
        let url = try await FixtureMaker.video(duration: 10, silences: [r(2, 3), r(6, 8)], size: size)
        let model = model(transcribe)
        await model.open(url)
        await model.settle()
        return (model, url)
    }

    private func generated() async throws -> EditorModel {
        let (model, _) = try await opened()
        model.generateCaptions()
        await model.settleCaptions()
        return model
    }

    private func texts(_ model: EditorModel) -> [String] { model.captions?.captions.map(\.text) ?? [] }

    private func correct(_ model: EditorModel, _ index: Int, _ text: String) throws {
        let id = try #require(model.captions).captions[index].id
        model.type(text, in: id)
        model.commitDraft()
    }

    @Test func generatedCaptionsFollowTheCuts() async throws {
        let model = try await generated()
        #expect(texts(model) == ["Hola a todos.", "Hoy cortamos vídeos.", "Adiós."])
        #expect(model.captionPhase == .idle)
        #expect(model.previewCaptions.map(\.range.start) == [0, 3, 8.5])
        model.markedRange = r(1, 3)
        model.perform(.markRange)
        await model.settle()
        #expect(model.previewCaptions.map(\.text) == ["Hola", "Hoy cortamos vídeos.", "Adiós."])
        #expect(model.previewCaptions.map(\.range.start) == [0, 1, 6.5])
    }

    @Test func verticalVideoGetsShorterCaptions() async throws {
        let words = (0..<10).map { Word(text: "palabra", range: r(Double($0) * 0.3, Double($0) * 0.3 + 0.3)) }
        let (wide, _) = try await opened { _, _, _ in words }
        let (tall, _) = try await opened({ _, _, _ in words }, size: CGSize(width: 90, height: 160))
        for model in [wide, tall] { model.generateCaptions(); await model.settleCaptions() }
        #expect(texts(wide).count == 1 && texts(tall).count == 2)
    }

    @Test func oneUndoForCutsAndCaptions() async throws {
        let model = try await generated()
        model.perform(.cut)
        try correct(model, 0, "Hola, amigos.")
        #expect(texts(model)[0] == "Hola, amigos." && model.review.cuts.count == 1)
        model.perform(.undo)
        #expect(texts(model)[0] == "Hola a todos." && model.review.cuts.count == 1)
        #expect(model.selectedCaption == model.captions?.captions[0].id)
        model.perform(.undo)
        #expect(texts(model).count == 3 && model.review.cuts.isEmpty)
        model.perform(.undo)
        #expect(model.captions == nil)
        model.perform(.redo)
        #expect(texts(model).count == 3)
    }

    @Test func typingUndoDoesNotTouchCuts() async throws {
        let model = try await generated()
        model.perform(.cut)
        model.type("Hola, a", in: try #require(model.captions).captions[0].id)
        #expect(model.isTyping)
        model.perform(.undo)
        #expect(model.review.cuts.count == 1 && model.isTyping)
    }

    @Test func otherActionsKeepWhatWasTyped() async throws {
        let model = try await generated()
        model.type("Hola, amigos.", in: try #require(model.captions).captions[0].id)
        model.perform(.export)
        #expect(texts(model)[0] == "Hola, amigos." && !model.isTyping)
        model.type("Hola, amigas.", in: try #require(model.captions).captions[0].id)
        model.saveNow()
        #expect(try store.load(try #require(model.projectID)).captions?.captions[0].text == "Hola, amigas.")
    }

    @Test func regeneratingIsUndoable() async throws {
        let model = try await generated()
        model.editCaptions { $0.style.fontSize = 90 }
        try correct(model, 0, "Hola, amigos.")
        model.generateCaptions()
        await model.settleCaptions()
        #expect(texts(model)[0] == "Hola a todos." && model.captions?.style.fontSize == 90)
        model.perform(.undo)
        #expect(texts(model)[0] == "Hola, amigos.")
    }

    @Test func decidingWhileListeningIsKept() async throws {
        let gate = Gate()
        let (model, _) = try await opened { _, _, progress in progress(.listening(0.4)); try await gate.wait(); return CaptionModelTests.words }
        model.generateCaptions()
        guard case .working = model.captionPhase else { Issue.record("no está en marcha"); return }
        model.perform(.cut)
        await gate.open()
        await model.settleCaptions()
        #expect(model.review.cuts.count == 1 && texts(model).count == 3)
    }

    @Test func captionsAreLockedWhileListeningAgain() async throws {
        let gate = Gate(), first = Gate()
        await first.open()
        let calls = Counter()
        let (model, _) = try await opened { _, _, _ in
            try await (await calls.next() == 1 ? first : gate).wait()
            return CaptionModelTests.words
        }
        model.generateCaptions()
        await model.settleCaptions()
        model.showsCaptions = true
        let id = try #require(model.captions).captions[1].id
        model.selectCaption(id)
        model.generateCaptions()
        model.type("Lo que escribo", in: id)
        #expect(!model.isTyping && !model.canEditCaptions)
        #expect(!model.isEnabled(.deleteCaption) && !model.isEnabled(.mergeCaption))
        await gate.open()
        await model.settleCaptions()
        #expect(model.canEditCaptions && texts(model).count == 3)
    }

    @Test func losingTheVideoStopsListening() async throws {
        let gate = Gate()
        let (model, url) = try await opened { _, _, _ in try await gate.wait(); return CaptionModelTests.words }
        model.generateCaptions()
        try await Task.sleep(for: .milliseconds(50))
        try FileManager.default.removeItem(at: url)
        model.checkSource()
        await model.settleCaptions()
        #expect(await gate.wasCancelled)
        #expect(model.captionPhase == .idle && model.captions == nil)
    }

    @Test func untouchedTextIsNotTyping() async throws {
        let model = try await generated()
        model.type("Hola a todos.", in: try #require(model.captions).captions[0].id)
        #expect(!model.isTyping)
        model.perform(.undo)
        #expect(model.captions == nil)
    }

    @Test func aSelectedCaptionReplacesTheSelectedSilence() async throws {
        let model = try await generated()
        #expect(model.selectedSegment != nil)
        model.selectCaption(try #require(model.captions).captions[1].id)
        #expect(model.selectedSegment == nil && !model.isEnabled(.cut))
    }

    @Test func failedDownloadLeavesTheRestWorking() async throws {
        let (model, _) = try await opened { _, _, _ in throw MediaError.modelDownloadFailed }
        model.generateCaptions()
        await model.settleCaptions()
        #expect(model.captionPhase == .failed(L("error.model")) && model.captions == nil)
        #expect(model.phase == .ready && model.isEnabled(.cut) && model.isEnabled(.export))
    }

    @Test func silenceInsteadOfVoiceIsExplained() async throws {
        let (model, _) = try await opened { _, _, _ in [] }
        model.generateCaptions()
        await model.settleCaptions()
        #expect(model.captionPhase == .nothingHeard && model.captions == nil)
    }

    @Test func cancellingKeepsPreviousCaptions() async throws {
        let gate = Gate()
        let (model, _) = try await opened { _, language, _ in
            if language.identifier(.bcp47) == "en-US" { try await gate.wait() }
            return CaptionModelTests.words
        }
        model.captionLanguage = "es-ES"
        model.generateCaptions()
        await model.settleCaptions()
        model.captionLanguage = "en-US"
        model.generateCaptions()
        try await Task.sleep(for: .milliseconds(50))
        model.cancelCaptions()
        #expect(model.captionPhase == .idle)
        await model.settleCaptions()
        #expect(await gate.wasCancelled)
        #expect(model.captionPhase == .idle && model.captions?.language == "es-ES")
    }

    @Test func closingStopsListening() async throws {
        let gate = Gate()
        let (model, _) = try await opened { _, _, _ in try await gate.wait(); return [] }
        model.generateCaptions()
        try await Task.sleep(for: .milliseconds(50))
        await model.close()
        await model.settleCaptions()
        #expect(await gate.wasCancelled)
    }

    @Test func reopeningRestoresCaptions() async throws {
        let (first, url) = try await opened()
        first.captionLanguage = "es-MX"
        first.generateCaptions()
        await first.settleCaptions()
        try correct(first, 2, "Hasta luego.")
        first.editCaptions { $0.style.position = .top }
        await first.close()
        let second = model { _, _, _ in [] }
        await second.open(url)
        #expect(second.captions == first.captions && texts(second)[2] == "Hasta luego.")
        #expect(second.captionLanguage == "es-MX")
        second.perform(.undo)
        #expect(texts(second).count == 3)
    }

    @Test func hiddenCaptionsAreKeptButNeverShownNorExported() async throws {
        let model = try await generated()
        model.perform(.showCaptions)
        #expect(texts(model).count == 3 && model.uncutCaptions.count == 3)
        #expect(model.previewCaptions.isEmpty && model.finalCaptions.isEmpty)
        #expect(model.captionFileInTheWay(of: URL(filePath: "/x.mp4")) == nil)
        model.perform(.showCaptions)
        #expect(model.previewCaptions.count == 3 && model.finalCaptions.count == 3)
        model.perform(.showCaptions)
        model.generateCaptions()
        await model.settleCaptions()
        #expect(model.captions?.style.isVisible == true)
    }

    @Test func draggingAStyleControlIsOneUndoStep() async throws {
        let model = try await generated()
        for size in [61.0, 70, 80] { model.editStyle(\.fontSize) { $0.fontSize = size } }
        model.editStyle(\.textColor) { $0.textColor = .black }
        #expect(model.captions?.style.fontSize == 80 && model.captions?.style.textColor == .black)
        model.perform(.undo)
        #expect(model.captions?.style.fontSize == 80 && model.captions?.style.textColor == .white)
        model.perform(.undo)
        #expect(model.captions?.style == CaptionStyle())
        model.perform(.redo)
        #expect(model.captions?.style.fontSize == 80)
    }

    @Test func smartColourLooksBehindEveryCaption() async throws {
        let model = try await generated()
        #expect(model.shownSamples.isEmpty)
        model.editStyle(\.adaptsColor) { $0.adaptsColor = true }
        await model.settleBackdrops()
        #expect(model.backdrops.missing(for: model.previewCaptions, map: model.finalMap).isEmpty)
        for time in [0.5, 4, 9] {
            model.seek(to: time)
            #expect(model.shownSamples.count == 3)
        }
        model.editStyle(\.adaptsColor) { $0.adaptsColor = false }
        #expect(model.shownSamples.isEmpty)
    }

    @Test func movingTheCaptionIsOneUndoStep() async throws {
        let model = try await generated()
        model.moveCaptions(to: CaptionStyle.Place(x: 0.2, y: 0.8))
        #expect(model.captions?.style.position == .custom && model.captions?.style.place == CaptionStyle.Place(x: 0.2, y: 0.8))
        model.perform(.undo)
        #expect(model.captions?.style == CaptionStyle())
    }

    @Test func previewShowsTheCaptionUnderThePlayhead() async throws {
        let model = try await generated()
        model.seek(to: 4)
        #expect(model.shownCaption?.text == "Hoy cortamos vídeos.")
        model.seek(to: 7)
        #expect(model.shownCaption == nil)
        model.markedRange = r(4, 5)
        model.perform(.markRange)
        await model.settle()
        model.seek(to: 5.5)
        #expect(model.shownCaption?.text == "Hoy vídeos.")
        model.perform(.toggleOriginal)
        await model.settle()
        #expect(model.shownCaption?.text == "Hoy cortamos vídeos.")
    }

    @Test func selectingACaptionShowsIt() async throws {
        let model = try await generated()
        for caption in try #require(model.captions).captions {
            model.selectCaption(caption.id)
            #expect(model.shownCaption?.id == caption.id)
        }
    }

    @Test func captionCommandsActOnTheSelectedOne() async throws {
        let model = try await generated()
        #expect(!model.isEnabled(.splitCaption) && !model.isEnabled(.deleteCaption))
        model.perform(.toggleCaptions)
        model.selectCaption(try #require(model.captions).captions[1].id)
        // Recién elegido, el vídeo está en su principio y ya se puede partir.
        #expect(model.isEnabled(.splitCaption))
        model.perform(.splitCaption)
        #expect(texts(model) == ["Hola a todos.", "Hoy", "cortamos vídeos.", "Adiós."])
        model.perform(.undo)
        model.selectCaption(try #require(model.captions).captions[2].id)
        #expect(!model.isEnabled(.splitCaption))
        model.selectCaption(try #require(model.captions).captions[1].id)
        model.seek(to: 4.1)
        model.perform(.splitCaption)
        #expect(texts(model) == ["Hola a todos.", "Hoy", "cortamos vídeos.", "Adiós."])
        model.perform(.mergeCaption)
        #expect(texts(model).count == 3)
        model.perform(.deleteCaption)
        #expect(texts(model) == ["Hola a todos.", "Adiós."])
        #expect(model.selectedCaption == model.captions?.captions[1].id && !model.isEnabled(.mergeCaption))
    }

    @Test func exportsTheChosenCaptions() async throws {
        let model = try await generated()
        model.captionExport = .file
        let target = try FixtureMaker.folder().appending(path: "salida.mp4")
        try await model.export(to: target) { _ in }
        #expect(try String(contentsOf: Exporter.captionFile(for: target), encoding: .utf8).contains("Hoy cortamos vídeos."))
        #expect(model.captionFileInTheWay(of: target) == Exporter.captionFile(for: target))
        model.captionExport = .none
        #expect(model.captionFileInTheWay(of: target) == nil)
    }

    @Test func defaultLanguageIsTheirs() {
        let all = ["de-DE", "en-GB", "en-US", "es-ES", "es-MX"]
        #expect(EditorModel.bestLanguage(for: ["es-MX"], in: all) == "es-MX")
        #expect(EditorModel.bestLanguage(for: ["es-AR", "en-US"], in: all) == "es-ES")
        #expect(EditorModel.bestLanguage(for: ["en-ES"], in: all) == "en-US")
        #expect(EditorModel.bestLanguage(for: ["eu-ES"], in: all) == "es-ES")
        #expect(EditorModel.bestLanguage(for: ["eu-ES"], in: ["de-DE"]) == "de-DE")
    }
}
