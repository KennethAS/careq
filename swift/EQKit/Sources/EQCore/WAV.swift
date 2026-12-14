import Foundation

/// Enkel WAV-lesing/skriving (PCM 16/24/32-bit og 32-bit float). Ingen Apple-avhengigheter.
public enum WAV {
    public static func read(_ url: URL) throws -> (sampleRate: Double, mono: [Double]) {
        let d = try Data(contentsOf: url)
        func u32(_ o: Int) -> UInt32 { d.subdata(in: o..<o + 4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } }
        func u16(_ o: Int) -> UInt16 { d.subdata(in: o..<o + 2).withUnsafeBytes { $0.loadUnaligned(as: UInt16.self) } }
        guard d.count > 44, String(data: d[0..<4], encoding: .ascii) == "RIFF" else { throw err("Ikke en WAV-fil") }
        var off = 12
        var fmt = 1, ch = 1, rate = 48000.0, bits = 16
        var dataRange: Range<Int>?
        while off + 8 <= d.count {
            let id = String(data: d[off..<off + 4], encoding: .ascii) ?? ""
            let size = Int(u32(off + 4))
            if id == "fmt " {
                fmt = Int(u16(off + 8)); ch = Int(u16(off + 10))
                rate = Double(u32(off + 12)); bits = Int(u16(off + 22))
                if fmt == 0xFFFE { fmt = Int(u16(off + 32)) }  // WAVE_FORMAT_EXTENSIBLE
            } else if id == "data" {
                dataRange = (off + 8)..<min(off + 8 + size, d.count)
            }
            off += 8 + size + (size & 1)
        }
        guard let r = dataRange else { throw err("Mangler data-blokk") }
        let bps = bits / 8, frame = bps * ch
        let n = (r.count) / frame
        var out = [Double](repeating: 0, count: n)
        d.withUnsafeBytes { raw in
            let base = raw.baseAddress!.advanced(by: r.lowerBound)
            for i in 0..<n {
                let p = base.advanced(by: i * frame)  // første kanal
                switch (fmt, bits) {
                case (3, 32): out[i] = Double(p.loadUnaligned(as: Float.self))
                case (1, 16): out[i] = Double(p.loadUnaligned(as: Int16.self)) / 32768
                case (1, 32): out[i] = Double(p.loadUnaligned(as: Int32.self)) / 2147483648
                case (1, 24):
                    let b0 = Int32(p.load(fromByteOffset: 0, as: UInt8.self))
                    let b1 = Int32(p.load(fromByteOffset: 1, as: UInt8.self))
                    let b2 = Int32(p.load(fromByteOffset: 2, as: Int8.self))
                    out[i] = Double(b0 | (b1 << 8) | (b2 << 16)) / 8388608
                default: out[i] = 0
                }
            }
        }
        if !((fmt == 3 && bits == 32) || (fmt == 1 && [16, 24, 32].contains(bits))) {
            throw err("WAV-format støttes ikke (format \(fmt), \(bits) bit)")
        }
        return (rate, out)
    }

    /// Skriver 32-bit float WAV. channels: én eller flere like lange kanaler.
    public static func write(_ url: URL, channels: [[Float]], sampleRate: Double = EQConst.fs) throws {
        let nch = channels.count, n = channels.first?.count ?? 0
        var d = Data()
        func put32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func put16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let dataBytes = UInt32(n * nch * 4)
        d.append(contentsOf: Array("RIFF".utf8)); put32(36 + dataBytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); put32(16); put16(3); put16(UInt16(nch))
        put32(UInt32(sampleRate)); put32(UInt32(sampleRate) * UInt32(nch) * 4); put16(UInt16(nch * 4)); put16(32)
        d.append(contentsOf: Array("data".utf8)); put32(dataBytes)
        d.reserveCapacity(d.count + Int(dataBytes))
        for i in 0..<n { for c in 0..<nch { withUnsafeBytes(of: channels[c][i].bitPattern.littleEndian) { d.append(contentsOf: $0) } } }
        try d.write(to: url)
    }

    private static func err(_ s: String) -> NSError {
        NSError(domain: "CarEQ", code: 2, userInfo: [NSLocalizedDescriptionKey: s])
    }
}
