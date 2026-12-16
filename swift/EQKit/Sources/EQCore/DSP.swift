import Foundation

/// Felles konstanter. Må være identiske med python/careq.py.
public enum EQConst {
    public static let fs: Double = 48000
    public static let f1: Double = 20
    public static let f2: Double = 20000
    public static let sweepSeconds: Double = 6
    public static let preSilence: Double = 1
    public static let postSilence: Double = 3
    public static let ppo: Double = 48
    public static let fitLo: Double = 40
    public static let fitHi: Double = 16000

    /// Logaritmisk gitter, 48 punkter per oktav, 20 Hz – 20 kHz (479 punkter).
    public static let freqs: [Double] = {
        let n = Int((log2(f2 / f1) * ppo).rounded()) + 1
        return (0..<n).map { f1 * pow(2, Double($0) / ppo) }
    }()
}

// MARK: - FFT (iterativ radix-2, ren Swift)

enum FFT {
    /// In-place kompleks FFT. n må være potens av 2. inverse=true gir IFFT skalert med 1/n.
    static func transform(_ re: inout [Double], _ im: inout [Double], inverse: Bool = false) {
        let n = re.count
        precondition(n > 0 && n & (n - 1) == 0 && im.count == n, "FFT-lengde må være potens av 2")
        // Usikre buffere: unngår grensesjekk per element, viktig i Swift Playgrounds (debug-bygg).
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                let r = rp.baseAddress!, q = ip.baseAddress!
                var j = 0
                for i in 1..<n {
                    var bit = n >> 1
                    while j & bit != 0 { j ^= bit; bit >>= 1 }
                    j |= bit
                    if i < j {
                        let tr = r[i]; r[i] = r[j]; r[j] = tr
                        let ti = q[i]; q[i] = q[j]; q[j] = ti
                    }
                }
                var len = 2
                let sign: Double = inverse ? 1 : -1
                while len <= n {
                    let ang = sign * 2 * Double.pi / Double(len)
                    let wRe = cos(ang), wIm = sin(ang)
                    let half = len / 2
                    var start = 0
                    while start < n {
                        var cRe = 1.0, cIm = 0.0
                        var a = start, b = start + half
                        let end = start + half
                        while a < end {
                            let tRe = r[b] * cRe - q[b] * cIm
                            let tIm = r[b] * cIm + q[b] * cRe
                            r[b] = r[a] - tRe; q[b] = q[a] - tIm
                            r[a] += tRe; q[a] += tIm
                            let nRe = cRe * wRe - cIm * wIm
                            cIm = cRe * wIm + cIm * wRe
                            cRe = nRe
                            a += 1; b += 1
                        }
                        start += len
                    }
                    len <<= 1
                }
                if inverse {
                    let s = 1.0 / Double(n)
                    for i in 0..<n { r[i] *= s; q[i] *= s }
                }
            }
        }
    }

    static func nextPow2(_ x: Int) -> Int {
        var n = 1
        while n < x { n <<= 1 }
        return n
    }
}

// MARK: - Målesignal

public enum Sweep {
    /// Eksponentiell sweep, -6 dBFS, myke kanter.
    public static func make() -> [Double] {
        let fs = EQConst.fs, T = EQConst.sweepSeconds
        let n = Int((T * fs).rounded())
        let r = log(EQConst.f2 / EQConst.f1)
        var x = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i) / fs
            let k: Double = 2 * Double.pi * EQConst.f1 * T / r
            let e: Double = exp(t * r / T) - 1
            x[i] = 0.5 * sin(k * e)
        }
        let fi = Int(0.05 * fs), fo = Int(0.01 * fs)
        for i in 0..<fi { x[i] *= 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(fi - 1)) }
        for i in 0..<fo { x[n - fo + i] *= 0.5 + 0.5 * cos(Double.pi * Double(i) / Double(fo - 1)) }
        return x
    }

    public enum Channel: String, Codable, CaseIterable { case both, left, right }

    /// Stillhet + sweep + stillhet. Returnerer (venstre, høyre).
    public static func playback(_ ch: Channel = .both) -> ([Float], [Float]) {
        let s = make()
        let pre = Int(EQConst.preSilence * EQConst.fs), post = Int(EQConst.postSilence * EQConst.fs)
        var mono = [Float](repeating: 0, count: pre)
        mono += s.map { Float($0) }
        mono += [Float](repeating: 0, count: post)
        let zero = [Float](repeating: 0, count: mono.count)
        return (ch == .right ? zero : mono, ch == .left ? zero : mono)
    }

    public static var totalSeconds: Double { EQConst.preSilence + EQConst.sweepSeconds + EQConst.postSilence }
}

// MARK: - Analyse

public enum Analysis {
    /// Regularisert dekonvolusjon. Opptaket kan starte når som helst før sweepen.
    public static func impulseResponse(_ rec: [Double]) -> [Double] {
        let sweep = Sweep.make()
        let n = FFT.nextPow2(rec.count + sweep.count)
        var xr = sweep + [Double](repeating: 0, count: n - sweep.count)
        var xi = [Double](repeating: 0, count: n)
        var yr = rec + [Double](repeating: 0, count: n - rec.count)
        var yi = [Double](repeating: 0, count: n)
        FFT.transform(&xr, &xi)
        FFT.transform(&yr, &yi)
        var maxMag2 = 0.0
        for k in 0...(n / 2) { maxMag2 = max(maxMag2, xr[k] * xr[k] + xi[k] * xi[k]) }
        let eps = 1e-7 * maxMag2   // se kommentar i careq.py
        var hr = [Double](repeating: 0, count: n), hi = [Double](repeating: 0, count: n)
        let df = EQConst.fs / Double(n)
        for k in 0...(n / 2) {
            let f = Double(k) * df
            guard f >= EQConst.f1 && f <= EQConst.f2 else { continue }
            let m2 = xr[k] * xr[k] + xi[k] * xi[k]
            // Y * conj(X) / (|X|^2 + eps)
            let re = (yr[k] * xr[k] + yi[k] * xi[k]) / (m2 + eps)
            let im = (yi[k] * xr[k] - yr[k] * xi[k]) / (m2 + eps)
            hr[k] = re; hi[k] = im
            if k > 0 && k < n / 2 { hr[n - k] = re; hi[n - k] = -im }  // hermitisk
        }
        FFT.transform(&hr, &hi, inverse: true)
        return hr
    }

    /// Magnitude i dB på EQConst.freqs (umoderert, 1/48 okt).
    public static func responseDB(_ rec: [Double], windowMs: Double = 150) -> [Double] {
        let ir = impulseResponse(rec)
        var peak = 0, pv = 0.0
        for (i, v) in ir.enumerated() where abs(v) > pv { pv = abs(v); peak = i }
        let fs = EQConst.fs
        let pre = Int(0.005 * fs), post = Int(windowMs / 1000 * fs), tail = Int(0.03 * fs)
        let len = pre + post
        let nfft = 1 << 16
        var re = [Double](repeating: 0, count: nfft), im = [Double](repeating: 0, count: nfft)
        for i in 0..<len {
            var idx = (peak - pre + i) % ir.count
            if idx < 0 { idx += ir.count }
            var w = 1.0
            if i < pre { w = 0.5 - 0.5 * cos(Double.pi * Double(i) / Double(pre - 1)) }
            if i >= len - tail { w = 0.5 + 0.5 * cos(Double.pi * Double(i - (len - tail)) / Double(tail - 1)) }
            re[i] = ir[idx] * w
        }
        FFT.transform(&re, &im)
        let df = fs / Double(nfft)
        let F = EQConst.freqs
        var out = [Double](repeating: 0, count: F.count)
        for (i, f) in F.enumerated() {
            let lo = f * pow(2, -0.5 / EQConst.ppo), hi = f * pow(2, 0.5 / EQConst.ppo)
            let a = Int((lo / df).rounded(.up))
            let b = max(Int((hi / df).rounded(.up)), a + 1)
            var s = 0.0
            for k in a..<b { s += re[k] * re[k] + im[k] * im[k] }
            out[i] = 10 * log10(s / Double(b - a) + 1e-20)
        }
        return out
    }

    /// 1/fraction-oktav glatting (effektmidling).
    public static func smooth(_ db: [Double], fraction: Double) -> [Double] {
        // «Half to even» som Pythons round(): 1/48 oktav gir half = 0, altså ingen glatting.
        let half = Int((EQConst.ppo / fraction / 2).rounded(.toNearestOrEven))
        guard half >= 1 else { return db }
        let p = db.map { pow(10, $0 / 10) }
        let n = p.count
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            var s = 0.0
            for j in (i - half)...(i + half) { s += p[min(max(j, 0), n - 1)] }
            out[i] = 10 * log10(s / Double(2 * half + 1))
        }
        return out
    }

    public static func powerAverage(_ dbs: [[Double]]) -> [Double] {
        guard let first = dbs.first else { return [] }
        var acc = [Double](repeating: 0, count: first.count)
        for d in dbs { for i in 0..<d.count { acc[i] += pow(10, d[i] / 10) } }
        return acc.map { 10 * log10($0 / Double(dbs.count)) }
    }

    /// Positivt = venstre er sterkere ved mikrofonen.
    public static func balanceDB(left: [Double], right: [Double]) -> Double {
        var s = 0.0, c = 0
        for (i, f) in EQConst.freqs.enumerated() where f >= 250 && f <= 4000 { s += left[i] - right[i]; c += 1 }
        return s / Double(c)
    }
}

// MARK: - Mikrofonkalibrering

/// Kurver som tekst: linjer «frekvens dB [mer]» (miniDSP-kalibrering, REW-målkurve).
/// Samme algoritme som eqcore.py: parse_curve og curve_on_grid.
public enum Curve {
    public struct Point: Codable, Hashable {
        public var hz: Double
        public var db: Double
        public init(hz: Double, db: Double) { self.hz = hz; self.db = db }
    }

    /// Leser linjene. Overskrifter, tekst og frekvens 0 hoppes over.
    public static func parse(_ text: String) -> [Point] {
        var pts: [Point] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.replacingOccurrences(of: ",", with: " ")
                .split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2, let f = Double(parts[0]), let d = Double(parts[1]), f > 0 else { continue }
            pts.append(Point(hz: f, db: d))
        }
        return pts
    }

    /// Lineær interpolasjon i log-frekvens til gitteret; flatt utenfor endepunktene. Krever minst to punkter.
    public static func onGrid(_ points: [Point]) -> [Double] {
        let pts = points.sorted { $0.hz < $1.hz }
        guard pts.count >= 2 else { return [Double](repeating: pts.first?.db ?? 0, count: EQConst.freqs.count) }
        return EQConst.freqs.map { f in
            let lf = log(f)
            if lf <= log(pts[0].hz) { return pts[0].db }
            if lf >= log(pts[pts.count - 1].hz) { return pts[pts.count - 1].db }
            var j = 1
            while log(pts[j].hz) < lf { j += 1 }
            let a = log(pts[j - 1].hz), b = log(pts[j].hz)
            let t = (lf - a) / (b - a)
            return pts[j - 1].db + t * (pts[j].db - pts[j - 1].db)
        }
    }
}

// MARK: - Mikrofonkalibrering

public enum Calibration {
    /// Leser miniDSP-kalibreringsfil (frekvens dB [fase]); returnerer korreksjon på gitteret.
    public static func parse(_ text: String) throws -> [Double] {
        let pts = Curve.parse(text)
        guard pts.count >= 2 else { throw NSError(domain: "CarEQ", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Fant ingen gyldige linjer i kalibreringsfilen."]) }
        return Curve.onGrid(pts)
    }
}
