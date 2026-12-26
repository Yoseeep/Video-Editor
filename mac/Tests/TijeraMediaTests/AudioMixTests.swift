import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

/// Cada pista lleva un tono distinto: 440 el original, 1000 la voz, 3000 el fondo y 2000 la toma.
@Suite(.timeLimit(.minutes(4))) struct AudioMixTests {
    private struct Scene {
        let url: URL, folder: URL, id: Int32
        var edit: AudioEdit

        init(duration: Double = 10) async throws {
            url = try await FixtureMaker.video(duration: duration)
            folder = try FixtureMaker.folder()
            id = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio)[0].trackID
            edit = AudioEdit(originals: [id])
            edit.split(id)
            try Sounds.write([Sounds.tone(1_000, duration)], to: folder.appending(path: "voz-\(id).m4a"), compressed: true)
            try Sounds.write([Sounds.tone(3_000, duration)], to: folder.appending(path: "fondo-\(id).m4a"), compressed: true)
            try Sounds.write([Sounds.tone(2_000, 2)], to: folder.appending(path: "toma-1.m4a"), compressed: true)
        }

        func built(cuts: [TimeRange] = [], solo: TrackSource? = nil) async throws -> EditedMedia {
            let asset = AVURLAsset(url: url)
            let map = CutMap(duration: try await asset.load(.duration).seconds, cuts: cuts)
            return try await CompositionBuilder.build(from: asset, map: map, sound: Sound(edit: edit, folder: folder, solo: solo))
        }

        func heard(cuts: [TimeRange] = [], solo: TrackSource? = nil) async throws -> [Float] {
            let media = try await built(cuts: cuts, solo: solo)
            return try await Sounds.heard(in: media.composition, mix: media.audioMix)
        }
    }

    private func isNear(_ a: Double, _ b: Double, _ margin: Double = 0.7) -> Bool { abs(a - b) < margin }

    @Test func erasingSilencesOnlyThatTrack() async throws {
        var scene = try await Scene()
        scene.edit.update(.background(scene.id)) { $0.erase(r(2, 4)) }
        let sound = try await scene.heard()
        #expect(isNear(Sounds.tone(1_000, in: sound, 2.1, 3.9), -12) && Sounds.tone(3_000, in: sound, 2.1, 3.9) < -60)
        #expect(isNear(Sounds.tone(3_000, in: sound, 0.5, 1.9), -12) && isNear(Sounds.tone(3_000, in: sound, 4.1, 9.5), -12))
        #expect(Sounds.tone(440, in: sound, 0.5, 9.5) < -60)
        #expect(abs(Double(sound.count) / 48_000 - 10) < 0.05)
    }

    @Test func volumeChangesTheLevel() async throws {
        var scene = try await Scene()
        scene.edit.update(.voice(scene.id)) { $0.volume = 2 }
        scene.edit.update(.background(scene.id)) { $0.volume = 0.5 }
        let sound = try await scene.heard()
        #expect(isNear(Sounds.tone(1_000, in: sound, 1, 9), -6) && isNear(Sounds.tone(3_000, in: sound, 1, 9), -18))
    }

    @Test func untouchedSplitSoundsLikeTheOriginal() async throws {
        let scene = try await Scene()
        let sound = try await scene.heard()
        #expect(isNear(Sounds.tone(440, in: sound, 1, 9), -12) && Sounds.tone(1_000, in: sound, 1, 9) < -60 && Sounds.tone(3_000, in: sound, 1, 9) < -60)
    }

    @Test func soloPlaysOneTrack() async throws {
        let scene = try await Scene()
        let sound = try await scene.heard(solo: .background(scene.id))
        #expect(isNear(Sounds.tone(3_000, in: sound, 1, 9), -12) && Sounds.tone(1_000, in: sound, 1, 9) < -60 && Sounds.tone(440, in: sound, 1, 9) < -60)
    }

    @Test func takeReplacesTheVoiceOnly() async throws {
        var scene = try await Scene()
        scene.edit.update(.voice(scene.id)) { $0.add(Take(file: "toma-1.m4a", length: 2, range: r(3, 5), gain: 0.5)) }
        let sound = try await scene.heard()
        #expect(isNear(Sounds.tone(2_000, in: sound, 3.1, 4.9), -18) && Sounds.tone(1_000, in: sound, 3.1, 4.9) < -60)
        #expect(isNear(Sounds.tone(3_000, in: sound, 3.1, 4.9), -12) && isNear(Sounds.tone(1_000, in: sound, 5.1, 9), -12))
        #expect(Sounds.tone(2_000, in: sound, 0.5, 2.9) < -60 && Sounds.tone(2_000, in: sound, 5.1, 9) < -60)
    }

    /// Cortar 3,5–4,5 a mitad de una toma de 3 a 5: quedan sus dos extremos, pegados.
    @Test func cutsInsideTakesAndErasuresStayInSync() async throws {
        var scene = try await Scene()
        scene.edit.update(.voice(scene.id)) { $0.add(Take(file: "toma-1.m4a", length: 2, range: r(3, 5))); $0.erase(r(7, 8)) }
        let sound = try await scene.heard(cuts: [r(3.5, 4.5), r(7.2, 7.4)])
        #expect(isNear(Sounds.tone(2_000, in: sound, 3.05, 3.95), -12, 1.5) && Sounds.tone(2_000, in: sound, 4.05, 6) < -60)
        #expect(isNear(Sounds.tone(1_000, in: sound, 4.05, 5.95), -12) && Sounds.tone(1_000, in: sound, 6.05, 6.75) < -60)
        #expect(isNear(Sounds.tone(1_000, in: sound, 6.85, 8.7), -12))
    }

    @Test func changingVolumeKeepsPlaying() async throws {
        var scene = try await Scene()
        let media = try await scene.built()
        let item = await AVPlayerItem(asset: media.composition), player = await AVPlayer(playerItem: item)
        await MainActor.run { item.audioMix = media.audioMix; player.play() }
        for _ in 0..<200 where await player.currentTime().seconds < 0.5 { try await Task.sleep(for: .milliseconds(20)) }
        let before = await player.currentTime().seconds
        scene.edit.update(.background(scene.id)) { $0.volume = 0 }
        let mix = media.mix(scene.edit)
        await MainActor.run { item.audioMix = mix }
        try await Task.sleep(for: .milliseconds(300))
        let after = await player.currentTime().seconds
        #expect(before >= 0.5 && after > before && after < before + 1.5, "\(before) \(after)")
        await player.pause()
        let sound = try await Sounds.heard(in: media.composition, mix: mix)
        #expect(isNear(Sounds.tone(1_000, in: sound, 1, 9), -12) && Sounds.tone(3_000, in: sound, 1, 9) < -60)
    }

    @Test func missingVoiceFileIsReported() async throws {
        let scene = try await Scene(duration: 2)
        try FileManager.default.removeItem(at: scene.folder.appending(path: "voz-\(scene.id).m4a"))
        await #expect(throws: MediaError.sourceMissing) { _ = try await scene.built() }
    }

    @Test func exportsWhatIsHeard() async throws {
        var scene = try await Scene()
        scene.edit.update(.voice(scene.id)) { $0.erase(r(2, 4)) }
        scene.edit.update(.background(scene.id)) { $0.isMuted = true }
        let output = try FixtureMaker.folder().appending(path: "salida.mp4")
        try await Exporter.export(AVURLAsset(url: scene.url), source: scene.url, map: CutMap(duration: 10, cuts: [r(6, 7)]), to: output,
                                  sound: Sound(edit: scene.edit, folder: scene.folder)) { _ in }
        let asset = AVURLAsset(url: output), sound = try await Sounds.heard(in: asset)
        #expect(abs(try await asset.load(.duration).seconds - 9) < 0.1)
        #expect(isNear(Sounds.tone(1_000, in: sound, 4.2, 8.8), -12, 1.5) && Sounds.tone(1_000, in: sound, 2.2, 3.8) < -50 && Sounds.tone(3_000, in: sound, 1, 8) < -50)
    }
}
