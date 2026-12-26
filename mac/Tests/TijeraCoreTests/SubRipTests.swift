import Foundation
import Testing
@testable import TijeraCore

@Suite struct SubRipTests {
    private func shown(_ text: String, _ start: Double, _ end: Double) -> ShownCaption {
        ShownCaption(id: UUID(), text: text, range: TimeRange(start: start, end: end))
    }

    @Test func writesTheExactFormat() {
        let text = SubRip.text([shown("Hola, bienvenidos al canal.", 0, 1.9), shown("Hoy vamos a ver cómo cortar los silencios de un vídeo", 3661.5, 3664)])
        #expect(text == """
            1
            00:00:00,000 --> 00:00:01,900
            Hola, bienvenidos al canal.

            2
            01:01:01,500 --> 01:01:04,000
            Hoy vamos a ver cómo cortar
            los silencios de un vídeo


            """)
    }

    @Test func roundsWithoutOverlap() {
        let text = SubRip.text([shown("a", 0.9996, 1.9996), shown("b", 1.9996, 59.9999)])
        #expect(text.contains("00:00:01,000 --> 00:00:02,000"))
        #expect(text.contains("00:00:02,000 --> 00:01:00,000"))
    }

    @Test func blankLinesInsideTextAreRemoved() {
        #expect(SubRip.text([shown("uno\n\ndos", 0, 1)]) == "1\n00:00:00,000 --> 00:00:01,000\nuno dos\n\n")
    }

    @Test func nothingToWrite() {
        #expect(SubRip.text([]).isEmpty)
    }
}

@Suite struct ProjectCaptionTests {
    @Test func oldProjectsStillOpen() throws {
        let json = #"{"version":1,"id":"6F0D7E43-9A0B-4C55-9C0E-0D1B9C6F2A11","sourcePath":"/v.mov","bookmark":"","settings":{"thresholdDB":-40,"minimumDuration":0.5,"margin":0.2},"review":{"duration":10,"segments":[]},"updatedAt":0}"#
        let project = try JSONDecoder().decode(Project.self, from: Data(json.utf8))
        #expect(project.captions == nil && project.review.duration == 10)
    }

    @Test func captionsSurviveSaving() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ProjectStore(root: root)
        var track = CaptionTrack(language: "es-ES", captions: CaptionBuilder.build(spoken("Hola. Adiós.")))
        track.setText(track.captions[1].id, "Hasta luego.")
        track.style.fontSize = 90
        track.style.textColor = CaptionColor(red: 1, green: 0.8, blue: 0)
        track.style.isVisible = false
        var project = Project(sourcePath: "/v.mov", bookmark: Data(), settings: SilenceSettings(thresholdDB: -40), review: ReviewState(duration: 10))
        project.captions = track
        try store.save(project)
        #expect(try store.load(project.id).captions == track)
    }
}
