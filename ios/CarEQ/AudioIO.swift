import AVFoundation
import EQCore
import RoomEQ

/// Avspilling av sweep (Bluetooth til bilen) og opptak fra UMIK-1 (USB-C).
final class AudioIO {
    enum Mode: String, CaseIterable, Identifiable, Codable {
        case phoneBluetooth = "Spill fra telefonen (Bluetooth)"
        case carUSB = "Spill fil fra USB/bibliotek"
        var id: String { rawValue }
    }

    /// En tilgjengelig mikrofon (innebygd, USB, headset …).
    struct Mic: Identifiable, Hashable {
        var id: String          // AVAudioSessionPortDescription.uid
        var name: String
        var isUSB: Bool
        var isBuiltIn: Bool
    }

    enum AudioError: LocalizedError {
        case noMic, tooQuiet(Double), clipped, noData
        var errorDescription: String? {
            switch self {
            case .noMic: return "Fant ingen mikrofon."
            case .tooQuiet(let p): return String(format: "Opptaket er for svakt (topp %.0f dBFS). Skru opp volumet i bilen.", 20 * log10(max(p, 1e-9)))
            case .clipped: return "Opptaket er overstyrt. Skru ned volumet i bilen."
            case .noData: return "Fikk ingen lyd fra mikrofonen."
            }
        }
    }

    private final class Collector {
        private let lock = NSLock()
        private var samples: [Float] = []
        func append(_ p: UnsafePointer<Float>, _ n: Int) {
            lock.lock(); samples.append(contentsOf: UnsafeBufferPointer(start: p, count: n)); lock.unlock()
        }
        func take() -> [Float] { lock.lock(); defer { lock.unlock() }; return samples }
    }

    private static func mic(_ p: AVAudioSessionPortDescription) -> Mic {
        Mic(id: p.uid, name: p.portName, isUSB: p.portType == .usbAudio, isBuiltIn: p.portType == .builtInMic)
    }

    /// Mikrofonene som er tilgjengelige nå. Den innebygde er alltid med; eksterne kommer når de kobles til.
    /// Bluetooth-mikrofoner (HFP) tas ikke med: de har dårlig lydkvalitet og ville byttet bort A2DP-avspillingen.
    static func availableMics() -> [Mic] {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetoothA2DP])
        let inputs = session.availableInputs ?? []
        return inputs.filter { $0.portType != .bluetoothHFP }.map(mic)
    }

    /// Velger inngang: den brukeren har valgt hvis den finnes, ellers USB, så annen ekstern, så innebygd.
    private static func pickInput(_ inputs: [AVAudioSessionPortDescription], preferred: String?) -> AVAudioSessionPortDescription? {
        let usable = inputs.filter { $0.portType != .bluetoothHFP }
        if let id = preferred, let p = usable.first(where: { $0.uid == id }) { return p }
        return usable.first(where: { $0.portType == .usbAudio })
            ?? usable.first(where: { $0.portType != .builtInMic })
            ?? usable.first
    }

    /// Tar opp én måling. I Bluetooth-modus spilles sweepen samtidig.
    /// I USB-modus må brukeren starte sporet i bilen innen få sekunder.
    /// Returnerer opptaket og mikrofonen som ble brukt.
    /// Setter opp lydøkten for måling og velger mikrofon. Returnerer mikrofonen som brukes.
    static func prepareSession(mode: Mode, preferredMic: String?) throws -> Mic {
        let session = AVAudioSession.sharedInstance()
        if mode == .phoneBluetooth {
            // .allowBluetoothA2DP gir høykvalitets avspilling; mikrofonen er USB/innebygd, ikke bilens HFP.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetoothA2DP])
        } else {
            try session.setCategory(.record, mode: .measurement)
        }
        try session.setPreferredSampleRate(EQConst.fs)
        try session.setActive(true)
        guard let port = pickInput(session.availableInputs ?? [], preferred: preferredMic) else {
            throw AudioError.noMic
        }
        try session.setPreferredInput(port)
        return mic(port)
    }

    /// Stereobuffer med sweepen, klar for avspilling.
    static func sweepBuffer(_ channel: Sweep.Channel) -> AVAudioPCMBuffer {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: EQConst.fs, channels: 2)!
        let (l, r) = Sweep.playback(channel)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(l.count))!
        b.frameLength = AVAudioFrameCount(l.count)
        l.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: l.count) }
        r.withUnsafeBufferPointer { b.floatChannelData![1].update(from: $0.baseAddress!, count: r.count) }
        return b
    }

    func measure(mode: Mode, channel: Sweep.Channel, recordSeconds: Double, preferredMic: String?) async throws -> ([Double], Mic) {
        let session = AVAudioSession.sharedInstance()
        let used = try Self.prepareSession(mode: mode, preferredMic: preferredMic)

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        let collector = Collector()
        input.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { buf, _ in
            if let ch = buf.floatChannelData { collector.append(ch[0], Int(buf.frameLength)) }
        }

        var player: AVAudioPlayerNode?
        var pbuf: AVAudioPCMBuffer?
        if mode == .phoneBluetooth {
            let b = Self.sweepBuffer(channel)
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: b.format)
            player = p; pbuf = b
        }
        // I USB-modus røres ikke mainMixerNode: en motor med bare inngang kan starte
        // i .record-kategorien, mens en tilkoblet utgang kan få start() til å feile.

        engine.prepare()
        try engine.start()
        if let p = player, let b = pbuf {
            p.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)  // synkron variant (uten completion er den async i nyere SDK)
            p.play()
        }
        func finish() {
            player?.stop()
            input.removeTap(onBus: 0)
            engine.stop()
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
        }
        do {
            // Avbrytes oppgaven (knappen «Avbryt»), kaster sleep CancellationError og opptaket forkastes.
            try await Task.sleep(nanoseconds: UInt64(recordSeconds * 1_000_000_000))
        } catch {
            finish()
            throw error
        }
        finish()

        var x = collector.take()
        guard !x.isEmpty else { throw AudioError.noData }
        if inFormat.sampleRate != EQConst.fs {
            x = try resample(x, from: inFormat.sampleRate, to: EQConst.fs)
        }
        let peak = Double(x.map { abs($0) }.max() ?? 0)
        if peak > 0.98 { throw AudioError.clipped }
        if peak < 0.003 { throw AudioError.tooQuiet(peak) }
        return (x.map(Double.init), used)
    }

    private func resample(_ x: [Float], from: Double, to: Double) throws -> [Float] {
        let inF = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: from, channels: 1, interleaved: false)!
        let outF = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: to, channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: inF, to: outF) else { throw AudioError.noData }
        conv.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        let inBuf = AVAudioPCMBuffer(pcmFormat: inF, frameCapacity: AVAudioFrameCount(x.count))!
        inBuf.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { inBuf.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        let cap = AVAudioFrameCount(Double(x.count) * to / from) + 4096
        let outBuf = AVAudioPCMBuffer(pcmFormat: outF, frameCapacity: cap)!
        var fed = false
        var err: NSError?
        conv.convert(to: outBuf, error: &err) { _, status in
            if fed { status.pointee = .endOfStream; return nil }
            fed = true; status.pointee = .haveData; return inBuf
        }
        if let e = err { throw e }
        return Array(UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
    }
}

/// Nivåmåler: viser hvor kraftig mikrofonen tar opp, mens sweepen eventuelt spilles i loop.
/// Brukes før måling for å stille volumet slik at opptaket verken blir for svakt eller overstyrt.
final class LevelMonitor {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    /// Kalles på hovedtråden med (rms, topp) i dBFS for hver buffer.
    var onLevel: (@MainActor (Double, Double) -> Void)?

    /// Starter målingen. playSweep spiller sweepen i loop (bare med avspilling fra telefonen).
    func start(mode: AudioIO.Mode, preferredMic: String?, playSweep: Bool) throws -> AudioIO.Mic {
        stop()
        let used = try AudioIO.prepareSession(mode: mode, preferredMic: preferredMic)
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let fmt = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: fmt) { [weak self] buf, _ in
            guard let ch = buf.floatChannelData else { return }
            let n = Int(buf.frameLength)
            guard n > 0 else { return }
            var peak: Float = 0
            var sum: Float = 0
            for i in 0..<n {
                let v = ch[0][i]
                peak = max(peak, abs(v))
                sum += v * v
            }
            let rms = Double((sum / Float(n)).squareRoot())
            let rmsDB = 20 * log10(max(rms, 1e-6))
            let peakDB = 20 * log10(max(Double(peak), 1e-6))
            Task { @MainActor in self?.onLevel?(rmsDB, peakDB) }
        }
        if playSweep && mode == .phoneBluetooth {
            let b = AudioIO.sweepBuffer(.both)
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: b.format)
            player = p
            engine.prepare()
            try engine.start()
            p.scheduleBuffer(b, at: nil, options: [.loops], completionHandler: nil)
            p.play()
        } else {
            engine.prepare()
            try engine.start()
        }
        self.engine = engine
        return used
    }

    func stop() {
        player?.stop()
        player = nil
        if let e = engine {
            e.inputNode.removeTap(onBus: 0)
            e.stop()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        engine = nil
    }

    deinit { stop() }
}
