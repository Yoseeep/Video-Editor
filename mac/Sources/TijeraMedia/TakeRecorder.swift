import AVFoundation
import Synchronization
import TijeraCore

/// De dónde sale el sonido de una toma. En las pruebas se cambia por uno simulado.
public protocol Microphone: Sendable {
    /// Entrega el sonido con el instante, en segundos del reloj del Mac, en que empezó cada trozo.
    ///
    /// `onInterrupted` avisa de que el micrófono se ha parado: con el instante en que vuelve a empezar, o con `nil` si se ha perdido.
    func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void, onInterrupted: @escaping @Sendable (Double?) -> Void) throws
    func stop()
}

/// El micrófono elegido en los ajustes del Mac.
public final class SystemMicrophone: Microphone {
    // Todo lo del motor pasa por esta cola.
    private let queue = DispatchQueue(label: "tijera.microfono")
    private nonisolated(unsafe) let engine = AVAudioEngine()
    private nonisolated(unsafe) var observer: (any NSObjectProtocol)?
    private nonisolated(unsafe) var restarts = 0

    public init() {}

    /// Pide permiso la primera vez. Después responde lo que se decidió.
    public static func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    public func start(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void, onInterrupted: @escaping @Sendable (Double?) -> Void) throws {
        try queue.sync {
            restarts = 0
            // macOS para el motor si cambia el micrófono. Unos auriculares Bluetooth lo hacen siempre, al pasar a modo llamada.
            observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
                self?.queue.async { self?.restart(receive, onInterrupted: onInterrupted) }
            }
            do {
                try open(receive)
            } catch {
                close()
                throw error
            }
        }
    }

    public func stop() {
        queue.sync { close() }
    }

    private func restart(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void, onInterrupted: @Sendable (Double?) -> Void) {
        guard observer != nil, !engine.isRunning else { return }
        restarts += 1
        engine.inputNode.removeTap(onBus: 0)
        onInterrupted(TakeRecorder.now)
        do {
            guard restarts < 10 else { throw MediaError.noMicrophone }
            try open(receive)
        } catch {
            close()
            onInterrupted(nil)
        }
    }

    private func open(_ receive: @escaping @Sendable (AVAudioPCMBuffer, Double) -> Void) throws {
        guard AVCaptureDevice.default(for: .audio) != nil else { throw MediaError.noMicrophone }
        let input = engine.inputNode, format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw MediaError.noMicrophone }
        // Lo que tarda el sonido en llegar desde el micrófono: con Bluetooth se nota.
        let delay = input.presentationLatency
        // Sin formato, usa el que tenga el micrófono en ese momento.
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, time in
            receive(buffer, AVAudioTime.seconds(forHostTime: time.hostTime) - delay)
        }
        do {
            try engine.start()
        } catch {
            throw MediaError.recordingFailed(error.localizedDescription)
        }
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Graba una toma y la guarda ya colocada: su principio es el instante en que el vídeo echó a andar.
///
/// Hasta que termina solo está en memoria, así que cerrar la app a mitad no deja nada.
public final class TakeRecorder: Sendable {
    private struct State {
        /// Una lista por canal.
        var channels: [[Float]] = []
        var rate = 0.0
        /// Instante de la primera muestra.
        var start = 0.0
        /// La última vez que el micrófono se paró y volvió a empezar.
        var restarted = -Double.infinity
        var isLost = false
    }

    private static let sampleRate = 48_000.0
    private let microphone: any Microphone
    private let state = Mutex(State())

    public init(microphone: any Microphone = SystemMicrophone()) {
        self.microphone = microphone
    }

    /// El reloj con el que se marcan los instantes, en segundos.
    public static var now: Double { AVAudioTime.seconds(forHostTime: mach_absolute_time()) }

    /// El micrófono se ha desconectado o, desde `mark`, ha dejado un hueco en la toma.
    public func isLost(since mark: Double = .infinity) -> Bool {
        state.withLock { $0.isLost || $0.restarted > mark }
    }

    public func start() throws {
        state.withLock { $0 = State() }
        try microphone.start({ [weak self] in self?.add($0, at: $1) }, onInterrupted: { [weak self] time in
            self?.state.withLock { state in
                // Lo de antes puede venir de otro micrófono y a otra velocidad.
                if let time { state = State(restarted: time) } else { state.isLost = true }
            }
        })
    }

    public func cancel() {
        microphone.stop()
        state.withLock { $0 = State() }
    }

    /// Descarta lo anterior a `mark` y guarda el resto. Devuelve lo que dura.
    public func finish(from mark: Double, to file: URL) throws -> Double {
        microphone.stop()
        let take = state.withLock { state in defer { state = State() }; return state }
        guard !take.isLost, take.restarted <= mark else { throw MediaError.noMicrophone }
        // Si el micrófono tardó en arrancar, se rellena con silencio para no adelantar la voz.
        let skipped = Int(((mark - take.start) * take.rate).rounded())
        let channels = take.channels.map { skipped >= 0 ? Array($0.dropFirst(skipped)) : [Float](repeating: 0, count: -skipped) + $0 }
        // Muchos micrófonos dan dos canales iguales, y otros solo usan uno: se queda el que más suena en toda la toma.
        let samples = channels.map { (samples: $0, energy: $0.reduce(0.0) { $0 + Double($1 * $1) }) }.max { $0.energy < $1.energy }?.samples ?? []
        guard take.rate > 0, Double(samples.count) / take.rate > 0.1 else { throw MediaError.recordingFailed("") }
        do {
            try write(samples, rate: take.rate, to: file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw MediaError.recordingFailed(error.localizedDescription)
        }
        return Double(samples.count) / take.rate
    }

    private func add(_ buffer: AVAudioPCMBuffer, at time: Double) {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength), stride = buffer.stride
        let new = (0..<Int(buffer.format.channelCount)).map { channel in (0..<count).map { data[channel][$0 * stride] } }
        state.withLock { state in
            if state.channels.isEmpty {
                (state.start, state.rate) = (time, buffer.format.sampleRate)
                state.channels = Array(repeating: [], count: new.count)
            }
            for index in state.channels.indices where index < new.count { state.channels[index] += new[index] }
        }
    }

    private func write(_ samples: [Float], rate: Double, to file: URL) throws {
        guard let source = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let target = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1),
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(samples.count)),
              let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount((Double(samples.count) * Self.sampleRate / rate).rounded(.up)) + 64),
              let converter = AVAudioConverter(from: source, to: target) else { throw MediaError.recordingFailed("") }
        input.frameLength = AVAudioFrameCount(samples.count)
        input.floatChannelData![0].update(from: samples, count: samples.count)
        nonisolated(unsafe) var isSent = false
        nonisolated(unsafe) let whole = input
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            status.pointee = isSent ? .endOfStream : .haveData
            defer { isSent = true }
            return isSent ? nil : whole
        }
        if let failure { throw failure }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let written = try AVAudioFile(forWriting: file, settings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.sampleRate, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
        try written.write(from: output)
        written.close()
    }
}

/// Cuánto hay que subir o bajar una toma para que suene como la voz de alrededor.
public func matchingGain(take: Float, voice: Float) -> Double {
    Double(pow(10, min(max(voice - take, -12), 12) / 20))
}
