import Foundation
import Testing
@testable import TijeraCore

@Suite final class ProjectStoreTests {
    let root = FileManager.default.temporaryDirectory.appending(path: "tijera-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: root) }

    private func project(_ path: String, minutesAgo: Double = 0) -> Project {
        var review = ReviewState(duration: 10)
        review.addManualCut(TimeRange(start: 1, end: 2))
        return Project(sourcePath: path, bookmark: Data([1, 2]), settings: SilenceSettings(thresholdDB: -40), review: review,
                       updatedAt: Date(timeIntervalSince1970: 1_000_000 - minutesAgo * 60))
    }

    @Test func roundTripsProject() throws {
        let store = ProjectStore(root: root), original = project("/v/a.mp4")
        try store.save(original)
        let loaded = try store.load(original.id)
        #expect(loaded == original)
        #expect(loaded.version == 1)
    }

    @Test func listsNewestFirstWithSize() throws {
        let store = ProjectStore(root: root), old = project("/v/a.mp4", minutesAgo: 5), new = project("/v/b.mp4")
        try store.save(old)
        try store.save(new)
        try Data(count: 5_000).write(to: store.folder(for: old.id).appending(path: "convertido.mov"))
        let list = store.list()
        #expect(list.map(\.project.id) == [new.id, old.id])
        #expect(list[1].bytes > 5_000)
        #expect(list[0].bytes > 0 && list[0].bytes < 5_000)
    }

    @Test func deleteRemovesWholeFolder() throws {
        let store = ProjectStore(root: root), p = project("/v/a.mp4")
        try store.save(p)
        try store.delete(p.id)
        #expect(!FileManager.default.fileExists(atPath: store.folder(for: p.id).path))
        #expect(store.list().isEmpty)
    }

    @Test func corruptProjectIsSkippedInList() throws {
        let store = ProjectStore(root: root), good = project("/v/a.mp4"), bad = project("/v/b.mp4")
        try store.save(good)
        try store.save(bad)
        let file = store.folder(for: bad.id).appending(path: "project.json")
        try Data("{".utf8).write(to: file)
        #expect(store.list().map(\.project.id) == [good.id])
        #expect(FileManager.default.fileExists(atPath: file.path))
    }

    @Test func findsWorkForSameVideo() throws {
        let store = ProjectStore(root: root), p = project("/v/a.mp4")
        try store.save(p)
        #expect(store.find(sourcePath: "/v/a.mp4")?.id == p.id)
        #expect(store.find(sourcePath: "/v/otro.mp4") == nil)
    }

    @Test func emptyStoreListsNothing() {
        #expect(ProjectStore(root: root).list().isEmpty)
    }

    @Test func findsOnlyTheSameContent() throws {
        let store = ProjectStore(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let video = root.appending(path: "a.mp4")
        try Data(repeating: 1, count: 300_000).write(to: video)
        var p = project(video.path)
        p.stamp = try #require(SourceStamp(of: video))
        try store.save(p)
        #expect(store.find(sourcePath: video.path, stamp: SourceStamp(of: video))?.id == p.id)
        var other = Data(repeating: 1, count: 300_000)
        other[299_999] = 2
        try other.write(to: video)
        #expect(SourceStamp(of: video) != p.stamp)
        #expect(store.find(sourcePath: video.path, stamp: SourceStamp(of: video)) == nil)
        #expect(SourceStamp(of: root.appending(path: "no-existe")) == nil)
    }

    @Test func sweepRemovesOnlyAbandonedConversions() throws {
        let store = ProjectStore(root: root), files = FileManager.default
        var kept = project("/v/a.mkv")
        kept.convertedFile = "convertido-1.mov"
        let broken = project("/v/b.mkv"), abandoned = UUID()
        try store.save(kept)
        try store.save(broken)
        try Data("{".utf8).write(to: store.folder(for: broken.id).appending(path: "project.json"))
        try files.createDirectory(at: store.folder(for: abandoned), withIntermediateDirectories: true)
        try files.createDirectory(at: root.appending(path: "otra carpeta"), withIntermediateDirectories: true)
        let left = [store.folder(for: kept.id).appending(path: "convertido-1.mov"), store.folder(for: broken.id).appending(path: "convertido-3.mov")]
        let gone = [store.folder(for: kept.id).appending(path: "convertido-2.mov"), store.folder(for: abandoned).appending(path: "convertido-4.mov")]
        for file in left + gone { try Data("x".utf8).write(to: file) }
        store.sweep()
        #expect(left.allSatisfy { files.fileExists(atPath: $0.path) })
        #expect(!gone.contains { files.fileExists(atPath: $0.path) })
        #expect(!files.fileExists(atPath: store.folder(for: abandoned).path))
        #expect(files.fileExists(atPath: root.appending(path: "otra carpeta").path))
    }

    @Test func oldProjectsOpenWithoutAudio() throws {
        let store = ProjectStore(root: root), old = project("/v/a.mp4")
        try store.save(old)
        #expect(try !String(contentsOf: store.folder(for: old.id).appending(path: "project.json"), encoding: .utf8).contains("audio"))
        #expect(try store.load(old.id).audio == nil)
    }

    @Test func sweepRemovesOnlyUnusedAudio() throws {
        let store = ProjectStore(root: root)
        var p = project("/v/a.mp4"), audio = AudioEdit(originals: [2])
        audio.split(2)
        audio.setMusic(true, in: 2)
        audio.update(.voice(2)) { $0.add(Take(file: "toma-a.m4a", length: 1, range: TimeRange(start: 1, end: 2))) }
        p.audio = audio
        try store.save(p)
        let kept = ["voz-2.m4a", "musica-2.m4a", "ambiente-2.m4a", "toma-a.m4a", "otra.m4a"], gone = ["musica-3.m4a", "ambiente-3.m4a", "fondo-limpio-2.m4a", "voz-3.m4a", "fondo-limpio-3.m4a", "fondo-2.m4a", "fondo-sin-voz-2.m4a", "toma-b.m4a", "separando-x-voz-2.m4a"]
        for name in kept + gone { try Data("x".utf8).write(to: store.folder(for: p.id).appending(path: name)) }
        store.sweep()
        let left = try FileManager.default.contentsOfDirectory(atPath: store.folder(for: p.id).path)
        #expect(Set(left) == Set(kept + ["project.json"]))
    }
}
