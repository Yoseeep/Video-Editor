// Prueba desechable: no es código de producto.
import AVFoundation
import AudioToolbox

let sr = 48_000.0, out = URL(fileURLWithPath: CommandLine.arguments[1])
func read(_ name: String) throws -> [[Float]] {
    let file = try AVAudioFile(forReading: out.appendingPathComponent(name))
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: b)
    return (0..<Int(b.format.channelCount)).map { Array(UnsafeBufferPointer(start: b.floatChannelData![$0], count: Int(b.frameLength))) }
}
func db(_ x: ArraySlice<Float>) -> Double { 10 * log10(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(x.count, 1)) + 1e-12) }
func lag(_ a: [Float], _ b: [Float], from: Int) -> Int {
    var best = (-1.0, 0)
    for l in -3000...3000 { var s = 0.0; for i in stride(from: 0, to: 24_000, by: 3) { s += Double(a[from + i] * b[from + i + l]) }; if s > best.0 { best = (s, l) } }
    return best.1
}
func f1(_ x: Double) -> String { String(format: "%.1f", x) }
func memory() -> Int { var u = rusage(); getrusage(RUSAGE_SELF, &u); return u.ru_maxrss / 1_048_576 }

/// Lee por trozos, separa y escribe voz y fondo en AAC sin cargar el archivo entero.
func separate(_ input: String, _ channels: AVAudioChannelCount) throws -> Double {
    let file = try AVAudioFile(forReading: out.appendingPathComponent(input)), again = try AVAudioFile(forReading: out.appendingPathComponent(input))
    let f = AVAudioFormat(standardFormatWithSampleRate: sr, channels: channels)!
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    let fx = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    engine.attach(player); engine.attach(fx)
    engine.connect(player, to: fx, format: f); engine.connect(fx, to: engine.mainMixerNode, format: f)
    try engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)
    AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice), 0)
    AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
    try engine.start()
    let latency = Int((fx.auAudioUnit.latency * sr).rounded())
    print("canales \(channels), formato del efecto \(fx.outputFormat(forBus: 0).channelCount), retardo \(latency)")
    player.scheduleFile(file, at: nil); player.play()
    let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sr, AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 96_000 * Int(channels)]
    var voice: AVAudioFile? = try AVAudioFile(forWriting: out.appendingPathComponent("voz-\(input).m4a"), settings: aac)
    var back: AVAudioFile? = try AVAudioFile(forWriting: out.appendingPathComponent("fondo-\(input).m4a"), settings: aac)
    let r = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!, o = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 4096)!
    let t = Date(); var skip = latency, left = Int(file.length)
    while left > 0 {
        let want = skip > 0 ? min(4096, skip) : min(4096, left)
        guard try engine.renderOffline(AVAudioFrameCount(want), to: r) == .success else { print("render mal"); break }
        if skip > 0 { skip -= want; continue }
        try voice!.write(from: r)
        try again.read(into: o, frameCount: AVAudioFrameCount(want))
        for c in 0..<Int(channels) { for i in 0..<want { o.floatChannelData![c][i] -= r.floatChannelData![c][i] } }
        try back!.write(from: o); left -= want
    }
    engine.stop(); voice = nil; back = nil
    return Double(file.length) / sr / Date().timeIntervalSince(t)
}
func write(_ x: [[Float]], _ name: String, times: Int = 1) throws {
    let f = AVAudioFormat(standardFormatWithSampleRate: sr, channels: AVAudioChannelCount(x.count))!
    let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(x[0].count))!; b.frameLength = b.frameCapacity
    for (c, v) in x.enumerated() { for i in v.indices { b.floatChannelData![c][i] = v[i] } }
    let file = try AVAudioFile(forWriting: out.appendingPathComponent(name), settings: f.settings)
    for _ in 0..<times { try file.write(from: b) }
}

let first = try read("frase.wav")[0], second = try read("otra.wav")[0], gap = [Float](repeating: 0, count: Int(sr) * 2)
let clean = first + gap + second + gap
let pause = first.count + 24_000 ..< first.count + 90_000, level = db(first[...])
func noise(_ below: Double) -> [Float] {
    var last: Float = 0; let n = clean.map { _ in last = 0.9 * last + Float.random(in: -1...1); return last }
    let g = Float(pow(10, (level - below - db(n[...])) / 20)); return n.map { $0 * g }
}
let a = noise(12), b = noise(18)
try write([zip(clean, a).map(+), zip(clean, b).map { $0 * 0.5 + $1 }], "estereo.wav")
print("== estéreo:", f1(try separate("estereo.wav", 2)), "x")
let mix = try read("estereo.wav"), voice = try read("voz-estereo.wav.m4a"), back = try read("fondo-estereo.wav.m4a")
print("muestras", mix[0].count, voice[0].count, back[0].count)
for c in 0..<2 {
    let sum = zip(voice[c], back[c]).map(+)
    let error = zip(mix[c], sum).map(-)
    print("canal \(c): pausa \(f1(db(mix[c][pause]) - db(voice[c][pause]))) dB menos; desfase \(lag(clean, voice[c], from: 24_000)); voz \(f1(db(voice[c][24_000..<120_000]) - db(clean[24_000..<120_000]))) dB; error de la suma \(f1(db(error[...]) - db(mix[c][...]))) dB")
}
let times = Int(1800 * sr) / clean.count
try write([zip(clean, a).map(+), zip(clean, b).map { $0 * 0.5 + $1 }], "largo.wav", times: times)
let before = memory()
print("== 30 minutos:", f1(try separate("largo.wav", 2)), "x; memoria", before, "->", memory(), "MB")
for n in ["voz-largo.wav.m4a", "fondo-largo.wav.m4a"] { print(n, (try FileManager.default.attributesOfItem(atPath: out.appendingPathComponent(n).path)[.size] as! Int) / 1_000_000, "MB") }
let far = try AVAudioFile(forReading: out.appendingPathComponent("voz-largo.wav.m4a")); far.framePosition = AVAudioFramePosition((times - 1) * clean.count)
let tail = AVAudioPCMBuffer(pcmFormat: far.processingFormat, frameCapacity: 200_000)!; try far.read(into: tail, frameCount: 200_000)
print("desfase al final:", lag(clean, Array(UnsafeBufferPointer(start: tail.floatChannelData![0], count: 200_000)), from: 24_000))

// Volumen por encima de 1 y tramo borrado, como en la vista previa y la exportación.
let asset = AVURLAsset(url: out.appendingPathComponent("voz-estereo.wav.m4a")), comp = AVMutableComposition()
let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!, source = try await asset.loadTracks(withMediaType: .audio)[0]
try track.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: source, at: .zero)
func t(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 48_000) }
for volume in [Float(1), 2, 0.5] {
    let p = AVMutableAudioMixInputParameters(track: track); p.setVolume(volume, at: .zero); p.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0, timeRange: CMTimeRange(start: t(1), duration: t(0.005)))
    p.setVolumeRamp(fromStartVolume: 0, toEndVolume: volume, timeRange: CMTimeRange(start: t(1.5), duration: t(0.005)))
    let m = AVMutableAudioMix(); m.inputParameters = [p]
    let reader = try AVAssetReader(asset: comp), o = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    o.audioMix = m; reader.add(o); reader.startReading(); var x: [Float] = []
    while let s = o.copyNextSampleBuffer(), let block = s.dataBuffer { x += try block.dataBytes().withUnsafeBytes { Array($0.bindMemory(to: Float.self)) } }
    print("volumen \(volume): suena \(f1(db(x[24_000..<47_000]))) dB; borrado \(f1(db(x[50_000..<70_000]))) dB; después \(f1(db(x[74_000..<120_000]))) dB")
}
