// Prueba desechable: no es código de producto.
import AVFoundation
import AudioToolbox

let sr = 48_000.0
let out = URL(fileURLWithPath: CommandLine.arguments[1])

func read(_ name: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: out.appendingPathComponent(name))
    let src = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: src)
    return Array(UnsafeBufferPointer(start: src.floatChannelData![0], count: Int(src.frameLength)))
}
func write(_ x: [Float], _ name: String) throws {
    let f = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
    let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(x.count))!
    b.frameLength = AVAudioFrameCount(x.count)
    x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
    try AVAudioFile(forWriting: out.appendingPathComponent(name), settings: f.settings).write(from: b)
}
func db(_ x: ArraySlice<Float>) -> Double {
    10 * log10(x.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(x.count, 1)) + 1e-12)
}

let desc = AudioComponentDescription(componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
    componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
print("disponible:", !AVAudioUnitComponentManager.shared().components(matching: desc).isEmpty)

func isolate(_ x: [Float]) throws -> (voice: [Float], latency: Int, seconds: Double) {
    let f = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!
    let engine = AVAudioEngine(), player = AVAudioPlayerNode(), fx = AVAudioUnitEffect(audioComponentDescription: desc)
    engine.attach(player); engine.attach(fx)
    engine.connect(player, to: fx, format: f); engine.connect(fx, to: engine.mainMixerNode, format: f)
    try engine.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 4096)
    let st = AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0,
        AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice), 0)
    let st2 = AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
    try engine.start()
    let latency = Int((fx.auAudioUnit.latency * sr).rounded())
    print("parámetros:", st, st2, "retardo declarado:", latency, "muestras")
    let input = x + [Float](repeating: 0, count: latency)
    let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(input.count))!
    b.frameLength = b.frameCapacity
    input.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: input.count) }
    player.scheduleBuffer(b); player.play()
    var y: [Float] = []; let r = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
    let t = Date()
    while y.count < input.count {
        let s = try engine.renderOffline(AVAudioFrameCount(min(4096, input.count - y.count)), to: r)
        guard s == .success else { print("render:", s.rawValue); break }
        y += UnsafeBufferPointer(start: r.floatChannelData![0], count: Int(r.frameLength))
    }
    engine.stop()
    return (Array(y.dropFirst(latency).prefix(x.count)), latency, Date().timeIntervalSince(t))
}
func lag(_ a: [Float], _ b: [Float]) -> Int { // retardo de b respecto a a, por correlación
    let from = Int(sr * 0.3), n = 24_000; var best = (-1.0, 0)
    for l in -600...600 { var s = 0.0; var i = 0
        while i < n { s += Double(a[from + i] * b[from + i + l]); i += 2 }
        if s > best.0 { best = (s, l) } }
    return best.1
}

// frase, 1 s de pausa, frase, 1 s de pausa, frase
var clean: [Float] = [], pauses: [Range<Int>] = []
for i in 1...3 {
    clean += try read("frase\(i).wav")
    if i < 3 { pauses.append(clean.count + 9_600 ..< clean.count + 43_200); clean += [Float](repeating: 0, count: Int(sr)) }
}
let voiceDB = db(clean[...])
func scaled(_ x: [Float], to level: Double) -> [Float] { let g = Float(pow(10, (level - db(x[...])) / 20)); return x.map { $0 * g } }
var babble = [Float](repeating: 0, count: clean.count)
for n in ["fondo1.wav", "fondo2.wav", "fondo3.wav"] { let v = try read(n); for i in babble.indices { babble[i] += v[i % v.count] } }
var noise = [Float](), last: Float = 0
for _ in clean { last = 0.9 * last + Float.random(in: -1...1); noise.append(last) }

for (name, bg) in [("ruido", scaled(noise, to: voiceDB - 15)), ("murmullos", scaled(babble, to: voiceDB - 15))] {
    let mix = zip(clean, bg).map { $0 + $1 }
    let (voice, _, secs) = try isolate(mix)
    let back = zip(mix, voice).map { $0 - $1 }
    let drop = pauses.map { db(mix[$0]) - db(voice[$0]) }
    let err = zip(mix, zip(voice, back)).map { $0 - ($1.0 + $1.1) }
    let speech = Int(sr * 0.2)..<Int(sr * 1.2)
    print("== \(name): bajada en pausas \(drop.map { String(format: "%.1f", $0) }) dB; desfase real \(lag(clean, voice)); voz conservada \(String(format: "%.1f", db(voice[speech]) - db(clean[speech]))) dB; error de reconstrucción \(String(format: "%.0f", db(err[...]))) dB; \(String(format: "%.0f", Double(mix.count) / sr / secs))x tiempo real")
    try write(mix, "\(name)-original.wav"); try write(voice, "\(name)-voz.wav"); try write(back, "\(name)-fondo.wav")
}

// Dos pistas sincronizadas con el volumen cambiado en marcha
let comp = AVMutableComposition(); var ids: [CMPersistentTrackID] = []
for n in ["murmullos-voz.wav", "murmullos-fondo.wav"] {
    let a = AVURLAsset(url: out.appendingPathComponent(n)); let t = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
    try t.insertTimeRange(CMTimeRange(start: .zero, duration: try await a.load(.duration)), of: try await a.loadTracks(withMediaType: .audio)[0], at: .zero); ids.append(t.trackID)
}
func mix(_ v: Float) -> AVAudioMix { let m = AVMutableAudioMix(); let p = AVMutableAudioMixInputParameters(); p.trackID = ids[1]; p.setVolume(v, at: .zero); m.inputParameters = [p]; return m }
let item = AVPlayerItem(asset: comp); item.audioMix = mix(1)
let player = AVPlayer(playerItem: item); player.play()
try await Task.sleep(for: .seconds(2)); let t1 = player.currentTime().seconds
item.audioMix = mix(0)
try await Task.sleep(for: .seconds(2)); let t2 = player.currentTime().seconds
print("== reproducción: \(t1) s, tras cambiar volumen \(t2) s, estado \(item.status.rawValue), velocidad \(player.rate)")
