import Foundation

/// Én oppføring i historikken: en måleøkt, en «lær bilens EQ» eller en romskanning.
/// Lagres lokalt i Dokumenter/historikk.json og forlater aldri telefonen av seg selv.
struct HistoryEntry: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case measurement, calibration, scan
        var title: String {
            switch self {
            case .measurement: return "Måling"
            case .calibration: return "Lær EQ-en"
            case .scan: return "Romskanning"
            }
        }
        var symbol: String {
            switch self {
            case .measurement: return "mic"
            case .calibration: return "slider.vertical.3"
            case .scan: return "viewfinder"
            }
        }
    }

    var id = UUID()
    var date: Date
    var kind: Kind
    var profileKey: String
    var profileTitle: String
    var summary: String
    var positions: Int?
    var rmsBefore: Double?
    var rmsAfter: Double?
    var rmsVerified: Double?
    var bandNames: [String]?
    var values: [Double]?
    /// Glattet snitt av posisjonene (dB på EQConst.freqs).
    var measured: [Double]?
    /// Forventet respons med anbefalt EQ.
    var expected: [Double]?
    var target: [Double]?
    /// Målt med anbefalt EQ innstilt («etter»), glattet snitt.
    var verified: [Double]?
    /// Glidebryterverdiene som sto inne da «etter» ble målt.
    var verifiedValues: [Double]?
    /// Navnet på målkurven (Standard, Flat, Litt bass, Justert …, Egen).
    var targetName: String?
}

enum HistoryStore {
    static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("historikk.json")
    }

    static func load() -> [HistoryEntry] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([HistoryEntry].self, from: d)) ?? []
    }

    static func save(_ entries: [HistoryEntry]) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(entries) { try? d.write(to: url) }
    }
}
