import Foundation
import EQCore

extension EQProfile {
    /// Stueprofiler (RoomEQ, eksperimentelt).
    public static let rooms: [EQProfile] = [
        // BluOS-tonekontroller (-6..+6 dB). Slå på «Tone Controls» (0/0) FØR referansemålingen:
        // bryteren senker nivået 6 dB. Uten subwoofer: ikke tilpass under ca. 45 Hz.
        EQProfile(key: "powernode2", title: "Stue: Bluesound Powernode 2", vmin: -6, vmax: 6, step: 0.5, bands: [
            Band(name: "Bass", guessKind: .lowshelf, guessF0: 100, guessQ: 0.7),
            Band(name: "Diskant", guessKind: .highshelf, guessF0: 6000, guessQ: 0.7),
        ], bassDefault: 3, tiltDefault: 0.8, fitLo: 45, room: true),
    ]
}
