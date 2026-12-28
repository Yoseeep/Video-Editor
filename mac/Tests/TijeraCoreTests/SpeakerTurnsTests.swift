import Foundation
import Testing
@testable import TijeraCore

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }
private func t(_ speaker: Int, _ a: Double, _ b: Double) -> SpeakerTurn { SpeakerTurn(speaker: speaker, range: r(a, b)) }

@Suite struct SpeakerTurnsTests {
    @Test func turnsCoverEverythingAndCountByOrder() {
        // El cambio cae a mitad de la pausa, para no comerse el principio de una palabra.
        #expect([t(7, 5, 8), t(3, 1, 4)].arranged(duration: 10) == [t(0, 0, 4.5), t(1, 4.5, 10)])
        #expect([t(2, 1, 2), t(2, 4, 5)].arranged(duration: 6) == [t(0, 0, 6)])
        #expect([SpeakerTurn]().arranged(duration: 6).isEmpty)
    }

    @Test func overlapBelongsToWhoWasSpeaking() {
        #expect([t(0, 0, 5), t(1, 4, 8)].arranged(duration: 8) == [t(0, 0, 5), t(1, 5, 8)])
        // Una interrupción dentro del turno de otro: no se le quita la palabra.
        #expect([t(0, 0, 8), t(1, 3, 5), t(1, 8, 12)].arranged(duration: 12) == [t(0, 0, 8), t(1, 8, 12)])
    }

    @Test func tinyTurnsJoinThePreviousOne() {
        #expect([t(0, 0, 4), t(1, 4.1, 4.3), t(0, 4.5, 8), t(1, 9, 14)].arranged(duration: 14) == [t(0, 0, 8.5), t(1, 8.5, 14)])
    }

    /// Un golpe que dejó pasar el aislador no es una persona.
    @Test func someoneWhoBarelySpeaksIsNotAPerson() {
        #expect([t(0, 0, 30), t(1, 30, 32.5), t(2, 33, 60)].arranged(duration: 60) == [t(0, 0, 31.5), t(1, 31.5, 60)])
        // En un vídeo corto, dos segundos sí son mucho.
        #expect([t(0, 0, 3), t(1, 3, 5)].arranged(duration: 5).count == 2)
    }

    // MARK: Las pistas

    private func divided(_ change: (inout AudioEdit) -> Void = { _ in }) -> AudioEdit {
        var edit = AudioEdit(originals: [1, 2])
        edit.split(1)
        change(&edit)
        edit.divide(1, by: [t(0, 0, 4), t(1, 4, 7), t(0, 7, 10)])
        return edit
    }

    @Test func everyPersonGetsATrackOfTheSameFile() {
        let edit = divided()
        #expect(edit.tracks.map(\.id) == [.speaker(1, 0), .speaker(1, 1), .background(1), .original(2)])
        #expect(edit[.speaker(1, 0)]?.limits == [r(0, 4), r(7, 10)] && edit[.speaker(1, 1)]?.limits == [r(4, 7)])
        #expect(edit.files == ["voz-1.m4a", "ambiente-1.m4a"])
        #expect(edit.isSplit(1) && edit.isDivided(1) && !edit.isDivided(2))
        #expect(edit.audible().map(\.id) == [.original(1), .original(2)])
    }

    @Test func mutingOnePersonLeavesTheOthers() {
        var edit = divided()
        edit.update(.speaker(1, 1)) { $0.isMuted = true }
        #expect(edit.audible().map(\.id) == [.speaker(1, 0), .background(1), .original(2)])
        #expect(edit[.speaker(1, 0)]?.silent == [r(4, 7), r(10, .infinity)])
        #expect(edit.audible(solo: .speaker(1, 1)).map(\.id) == [.speaker(1, 1)])
        #expect(edit[.speaker(1, 1)]?.silent == [r(0, 4), r(7, .infinity)])
    }

    @Test func editsGoToWhoeverSpeaksThere() {
        let take = Take(file: "toma-1.m4a", length: 1, range: r(5, 6))
        let edit = divided {
            $0.update(.voice(1)) { $0.erase(r(3, 5)); $0.add(take); $0.volume = 0.5 }
        }
        #expect(edit[.speaker(1, 0)]?.erased == [r(3, 4)] && edit[.speaker(1, 1)]?.erased == [r(4, 5)])
        #expect(edit[.speaker(1, 0)]?.takes.isEmpty == true && edit[.speaker(1, 1)]?.takes == [take])
        #expect(edit[.speaker(1, 0)]?.volume == 0.5 && edit[.speaker(1, 1)]?.volume == 0.5)
        var united = edit
        united.unite(1)
        #expect(united.tracks.map(\.id) == [.voice(1), .background(1), .original(2)] && !united.isDivided(1))
        #expect(united[.voice(1)]?.erased == [r(3, 5)] && united[.voice(1)]?.takes == [take] && united[.voice(1)]?.volume == 0.5)
        #expect(united[.voice(1)]?.limits == nil)
    }

    /// Al unirlas, quien estaba callado sigue callado.
    @Test func unitingKeepsMutedPeopleSilent() {
        var edit = divided()
        edit.update(.speaker(1, 1)) { $0.isMuted = true }
        edit.unite(1)
        #expect(edit[.voice(1)]?.erased == [r(4, 7)] && edit[.voice(1)]?.isMuted == false)
        var both = divided()
        for person in 0..<2 { both.update(.speaker(1, person)) { $0.isMuted = true } }
        both.unite(1)
        #expect(both[.voice(1)]?.erased.isEmpty == true && both[.voice(1)]?.isMuted == true)
    }

    @Test func sameEditOnEveryTrackStillSoundsLikeTheOriginal() {
        let edit = divided { for source in [TrackSource.voice(1), .background(1)] { $0.update(source) { $0.erase(r(3, 5)) } } }
        #expect(edit.audible().first?.id == .original(1) && edit.audible().first?.erased == [r(3, 5)])
    }

    @Test func onePersonOrAnUnsplitSoundIsNotDivided() throws {
        var edit = AudioEdit(originals: [1])
        edit.divide(1, by: [t(0, 0, 4), t(1, 4, 7)])
        #expect(edit == AudioEdit(originals: [1]))
        edit.split(1)
        let before = edit
        edit.divide(1, by: [t(0, 0, 10)])
        #expect(edit == before)
        // Los nombres y los turnos se guardan, y volver al original lo olvida todo.
        var named = divided()
        named.update(.speaker(1, 0)) { $0.name = "Ana" }
        #expect(try JSONDecoder().decode(AudioEdit.self, from: JSONEncoder().encode(named)) == named)
        named.join(1)
        #expect(named == AudioEdit(originals: [1, 2]))
    }

    /// Un borrado que cruza un cambio de persona solo calla a la persona en cuya pista se hizo.
    @Test func erasingAcrossAChangeOnlySilencesThatPerson() {
        var edit = divided()
        edit.update(.speaker(1, 0)) { $0.erase(r(3, 5)) }
        edit.update(.background(1)) { $0.erase(r(3, 5)) }
        #expect(edit.audible().first?.id == .speaker(1, 0))
        edit.unite(1)
        #expect(edit[.voice(1)]?.erased == [r(3, 4)])
    }

    /// Una toma que cruza un cambio tapa a las dos personas, y al unirlas todo queda como antes de dividir.
    @Test func takeAcrossAChangeCoversBothPeople() {
        let take = Take(file: "toma-1.m4a", length: 3, range: r(2.5, 5))
        var edit = divided { $0.update(.voice(1)) { $0.add(take) } }
        #expect(edit[.speaker(1, 0)]?.takes == [take] && edit[.speaker(1, 1)]?.takes.isEmpty == true)
        #expect(edit[.speaker(1, 1)]?.erased == [r(4, 5)])
        edit.unite(1)
        #expect(edit[.voice(1)]?.takes == [take] && edit[.voice(1)]?.erased.isEmpty == true)
    }

    @Test func unitedTakesDoNotOverlap() {
        var edit = divided()
        edit.update(.speaker(1, 0)) { $0.add(Take(file: "a.m4a", length: 4, range: r(2, 5))) }
        edit.update(.speaker(1, 1)) { $0.add(Take(file: "b.m4a", length: 4, range: r(4, 7))) }
        edit.unite(1)
        let ranges = edit[.voice(1)]?.takes.map(\.range) ?? []
        #expect(ranges == [r(2, 4), r(4, 7)])
    }
}
