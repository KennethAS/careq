import Foundation
import EQCore
import RoomEQ

// Minimal Linux/macOS-CLI over samme kjerne som iPhone-appen.
//   eq-cli sweep out.wav [both|left|right]
//   eq-cli fit <tesla-premium|egolf|powernode2> [--cal cal.txt] pos1.wav pos2.wav ...
// (Full funksjonalitet med båndmåling finnes i python/careq.py.)

let args = Array(CommandLine.arguments.dropFirst())
func die(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }

guard let cmd = args.first else { die("Bruk: eq-cli sweep|fit ...") }
switch cmd {
case "sweep":
    guard args.count >= 2 else { die("eq-cli sweep out.wav [both|left|right]") }
    let ch = Sweep.Channel(rawValue: args.count > 2 ? args[2] : "both") ?? .both
    let (l, r) = Sweep.playback(ch)
    try WAV.write(URL(fileURLWithPath: args[1]), channels: [l, r])
    print("Skrev \(args[1])")
case "fit":
    guard args.count >= 3, let prof = (EQProfile.cars + EQProfile.rooms).first(where: { $0.key == args[1] }) else {
        die("eq-cli fit <tesla-premium|egolf|powernode2> [--cal fil] opptak.wav ...")
    }
    var rest = Array(args.dropFirst(2))
    var cal: [Double]?
    if let i = rest.firstIndex(of: "--cal"), i + 1 < rest.count {
        cal = try Calibration.parse(String(contentsOfFile: rest[i + 1], encoding: .utf8))
        rest.removeSubrange(i...(i + 1))
    }
    var positions: [[Double]] = []
    for p in rest {
        let (fs, x) = try WAV.read(URL(fileURLWithPath: p))
        guard fs == EQConst.fs else { die("\(p): må være 48 kHz") }
        var db = Analysis.responseDB(x)
        if let c = cal { db = zip(db, c).map { $0 - $1 } }
        positions.append(db)
    }
    let measured = Analysis.smooth(Analysis.powerAverage(positions), fraction: 3)
    let res = Fitter.fit(measured: measured, target: Target.db(bassBoost: prof.bassDefault, tiltPerOct: prof.tiltDefault), shapes: prof.bands.map(prof.shape),
                         vmin: prof.vmin, vmax: prof.vmax, step: prof.step, lo: prof.fitLo)
    print(prof.title)
    for (b, v) in zip(prof.bands, res.values) { print("  \(b.name): \(String(format: "%+.1f", v))") }
    print(String(format: "RMS %.1f -> %.1f dB", res.rmsBefore, res.rmsAfter))
default:
    die("Ukjent kommando \(cmd)")
}
