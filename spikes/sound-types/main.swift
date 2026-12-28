// Prueba desechable: aislar <mezcla> <voz>  |  bajar <voz> <gente> <salida>
import AVFoundation
import AudioToolbox

let sr = 48_000.0, format = AVAudioFormat(standardFormatWithSampleRate: sr, channels: 1)!, args = CommandLine.arguments
func read(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000)!
    var result: [Float] = []
    // Una sola lectura puede dar menos de lo que se pide.
    while file.framePosition < file.length {
        try file.read(into: b)
        result += UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))
    }
    return result
}
func buffer(_ x: [Float]) -> AVAudioPCMBuffer {
    let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count))!
    b.frameLength = b.frameCapacity
    x.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
    return b
}
func write(_ x: [Float], _ path: String) throws {
    let file = try AVAudioFile(forWriting: URL(fileURLWithPath: path), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sr,
        AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true])
    try file.write(from: buffer(x))
    file.close()
}
func isolate(_ x: [Float]) throws -> [Float] {
    let engine = AVAudioEngine(), player = AVAudioPlayerNode()
    let fx = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_AUSoundIsolation, componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
    engine.attach(player); engine.attach(fx)
    engine.connect(player, to: fx, format: format); engine.connect(fx, to: engine.mainMixerNode, format: format)
    try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
    AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_SoundToIsolate), kAudioUnitScope_Global, 0, AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice), 0)
    AudioUnitSetParameter(fx.audioUnit, AudioUnitParameterID(kAUSoundIsolationParam_WetDryMixPercent), kAudioUnitScope_Global, 0, 100, 0)
    try engine.start()
    let latency = Int((fx.auAudioUnit.latency * sr).rounded())
    player.scheduleBuffer(buffer(x)); player.play()
    let r = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 4096)!
    var result: [Float] = []
    while result.count < x.count + latency {
        guard try engine.renderOffline(4096, to: r) == .success else { break }
        result += UnsafeBufferPointer(start: r.floatChannelData![0], count: Int(r.frameLength))
    }
    return Array(result[latency..<latency + x.count])
}
if args[1] == "aislar" {
    try write(isolate(read(args[2])), args[3])
} else {
    var cleaner = BackgroundCleaner(channels: 1)
    try write(cleaner.process(voice: [read(args[2])], background: [read(args[3])])[0] + cleaner.finish()[0], args[4])
}
