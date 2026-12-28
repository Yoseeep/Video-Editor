// Prueba desechable: quién habla en cada momento. speakers <voz.wav> <turnos.txt>
import FluidAudio
import Foundation

let voice = URL(fileURLWithPath: CommandLine.arguments[1])
let turns = try String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ") }
    .map { (who: String($0[0]), start: Double($0[1])!, end: Double($0[2])!) }
let manager = OfflineDiarizerManager(config: OfflineDiarizerConfig())
try await manager.prepareModels()
let samples = try AudioConverter().resampleAudioFile(path: voice.path), start = Date()
let result = try await manager.process(audio: samples)
print("tardó", Date().timeIntervalSince(start), "s para", Double(samples.count) / 16_000)
for s in result.segments { print(s.speakerId, s.startTimeSeconds, s.endTimeSeconds) }
// En cada décima en que habla solo una persona, a quién se le da, con la mejor correspondencia.
var counts: [String: [String: Int]] = [:]
var total = 0
for tick in 0..<Int(turns.map(\.end).max()! * 10) {
    let time = (Double(tick) + 0.5) / 10, real = turns.filter { $0.start <= time && time < $0.end }
    guard real.count == 1 else { continue }
    total += 1
    let found = result.segments.first { Double($0.startTimeSeconds) <= time && time < Double($0.endTimeSeconds) }?.speakerId ?? "nadie"
    counts[found, default: [:]][real[0].who, default: 0] += 1
}
print("PERSONAS", Set(result.segments.map(\.speakerId)).count, "acierto", Double(counts.filter { $0.key != "nadie" }.values.reduce(0) { $0 + $1.values.max()! }) / Double(total), counts)
