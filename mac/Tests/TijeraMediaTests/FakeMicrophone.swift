import AVFoundation
import Synchronization
import TijeraMedia

/// Un micrófono que entrega de golpe lo que se le diga, como si hubiera empezado en `start`.
final class FakeMicrophone: Microphone {
    let samples: [Float], rate: Double, start: @Sendable () -> Double, error: MediaError?, isUnplugged: Bool
    /// Vuelve a empezar en ese instante, como unos auriculares Bluetooth al abrirse.
    let restart: Double?
    private let running = Mutex(false)
    var isRunning: Bool { running.withLock { $0 } }

    init(_ samples: [Float], rate: Double = 48_000, error: MediaError? = nil, isUnplugged: Bool = false, restart: Double? = nil, start: @escaping @Sendable () -> Double = { 100 }) {
        (self.samples, self.rate, self.error, self.isUnplugged, self.restart, self.start) = (samples, rate, error, isUnplugged, restart, start)
    }

    func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void, onInterrupted: @escaping @Sendable (Double?) -> Void) throws {
        if let error { throw error }
        running.withLock { $0 = true }
        if let restart {
            deliver(rate: 44_100, from: start(), to: receive)
            onInterrupted(restart)
        }
        deliver(rate: rate, from: restart ?? start(), to: receive)
        if isUnplugged { onInterrupted(nil) }
    }

    private func deliver(rate: Double, from begin: Double, to receive: (AVAudioPCMBuffer, Double) -> Void) {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        for first in stride(from: 0, to: samples.count, by: 1_000) {
            let part = Array(samples[first..<min(first + 1_000, samples.count)])
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000)!
            buffer.frameLength = AVAudioFrameCount(part.count)
            // Solo suena el segundo canal, como en algunos micrófonos externos.
            memset(buffer.floatChannelData![0], 0, part.count * 4)
            buffer.floatChannelData![1].update(from: part, count: part.count)
            receive(buffer, begin + Double(first) / rate)
        }
    }

    func stop() { running.withLock { $0 = false } }
}
