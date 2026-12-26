// Prueba desechable: no es código de producto. Saca lo que hace el aislador con voces reales y sintéticas, para estudiar cuánta voz queda en el fondo.
import AVFoundation
import Accelerate
import AudioToolbox

let sr = 48_000.0, out = URL(fileURLWithPath: CommandLine.arguments[1])
let format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
func read(_ name: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: out.appendingPathComponent(name))
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: b)
    return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
}
func level(_ x: [Float]) -> Float { 10 * log10(vDSP.meanSquare(x) + 1e-12) }
func scaled(_ x: [Float], to db: Float) -> [Float] { vDSP.multiply(pow(10, (db - level(x)) / 20), x) }
func buffer(_ x: ArraySlice<Float>) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count))!
    b.frameLength = b.frameCapacity
    for (i, v) in x.enumerated() { b.floatChannelData![0][i] = v }
    return b
}
func isolate(_ x: [Float], _ kind: Int = kAUSoundIsolationSoundType_HighQualityVoice) throws -> [Float] {
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    let fx = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    engine.attach(player); engine.attach(fx)
    engine.connect(player, to: fx, format: format); engine.connect(fx, to: engine.mainMixerNode, format: format)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, AudioUnitParameterValue(kind), 0)
    AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
    try engine.start()
    let latency = Int((fx.auAudioUnit.latency * sr).rounded())
    player.scheduleBuffer(buffer(x[...])); player.play()
    let r = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
    var result: [Float] = []
    while result.count < x.count + latency {
        guard try engine.renderOffline(4096, to: r) == .success else { break }
        result += UnsafeBufferPointer(start: r.floatChannelData![0], count: Int(r.frameLength))
    }
    return Array(result[latency..<latency + x.count])
}
func dump(_ x: [Float], _ name: String) throws {
    let url = out.appendingPathComponent(name + ".wav")
    try? FileManager.default.removeItem(at: url)
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
    try file.write(from: buffer(x[...]))
    file.close()
}
/// Una habitación: directo y una cola que cae 60 dB en `time` segundos, `below` dB por debajo.
func room(_ x: [Float], time: Double, below: Float) -> [Float] {
    let count = Int(time * sr)
    var tail = (0..<count).map { i in i < 400 ? 0 : Float.random(in: -1...1) * Float(pow(10, -3 * Double(i) / Double(count))) }
    tail = vDSP.multiply(pow(10, -below / 20) / sqrt(vDSP.sumOfSquares(tail)), tail)
    let padded = [Float](repeating: 0, count: count - 1) + x
    let wet = vDSP.convolve(padded, withKernel: Array(tail.reversed()))
    return vDSP.add(x, Array(wet.prefix(x.count)) + [Float](repeating: 0, count: max(0, x.count - wet.count)))
}

for name in ["real", "sintetica"] {
    let pause = [Float](repeating: 0, count: 72_000)
    let dry = scaled(Array(([Float](repeating: 0, count: 24_000) + (try read(name + "-seca.wav")) + pause).prefix(576_000)), to: -24)
    let voice = room(dry, time: 0.4, below: 6)
    var last: Float = 0
    var air = scaled(dry.map { _ in last = 0.95 * last + Float.random(in: -1...1); return last }, to: -52)
    // Un zumbido y golpes, que deben seguir en el fondo.
    for i in air.indices { air[i] += 0.002 * sin(2 * .pi * 120 * Float(i) / 48_000) }
    for start in stride(from: 40_000, to: air.count - 6_000, by: 60_000) {
        for i in 0..<5_000 { air[start + i] += 0.05 * exp(-Float(i) / 900) * (sin(Float(i) * 0.04) + Float.random(in: -0.5...0.5)) }
    }
    let mix = vDSP.add(voice, air), first = try isolate(mix), rest = vDSP.subtract(mix, first), second = try isolate(rest)
    let plain = try isolate(mix, kAUSoundIsolationSoundType_Voice)
    print(name, "mezcla", level(mix), "voz", level(first), "fondo", level(rest), "fondo real", level(air), "segunda pasada", level(second), "tipo Voice", level(vDSP.subtract(mix, plain)))
    for (x, part) in [(voice, "voz"), (air, "aire"), (first, "aislada"), (second, "segunda"), (plain, "simple")] { try dump(x, "\(name)-\(part)") }
}
