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

    enum AudioError: LocalizedError {
        case noUSBMic, tooQuiet(Double), clipped, noData
        var errorDescription: String? {
            switch self {
            case .noUSBMic: return "Fant ingen USB-mikrofon. Koble UMIK-1 til USB-C-porten."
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

    /// Tar opp én måling. I Bluetooth-modus spilles sweepen samtidig.
    /// I USB-modus må brukeren starte sporet i bilen innen få sekunder.
    func measure(mode: Mode, channel: Sweep.Channel, recordSeconds: Double) async throws -> [Double] {
        let session = AVAudioSession.sharedInstance()
        if mode == .phoneBluetooth {
            // .allowBluetoothA2DP gir høykvalitets avspilling; mikrofonen er USB, ikke bilens HFP.
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetoothA2DP])
        } else {
            try session.setCategory(.record, mode: .measurement)
        }
        try session.setPreferredSampleRate(EQConst.fs)
        try session.setActive(true)
        guard let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) else {
            throw AudioError.noUSBMic
        }
        try session.setPreferredInput(usb)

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
            let fmt = AVAudioFormat(standardFormatWithSampleRate: EQConst.fs, channels: 2)!
            let (l, r) = Sweep.playback(channel)
            let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(l.count))!
            b.frameLength = AVAudioFrameCount(l.count)
            l.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: l.count) }
            r.withUnsafeBufferPointer { b.floatChannelData![1].update(from: $0.baseAddress!, count: r.count) }
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: fmt)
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
        try await Task.sleep(nanoseconds: UInt64(recordSeconds * 1_000_000_000))
        player?.stop()
        input.removeTap(onBus: 0)
        engine.stop()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)

        var x = collector.take()
        guard !x.isEmpty else { throw AudioError.noData }
        if inFormat.sampleRate != EQConst.fs {
            x = try resample(x, from: inFormat.sampleRate, to: EQConst.fs)
        }
        let peak = Double(x.map { abs($0) }.max() ?? 0)
        if peak > 0.98 { throw AudioError.clipped }
        if peak < 0.003 { throw AudioError.tooQuiet(peak) }
        return x.map(Double.init)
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
