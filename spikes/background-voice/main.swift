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

// Teclas de verdad (ESC-50) sobre un ruido de sala muy bajo.
for (index, name) in ["real", "monica", "jorge"].enumerated() {
    let pause = [Float](repeating: 0, count: 96_000)
    let dry = scaled(Array(([Float](repeating: 0, count: 24_000) + (try read(name + "-seca.wav")) + pause).prefix(528_000)), to: -24)
    let voice = room(dry, time: [0.3, 0.35, 0.5][index], below: [12, 9, 7][index])
    let keys = try read("teclas\(index).wav")
    var last: Float = 0
    let air = scaled(dry.map { _ in last = 0.95 * last + Float.random(in: -1...1); return last }, to: -62)
    let sounds = vDSP.add(air, scaled((0..<dry.count).map { keys[$0 % keys.count] }, to: [-42, -38, -46][index]))
    let mix = vDSP.add(voice, sounds), first = try isolate(mix)
    print(name, "mezcla", level(mix), "voz", level(first), "fondo", level(vDSP.subtract(mix, first)), "fondo real", level(sounds))
    for (x, part) in [(voice, "voz"), (sounds, "aire"), (first, "aislada")] { try dump(x, "\(name)-\(part)") }
}
