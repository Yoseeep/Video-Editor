import Foundation
import Testing
@testable import TijeraCore

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }
private func take(_ a: Double, _ b: Double, length: Double? = nil) -> Take { Take(file: "toma-1.m4a", length: length ?? b - a, range: r(a, b)) }

@Suite struct AudioEditTests {
    private var split: AudioEdit {
        var edit = AudioEdit(originals: [2])
        edit.split(2)
        return edit
    }

    @Test func erasingMergesNeighbours() {
        var track = AudioTrack(.voice(1))
        track.erase(r(1, 2)); track.erase(r(4, 5)); track.erase(r(2, 3))
        #expect(track.erased == [r(1, 3), r(4, 5)])
        track.erase(r(2.5, 4.5))
        #expect(track.erased == [r(1, 5)])
    }

    @Test func restoringPartOfAnErasedStretch() {
        var track = AudioTrack(.voice(1))
        track.erase(r(1, 5))
        track.restore(r(2, 3))
        #expect(track.erased == [r(1, 2), r(3, 5)])
        #expect(track.isErased(r(3.5, 4)) && !track.isErased(r(1.5, 2.5)))
    }

    @Test func untouchedSplitSoundsLikeTheOriginal() {
        var edit = split
        #expect(edit.tracks.map(\.id) == [.voice(2), .background(2)])
        #expect(edit.audible().map(\.id) == [.original(2)])
        for id in edit.tracks.map(\.id) { edit.update(id) { $0.volume = 0.5; $0.erase(r(1, 2)) } }
        #expect(edit.audible().map(\.id) == [.original(2)])
        #expect(edit.audible().first?.volume == 0.5 && edit.audible().first?.erased == [r(1, 2)])
        edit.update(.background(2)) { $0.volume = 0.4 }
        #expect(edit.audible().map(\.id) == [.voice(2), .background(2)])
    }

    @Test func removedAndMutedTracksAreSilent() {
        var edit = split
        edit.update(.background(2)) { $0.isMuted = true }
        #expect(edit.audible().map(\.id) == [.voice(2)])
        edit.update(.voice(2)) { $0.isRemoved = true }
        #expect(edit.audible().isEmpty)
    }

    @Test func soloIgnoresMute() {
        var edit = split
        edit.update(.background(2)) { $0.isMuted = true }
        #expect(edit.audible(solo: .background(2)).map(\.id) == [.background(2)])
        #expect(edit.audible(solo: .background(2)).first?.isMuted == false)
        // Una pista que ya no está no deja el vídeo mudo.
        #expect(edit.audible(solo: .original(9)).map(\.id) == [.voice(2)])
    }

    @Test func splittingKeepsWhatWasDone() {
        var edit = AudioEdit(originals: [1, 2])
        edit.update(.original(1)) { $0.volume = 0.5; $0.erase(r(1, 2)); $0.add(take(3, 4)) }
        edit.split(1)
        #expect(edit.tracks.map(\.id) == [.voice(1), .background(1), .original(2)])
        #expect(edit.tracks[0].takes.count == 1 && edit.tracks[0].erased == [r(1, 2)] && edit.tracks[0].volume == 0.5)
        #expect(edit.tracks[1].takes.isEmpty && edit.tracks[1].erased == [r(1, 2), r(3, 4)] && edit.tracks[1].volume == 0.5)
    }

    @Test func joinForgetsVoiceAndBackground() {
        var edit = split
        edit.setMusic(true, in: 2)
        #expect(edit.files == ["voz-2.m4a", "musica-2.m4a", "ambiente-2.m4a"])
        edit.update(.voice(2)) { $0.add(take(1, 2)) }
        #expect(edit.files.contains("toma-1.m4a"))
        edit.join(2)
        #expect(edit == AudioEdit(originals: [2]) && edit.files.isEmpty)
    }

    @Test func musicStartsLikeTheRestOfTheBackground() {
        var edit = split
        edit.update(.voice(2)) { $0.volume = 0.5 }
        edit.update(.background(2)) { $0.isMuted = true; $0.erase(r(3, 4)) }
        edit.setMusic(true, in: 2)
        #expect(edit.tracks.map(\.id) == [.voice(2), .music(2), .background(2)])
        #expect(edit[.music(2)]?.isMuted == true && edit[.music(2)]?.erased == [r(3, 4)] && edit[.music(2)]?.volume == 1)
        // Pedirlo otra vez, o sin haber separado, no cambia nada.
        let once = edit
        edit.setMusic(true, in: 2); edit.setMusic(true, in: 7)
        #expect(edit == once)
        edit.setMusic(false, in: 2)
        #expect(edit.tracks.map(\.id) == [.voice(2), .background(2)])
    }

    @Test func originalNeedsEveryTrackToBeTheSame() {
        var edit = split
        edit.setMusic(true, in: 2)
        #expect(edit.audible().map(\.id) == [.original(2)])
        edit.update(.music(2)) { $0.isMuted = true }
        #expect(edit.audible().map(\.id) == [.voice(2), .background(2)])
        #expect(edit.audible(solo: .music(2)).map(\.id) == [.music(2)])
        edit.update(.music(2)) { $0.isMuted = false; $0.isRemoved = true }
        #expect(edit.audible().map(\.id) == [.voice(2), .background(2)])
    }

    @Test func newTakeReplacesTheOneItCovers() {
        var track = AudioTrack(.voice(1))
        track.add(take(1, 5))
        track.add(take(2, 3))
        #expect(track.takes.map(\.range) == [r(1, 2), r(2, 3), r(3, 5)])
        #expect(track.takes.map(\.offset) == [0, 0, 2])
        #expect(Set(track.takes.map(\.id)).count == 3)
        track.add(take(0, 10))
        #expect(track.takes.map(\.range) == [r(0, 10)])
    }

    @Test func levelsLeaveRoomForTakes() {
        var track = AudioTrack(.voice(1))
        track.volume = 0.5
        track.erase(r(1, 2))
        track.erase(r(4, 6))
        track.add(take(5, 7))
        // Regrabar sobre algo borrado lo recupera ahí.
        #expect(track.erased == [r(1, 2), r(4, 5)])
        #expect(track.silent == [r(1, 2), r(4, 7)])
        track.erase(r(6, 6.5))
        #expect(track.audibleParts(of: track.takes[0]) == [r(5, 6), r(6.5, 7)])
    }

    @Test func shortTakeStopsWhenItEnds() {
        var track = AudioTrack(.voice(1))
        track.add(take(1, 3, length: 1.5))
        #expect(track.audibleParts(of: track.takes[0]) == [r(1, 2.5)])
        #expect(track.silent == [r(1, 3)])
    }

    @Test func longerTakeIsReported() {
        #expect(take(1, 2, length: 1.04).fit == .fits)
        guard case .longer(let extra) = take(1, 2, length: 1.2).fit else { Issue.record("debía sobrar"); return }
        #expect(abs(extra - 0.2) < 0.001)
    }

    @Test func takesAndTracksCanBeRecovered() {
        var edit = split
        edit.update(.voice(2)) { $0.add(take(1, 2)); $0.add(take(5, 6)); $0.removeTakes(in: r(1.5, 3)) }
        #expect(edit[.voice(2)]?.takes.map(\.range) == [r(5, 6)] && edit[.voice(2)]?.silent == [r(5, 6)])
        #expect(edit[.voice(2)]?.hasTakes(in: r(1, 2)) == false && edit[.voice(2)]?.hasTakes(in: r(4, 5.5)) == true)
        edit.update(.background(2)) { $0.isRemoved = true }
        #expect(edit.hasRemovedTracks)
        edit.restoreTracks()
        #expect(!edit.hasRemovedTracks)
    }

    @Test func survivesSaving() throws {
        var edit = split
        edit.update(.voice(2)) { $0.add(take(1, 2)); $0.erase(r(3, 4)); $0.volume = 1.5 }
        #expect(try JSONDecoder().decode(AudioEdit.self, from: JSONEncoder().encode(edit)) == edit)
    }

    /// La música mejorada va en archivos aparte: así se puede volver a la de antes.
    @Test func fineMusicTakesThePlaceOfTheOther() {
        var edit = AudioEdit(originals: [1, 3])
        edit.split(1)
        edit.setMusic(true, in: 1)
        edit.update(.music(1)) { $0.isMuted = true }
        edit.update(.background(1)) { $0.volume = 0.5 }
        let before = edit
        edit.setFineMusic(true, in: 1)
        #expect(edit.tracks.map(\.id) == [.voice(1), .fineMusic(1), .fineBackground(1), .original(3)])
        #expect(edit[.fineMusic(1)]?.isMuted == true && edit[.fineBackground(1)]?.volume == 0.5)
        // Los de antes se conservan, para volver a ellos sin repetir el trabajo.
        #expect(edit.files == ["voz-1.m4a", "musica-1.m4a", "ambiente-1.m4a", "musica-fina-1.m4a", "ambiente-fino-1.m4a"])
        #expect(edit.hasFineMusic(1) && !edit.hasFineMusic(3) && !before.hasFineMusic(1))
        edit.setFineMusic(false, in: 1)
        #expect(edit == before)
    }

    /// El reparto rápido puede no ver una música que llega con mucho eco.
    @Test func fineMusicAppearsWhereThereWasNone() {
        var edit = AudioEdit(originals: [1])
        edit.setFineMusic(true, in: 1)
        #expect(edit == AudioEdit(originals: [1]))
        edit.split(1)
        edit.update(.background(1)) { $0.erase(TimeRange(start: 1, end: 2)) }
        edit.setFineMusic(true, in: 1)
        #expect(edit.tracks.map(\.id) == [.voice(1), .fineMusic(1), .fineBackground(1)])
        #expect(edit[.fineMusic(1)]?.erased == [TimeRange(start: 1, end: 2)])
        edit.join(1)
        #expect(edit == AudioEdit(originals: [1]))
    }

    @Test func untouchedFineTracksSoundLikeTheOriginal() {
        var edit = AudioEdit(originals: [1])
        edit.split(1)
        edit.setFineMusic(true, in: 1)
        #expect(edit.audible().map(\.id) == [.original(1)])
        edit.update(.fineMusic(1)) { $0.isMuted = true }
        #expect(edit.audible().map(\.id) == [.voice(1), .fineBackground(1)])
    }
}
