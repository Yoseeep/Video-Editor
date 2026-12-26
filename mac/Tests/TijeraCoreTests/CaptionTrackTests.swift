import Foundation
import Testing
@testable import TijeraCore

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

@Suite struct CaptionTrackTests {
    /// «uno dos tres» de 1 a 4 s y «cuatro cinco» de 6 a 8 s: un segundo por palabra.
    private var track = CaptionTrack(language: "es-ES", captions: CaptionBuilder.build(spoken("uno dos tres", from: 1, each: 1) + spoken("cuatro cinco", from: 6, each: 1)))
    private var first: UUID { track.captions[0].id }
    private var second: UUID { track.captions[1].id }

    private func shown(_ cuts: TimeRange..., duration: Double = 10) -> [ShownCaption] {
        track.shown(in: CutMap(duration: duration, cuts: cuts))
    }

    @Test func wordsInsideACutDisappear() {
        #expect(shown(r(2, 3)).map(\.text) == ["uno tres", "cuatro cinco"])
        #expect(shown(r(0.5, 4.5)).map(\.text) == ["cuatro cinco"])
    }

    @Test func partlyCutWordStays() {
        #expect(shown(r(2.2, 3)).map(\.text)[0] == "uno dos tres")
        #expect(shown(r(2.005, 3)).map(\.text)[0] == "uno tres")
    }

    @Test mutating func correctedTextSurvivesAPartialCut() {
        track.setText(first, "Un, dos, tres")
        #expect(shown(r(2, 4)).map(\.text)[0] == "Un, dos, tres")
        #expect(shown(r(2, 4))[0].range == r(1, 2))
        #expect(shown(r(1, 4)).map(\.text) == ["cuatro cinco"])
    }

    @Test func undoingTheCutBringsEverythingBack() {
        let before = shown()
        _ = shown(r(0, 9))
        #expect(shown() == before && before.map(\.text) == ["uno dos tres", "cuatro cinco"])
    }

    @Test func timesFollowTheCuts() {
        #expect(shown().map(\.range) == [r(1, 4), r(6, 8)])
        #expect(shown(r(0, 1)).map(\.range) == [r(0, 3), r(5, 7)])
        #expect(shown(r(2, 3)).map(\.range) == [r(1, 3), r(5, 7)])
    }

    @Test func shortCaptionsLastOneSecond() {
        let words = [Word(text: "Sí.", range: r(1, 1.2)), Word(text: "No.", range: r(1.5, 1.7)), Word(text: "Fin.", range: r(4.5, 4.7))]
        let track = CaptionTrack(language: "es-ES", captions: CaptionBuilder.build(words))
        #expect(track.shown(in: CutMap(duration: 5, cuts: [])).map(\.range) == [r(1, 1.5), r(1.5, 2.5), r(4.5, 5)])
    }

    @Test mutating func splitAutomaticByWords() {
        track.split(first, at: 2.6)
        #expect(track.captions.map(\.text) == ["uno dos", "tres", "cuatro cinco"])
        #expect(track.captions.map(\.range) == [r(1, 3), r(3, 4), r(6, 8)])
        #expect(track.hasCorrections)
    }

    @Test mutating func movingACaptionDoesNotBringBackCutWords() {
        track.setRange(first, r(1, 4.5))
        #expect(shown(r(2, 3)).map(\.text) == ["uno tres", "cuatro cinco"])
        #expect(shown(r(2, 3))[0].range == r(1, 3.5))
        track.split(first, at: 2.6)
        #expect(track.captions.map(\.text) == ["uno dos", "tres", "cuatro cinco"])
        #expect(track.captions.map(\.range) == [r(1, 2.6), r(2.6, 4.5), r(6, 8)])
        track.merge(first)
        #expect(shown(r(2, 3)).map(\.text) == ["uno tres", "cuatro cinco"])
    }

    @Test mutating func removingOrMergingCountsAsCorrecting() {
        #expect(!track.hasCorrections)
        var other = track
        track.remove(first)
        other.merge(other.captions[0].id)
        #expect(track.hasCorrections && other.hasCorrections)
    }

    @Test mutating func splitCorrectedByProportion() {
        track.setText(first, "aaaa bbbb cccc dddd")
        track.split(first, at: 2.5)
        #expect(track.captions.map(\.text) == ["aaaa bbbb", "cccc dddd", "cuatro cinco"])
        #expect(track.captions.map(\.range) == [r(1, 2.5), r(2.5, 4), r(6, 8)])
        #expect(track.captions[1].correctedText != nil)
    }

    /// Al elegir un subtítulo, el vídeo se queda justo en su principio: también ahí tiene que poder partirse.
    @Test mutating func splitPointIsThePlayheadOrTheMiddle() {
        #expect(track.splitTime(of: first, near: 2.6) == 2.6)
        for time in [0, 1, 1.2, 3.9, 9] { #expect(track.splitTime(of: first, near: time) == 2) }
        #expect(track.splitTime(of: second, near: 6) == 7)
        track.setText(first, "sola")
        #expect(track.splitTime(of: first, near: 2.5) == nil)
        track.setText(first, "aaaa bbbb cccc dddd")
        #expect(track.splitTime(of: first, near: 3) == 3 && track.splitTime(of: first, near: 1) == 2.5)
        #expect(track.splitTime(of: UUID(), near: 1) == nil)
    }

    @Test mutating func splittingWhereSaidAlwaysWorks() throws {
        for time in [1.0, 2.6, 4] {
            var copy = track
            copy.split(first, at: try #require(copy.splitTime(of: first, near: time)))
            #expect(copy.captions.count == 3)
        }
        track.setRange(first, r(3.5, 5))
        track.split(first, at: try #require(track.splitTime(of: first, near: 3.5)))
        #expect(track.captions.count == 3)
    }

    @Test mutating func splitAtTheEdgeDoesNothing() {
        let before = track
        for time in [0, 1, 1.2, 3.9, 4, 7.9] { track.split(first, at: time) }
        #expect(track == before)
        track.setText(first, "sola")
        let corrected = track
        track.split(first, at: 2.5)
        #expect(track == corrected)
    }

    @Test mutating func mergeKeepsCorrections() {
        track.merge(second)
        #expect(track.captions.count == 2)
        track.setText(second, "cuatro y cinco")
        track.merge(first)
        #expect(track.captions.map(\.text) == ["uno dos tres cuatro y cinco"])
        #expect(track.captions[0].range == r(1, 8) && track.hasCorrections)
    }

    @Test mutating func mergedAutomaticKeepsFollowingWords() {
        track.merge(first)
        #expect(shown(r(2, 7)).map(\.text) == ["uno cinco"])
    }

    @Test mutating func editedTimesStayBetweenNeighbours() {
        track.setRange(first, r(0.5, 7))
        #expect(track.captions[0].range == r(0.5, 6) && track.hasCorrections)
        track.setRange(second, r(9, 8))
        #expect(track.captions[1].range == r(6, 8))
    }

    @Test mutating func emptyTextRemoves() {
        track.setText(first, "  \n ")
        #expect(track.captions.map(\.text) == ["cuatro cinco"])
        track.remove(first)
        #expect(track.captions.isEmpty)
    }

    @Test mutating func aNewTakeReplacesItsWords() {
        track.replace(r(2, 3), with: [Word(text: "diez", range: r(2.1, 2.8))])
        #expect(track.captions.map(\.text) == ["uno diez tres", "cuatro cinco"] && track.captions[1].id == second)
        track.replace(r(6, 8), with: [])
        #expect(track.captions.map(\.text) == ["uno diez tres"])
        track.replace(r(8, 9), with: [Word(text: "Adiós.", range: r(8, 9))])
        #expect(track.captions.map(\.text) == ["uno diez tres", "Adiós."])
    }

    @Test mutating func aNewTakeKeepsHandCorrections() {
        track.setText(first, "Uno, dos y tres")
        track.replace(r(3, 4), with: [Word(text: "diez", range: r(3, 4))])
        #expect(track.captions[0].text == "Uno, dos y diez")
        track.setText(second, "Cuatro CINCO")
        track.replace(r(6, 7), with: [Word(text: "nueve", range: r(6, 7))])
        #expect(track.captions[1].text == "nueve CINCO")
    }

    @Test mutating func wordsHalfwayStayWithoutOverlapping() {
        track.replace(r(1.8, 3.1), with: [Word(text: "diez", range: r(1.8, 3))])
        #expect(track.captions[0].words == [Word(text: "uno", range: r(1, 1.8)), Word(text: "diez", range: r(1.8, 3)), Word(text: "tres", range: r(3.1, 4))])
    }

    @Test mutating func sameTextIsNotACorrection() {
        track.setText(first, " uno dos  tres\n")
        #expect(!track.hasCorrections)
    }
}

@Test func findsTheCaptionOnScreen() {
    let shown = [r(1, 2), r(2, 3), r(5, 6)].map { ShownCaption(id: UUID(), text: "a", range: $0) }
    let found = [0.5, 1, 1.99, 2, 3, 4, 5.5, 6].map { time in shown.firstIndex { $0.id == shown.caption(at: time)?.id } }
    #expect(found == [nil, 0, 0, 1, nil, nil, 2, nil])
    #expect([ShownCaption]().caption(at: 1) == nil)
}
