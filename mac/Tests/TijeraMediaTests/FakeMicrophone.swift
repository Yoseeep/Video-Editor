import AVFoundation
import Synchronization
import TijeraMedia

/// Un micrófono que entrega de golpe lo que se le diga, como si hubiera empezado en `start`.
final class FakeMicrophone: Microphone {
    let samples: [Float], rate: Double, start: @Sendable () -> Double, error: MediaError?, isUnplugged: Bool
    private let running = Mutex(false)
    var isRunning: Bool { running.withLock { $0 } }

    init(_ samples: [Float], rate: Double = 48_000, error: MediaError? = nil, isUnplugged: Bool = false, start: @escaping @Sendable () -> Double = { 100 }) {
        (self.samples, self.rate, self.error, self.isUnplugged, self.start) = (samples, rate, error, isUnplugged, start)
    }

    func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void, onLost: @escaping @Sendable () -> Void) throws {
        if let error { throw error }
        running.withLock { $0 = true }
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!, begin = start()
        for first in stride(from: 0, to: samples.count, by: 1_000) {
            let part = Array(samples[first..<min(first + 1_000, samples.count)])
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000)!
            buffer.frameLength = AVAudioFrameCount(part.count)
            // Solo suena el segundo canal, como en algunos micrófonos externos.
            memset(buffer.floatChannelData![0], 0, part.count * 4)
            buffer.floatChannelData![1].update(from: part, count: part.count)
            receive(buffer, begin + Double(first) / rate)
        }
        if isUnplugged { onLost() }
    }

    func stop() { running.withLock { $0 = false } }
}
