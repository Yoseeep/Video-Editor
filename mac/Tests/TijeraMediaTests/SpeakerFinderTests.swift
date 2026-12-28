import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

/// Una sola descarga para todas las pruebas.
private let shared = Task {
    let folder = try FixtureMaker.folder().appending(path: "Modelos")
    try await SpeakerFinder.install(into: folder) { _ in }
    return folder
}

@Suite(.serialized, .timeLimit(.minutes(4))) struct SpeakerFinderTests {
    private func say(_ text: String, _ voice: String) throws -> [Float] { try Sounds.say(text, voice: voice) + [Float](repeating: 0, count: 24_000) }

    private func turns(_ sound: [Float]) async throws -> [SpeakerTurn] {
        let url = try FixtureMaker.folder().appending(path: "voz-1.m4a")
        try Sounds.write([sound], to: url, compressed: true)
        return try await SpeakerFinder.turns(in: url, models: shared.value) { _ in }.arranged(duration: Double(sound.count) / 48_000)
    }

    @Test func twoPeopleTakingTurns() async throws {
        let first = try say("Hola, buenas tardes. Hoy hemos venido a este bar para hablar un rato de cómo se prepara el café.", "Mónica")
        let second = try say("Thank you very much for having me. I have spent thirty years behind a bar, and I still learn something new every day.", "Daniel")
        let third = try say("Pues cuéntanos, por favor, cuál es el error que comete casi todo el mundo cuando lo hace en casa.", "Mónica")
        let found = try await turns(first + second + third)
        let changes = [Double(first.count) / 48_000, Double(first.count + second.count) / 48_000]
        #expect(found.map(\.speaker) == [0, 1, 0], "\(found)")
        guard found.count == 3 else { return }
        #expect(abs(found[1].range.start - changes[0]) < 0.6 && abs(found[2].range.start - changes[1]) < 0.6, "\(found) \(changes)")
    }

    @Test func provisional() async throws {
        for name in ["Paulina", "Daniel", "Jorge", "Juan"] {
            guard let other = try? say("Muchas gracias por invitarme. Llevo treinta años detrás de una barra y todavía aprendo algo cada día.", name) else { print("PRUEBA \(name) no está"); continue }
            let url = try FixtureMaker.folder().appending(path: "voz-1.m4a"), one = try say("Hola, buenas tardes. Hoy hemos venido a este bar para hablar un rato de cómo se prepara el café.", "Mónica")
            try Sounds.write([one + other + one], to: url, compressed: true)
            print("PRUEBA \(name)", Double(one.count) / 48_000, Double(other.count) / 48_000, try await SpeakerFinder.turns(in: url, models: shared.value) { _ in }.map { ($0.speaker, $0.range.start, $0.range.end) })
        }
    }

    @Test func onePersonAlone() async throws {
        let sound = try say("Hola, buenas tardes. Hoy vamos a ver cómo se prepara un buen café, desde el principio.", "Mónica")
        #expect(Set(try await turns(sound).map(\.speaker)) == [0])
    }

    @Test func silenceHasNobody() async throws {
        #expect(try await turns([Float](repeating: 0, count: 480_000)).isEmpty)
    }

    @Test func modelsCanBeDeleted() async throws {
        let copy = try FixtureMaker.folder().appending(path: "Modelos")
        try FileManager.default.copyItem(at: await shared.value, to: copy)
        #expect(SpeakerFinder.isInstalled(in: copy))
        try SpeakerFinder.remove(from: copy)
        #expect(!SpeakerFinder.isInstalled(in: copy) && !FileManager.default.fileExists(atPath: copy.path))
    }
}
