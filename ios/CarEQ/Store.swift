import Foundation
import EQCore
import RoomEQ

/// All tilstand for én bil. Lagres i Dokumenter/<bil>.json slik at man kan måle over flere økter.
struct CarSession: Codable {
    var profile: EQProfile
    var reference: [Double]?          // flat EQ, fast mikrofonplass
    var bandValueUsed: [Double?] = [] // glidebryterverdi brukt ved båndmåling
    var positions: [[Double]] = []    // flat EQ, flere plasser rundt hodet
    var verification: [[Double]] = [] // med anbefalt EQ («etter»)
    var verificationValues: [Double]? // glidebryterverdiene som var anbefalt da «etter» ble målt
    var left: [Double]?
    var right: [Double]?
    var bassBoost: Double = 6
    var tilt: Double = 1
    var customTarget: [Curve.Point]?  // egen målkurve (punkter), beholdes selv om en ferdig kurve velges
    var useCustomTarget: Bool?        // true = bruk customTarget i stedet for bassløft/diskantfall
    // Stue
    var setups: [Setup] = []
    var roomLength: Double?
    var roomWidth: Double?
    var roomHeight: Double?
    var speakerWall: Double?
    var sideWall: Double?
    var listenerWall: Double?
    var scan: RoomScan?               // LiDAR-skanning (RoomPlan) med markører
    var historyID: UUID?              // historikkoppføringen for denne måleøkten
}

/// Ett plasseringsoppsett (stue): navn + målinger med flat EQ.
struct Setup: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var positions: [[Double]] = []
}

extension Store.Kind {
    var isMicTest: Bool { if case .micTest = self { return true }; return false }
}

@MainActor
final class Store: ObservableObject {
    @Published var carKey: String = EQProfile.cars[0].key { didSet { load() } }
    /// RoomEQ (stue) er eksperimentelt og skjult til det slås på. Lagres mellom oppstarter.
    @Published var showRoom: Bool = UserDefaults.standard.bool(forKey: "visStue") {
        didSet {
            UserDefaults.standard.set(showRoom, forKey: "visStue")
            if !showRoom && session.profile.room { carKey = EQProfile.cars[0].key }
        }
    }

    /// Profilene som vises: bilene alltid, stua bare når RoomEQ er slått på.
    var availableProfiles: [EQProfile] { EQProfile.cars + (showRoom ? EQProfile.rooms : []) }
    static var allProfiles: [EQProfile] { EQProfile.cars + EQProfile.rooms }
    @Published var session: CarSession { didSet { save() } }  // lagres ved hver endring
    @Published var calibration: [Double]? = nil
    @Published var calibrationName: String? = nil
    @Published var mode: AudioIO.Mode = .phoneBluetooth
    /// Valgt mikrofon (uid). nil = automatisk: ekstern (USB) hvis tilkoblet, ellers innebygd.
    @Published var micID: String? = UserDefaults.standard.string(forKey: "mikrofon") {
        didSet { UserDefaults.standard.set(micID, forKey: "mikrofon") }
    }
    @Published private(set) var mics: [AudioIO.Mic] = []
    @Published var busy: String? = nil
    @Published var message: String? = nil
    /// Egen kalibrering av telefonens mikrofon, laget mot UMIK-1 (trekkes fra målinger med telefonens mikrofon).
    @Published private(set) var phoneCalibration: [Double]? = nil
    @Published private(set) var phoneCalibrationDate: Date? = UserDefaults.standard.object(forKey: "tlfKalDato") as? Date
    /// Målinger til en ny telefonkalibrering (bare i minnet til den lagres).
    @Published var micCalReference: [[Double]] = []
    @Published var micCalTest: [[Double]] = []
    /// Tidligere økter, nyeste først.
    @Published private(set) var history: [HistoryEntry] = HistoryStore.load()

    private let audio = AudioIO()

    init() {
        session = CarSession(profile: EQProfile.cars[0])
        // Fortsett med sist brukte profil (en stueprofil bare hvis RoomEQ er slått på)
        if let last = UserDefaults.standard.string(forKey: "sisteProfil"),
           Self.allProfiles.contains(where: { $0.key == last && (!$0.room || showRoom) }) {
            carKey = last
        }
        load()
        if let data = try? Data(contentsOf: Self.docs.appendingPathComponent("kalibrering.txt")),
           let text = String(data: data, encoding: .utf8) {
            calibration = try? Calibration.parse(text)
            calibrationName = UserDefaults.standard.string(forKey: "calName")
        }
        if let data = try? Data(contentsOf: Self.phoneCalURL), let text = String(data: data, encoding: .utf8) {
            phoneCalibration = try? Calibration.parse(text)
        }
    }

    static var phoneCalURL: URL { docs.appendingPathComponent("telefonmikrofon-kalibrering.txt") }

    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    private var sessionURL: URL { Self.docs.appendingPathComponent("\(carKey).json") }

    func load() {
        let builtIn = Self.allProfiles.first { $0.key == carKey }
        if let d = try? Data(contentsOf: sessionURL), var s = try? JSONDecoder().decode(CarSession.self, from: d) {
            // Lagret økt fra en eldre profil (f.eks. Tesla med 5 bånd): bytt til gjeldende profil.
            // Båndmålingene hører til de gamle båndene og forkastes; referanse og posisjoner beholdes.
            if let p = builtIn, !s.profile.sameBands(as: p) {
                s.profile = p
                s.bandValueUsed = []
                s.verification = []
                message = "\(p.title) er oppdatert (nye bånd/områder). Mål båndene på nytt."
            }
            session = s
        } else {
            let p = builtIn ?? EQProfile.cars[0]
            session = CarSession(profile: p)
            session.bassBoost = p.bassDefault
            session.tilt = p.tiltDefault
        }
        if session.bandValueUsed.count != session.profile.bands.count {
            session.bandValueUsed = Array(repeating: nil, count: session.profile.bands.count)
        }
    }

    func save() {
        UserDefaults.standard.set(carKey, forKey: "sisteProfil")
        if let d = try? JSONEncoder().encode(session) { try? d.write(to: sessionURL) }
    }

    func resetCar() {
        try? FileManager.default.removeItem(at: sessionURL)
        load()
    }

    func importCalibration(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            calibration = try Calibration.parse(text)
            calibrationName = url.lastPathComponent
            try text.write(to: Self.docs.appendingPathComponent("kalibrering.txt"), atomically: true, encoding: .utf8)
            UserDefaults.standard.set(url.lastPathComponent, forKey: "calName")
        } catch { message = error.localizedDescription }
    }

    /// Lager sweep-filer som kan legges på en USB-pinne til bilen.
    func exportSweepFiles() -> [URL] {
        Sweep.Channel.allCases.compactMap { ch in
            let url = Self.docs.appendingPathComponent("careq-sweep-\(ch.rawValue).wav")
            let (l, r) = Sweep.playback(ch)
            return (try? WAV.write(url, channels: [l, r])) != nil ? url : nil
        }
    }

    // MARK: måling

    enum Kind { case reference, band(Int), position, verification, left, right, setup(String), micReference, micTest }

    func measure(_ kind: Kind, label: String) async {
        busy = label
        defer { busy = nil }
        let channel: Sweep.Channel = { if case .left = kind { return .left }; if case .right = kind { return .right }; return .both }()
        let seconds = mode == .phoneBluetooth ? Sweep.totalSeconds + 1.5 : 25
        // Telefonkalibrering: referansen tas alltid med USB-mikrofonen, testen med telefonens egen.
        var preferred = micID
        switch kind {
        case .micReference:
            guard calibration != nil else { message = "Importer kalibreringsfila til UMIK-1 først (Innstillinger)."; return }
            guard let usb = AudioIO.availableMics().first(where: { $0.isUSB }) else {
                message = "Koble til UMIK-1 først."; return
            }
            preferred = usb.id
        case .micTest:
            guard let builtIn = AudioIO.availableMics().first(where: { $0.isBuiltIn }) else {
                message = "Fant ikke telefonens egen mikrofon."; return
            }
            preferred = builtIn.id
        default: break
        }
        do {
            let audio = self.audio
            let mode = self.mode
            let task = Task { try await audio.measure(mode: mode, channel: channel, recordSeconds: seconds, preferredMic: preferred) }
            measureTask = task
            defer { measureTask = nil }
            let (rec, mic) = try await task.value
            saveRaw(rec, label: label)
            var db = Analysis.responseDB(rec)
            // Kalibreringsfilen hører til USB-mikrofonen (UMIK-1), ikke til telefonens egen.
            // Telefonens egen kalibrering brukes på telefonens mikrofon, men ikke når den skal kalibreres.
            if mic.isUSB, let c = calibration {
                db = zip(db, c).map { $0 - $1 }
            } else if mic.isBuiltIn, let pc = phoneCalibration, !kind.isMicTest {
                db = zip(db, pc).map { $0 - $1 }
            }
            switch kind {
            case .reference: session.reference = db
            case .band(let k):
                guard let ref = session.reference else { message = "Mål referansen først."; return }
                let v = session.profile.range(session.profile.bands[k]).max   // hvert bånd måles på sin maks
                let diff = zip(Analysis.smooth(db, fraction: 6), Analysis.smooth(ref, fraction: 6)).map { $0 - $1 }
                let steps = v / session.profile.step
                session.profile.bands[k].measuredShapePerStep = diff.map { $0 / steps }
                session.bandValueUsed[k] = v
            case .position: session.positions.append(db)
            case .verification:
                // Ny anbefaling siden forrige «etter»-måling: de gamle målingene hører til andre innstillinger.
                let now = result?.values
                if session.verificationValues != now {
                    session.verification = []
                    session.verificationValues = now
                }
                session.verification.append(db)
            case .left: session.left = db
            case .right: session.right = db
            case .micReference:
                guard mic.isUSB else { message = "Målingen ble ikke tatt med UMIK-1. Prøv igjen."; return }
                micCalReference.append(db)
            case .micTest:
                guard mic.isBuiltIn else { message = "Målingen ble ikke tatt med telefonens mikrofon. Prøv igjen."; return }
                micCalTest.append(db)
            case .setup(let name):
                if let i = session.setups.firstIndex(where: { $0.name == name }) {
                    session.setups[i].positions.append(db)
                } else {
                    session.setups.append(Setup(name: name, positions: [db]))
                }
            }
            switch kind {
            case .position, .verification: recordMeasurement()
            case .band: if session.profile.allBandsMeasured { recordCalibration() }
            default: break
            }
            save()
        } catch is CancellationError {
            // Avbrutt av brukeren: opptaket forkastes, ingen melding.
        } catch {
            message = error.localizedDescription
        }
    }

    private var measureTask: Task<([Double], AudioIO.Mic), Error>?

    /// Avbryter sweepen som pågår. Ingenting lagres fra den.
    func cancelMeasurement() { measureTask?.cancel() }

    /// Glemmer det appen har lært om EQ-en (referanse og alle bånd). Posisjonsmålingene beholdes.
    func resetLearning() {
        session.reference = nil
        for k in session.profile.bands.indices { session.profile.bands[k].measuredShapePerStep = nil }
        session.bandValueUsed = Array(repeating: nil, count: session.profile.bands.count)
        save()
    }

    // MARK: mikrofon

    /// Kalibreringen som de nye målingene gir (vises før den lagres).
    var micCalPreview: [Double]? { MicCalibration.derive(reference: micCalReference, test: micCalTest) }

    func savePhoneCalibration() {
        guard let c = micCalPreview else { return }
        do {
            try Calibration.format(c, title: "CarEQ telefonmikrofon").write(to: Self.phoneCalURL, atomically: true, encoding: .utf8)
            phoneCalibration = c
            phoneCalibrationDate = Date()
            UserDefaults.standard.set(phoneCalibrationDate, forKey: "tlfKalDato")
            resetMicCal()
        } catch { message = error.localizedDescription }
    }

    func deletePhoneCalibration() {
        try? FileManager.default.removeItem(at: Self.phoneCalURL)
        phoneCalibration = nil
        phoneCalibrationDate = nil
        UserDefaults.standard.removeObject(forKey: "tlfKalDato")
    }

    func resetMicCal() {
        micCalReference = []
        micCalTest = []
    }

    func refreshMics() { mics = AudioIO.availableMics() }

    /// Mikrofonen som brukes ved neste måling.
    var activeMic: AudioIO.Mic? {
        if let id = micID, let m = mics.first(where: { $0.id == id }) { return m }
        return mics.first(where: { $0.isUSB }) ?? mics.first(where: { !$0.isBuiltIn }) ?? mics.first
    }

    // MARK: historikk

    /// Oppdaterer historikkoppføringen for denne måleøkten (én oppføring per økt, nyeste tall).
    func recordMeasurement() {
        guard let res = result, let m = measured else { return }
        let id = session.historyID ?? UUID()
        if session.historyID == nil { session.historyID = id }
        let p = session.profile
        var summary = String(format: "Avvik %.1f → %.1f dB", res.rmsBefore, res.rmsAfter)
        if targetChoice != .preset(.standard) { summary += " · målkurve \(targetName)" }
        let v: Double? = verificationIsStale ? nil : verified.map { rmsToTarget($0) }
        if let v { summary += String(format: " · målt etterpå %.1f dB", v) }
        let firstDate: Date = history.first(where: { $0.id == id })?.date ?? Date()
        let offset: Double = res.levelOffset
        let expected: [Double] = res.corrected.map { $0 + offset }
        let names: [String] = p.bands.map { $0.name }
        let entry = HistoryEntry(
            id: id, date: firstDate, kind: .measurement,
            profileKey: p.key, profileTitle: p.title, summary: summary,
            positions: session.positions.count, rmsBefore: res.rmsBefore, rmsAfter: res.rmsAfter, rmsVerified: v,
            bandNames: names, values: res.values,
            measured: m, expected: expected, target: target,
            verified: verificationIsStale ? nil : verified,
            verifiedValues: verificationIsStale ? nil : session.verificationValues,
            targetName: targetName)
        upsert(entry)
    }

    private func recordCalibration() {
        let p = session.profile
        let summary = "\(p.bands.count) av \(p.bands.count) bånd lært"
        let names: [String] = p.bands.map { $0.name }
        upsert(HistoryEntry(date: Date(), kind: .calibration, profileKey: p.key, profileTitle: p.title,
                            summary: summary, bandNames: names))
    }

    private func recordScan(_ scan: RoomScan) {
        let r = RoomGeometry.analyze(scan)
        var summary = "LiDAR-skanning"
        if let l = r.length.size, let w = r.width.size {
            summary += String(format: " · ca. %.1f × %.1f m", l, w)
        }
        let p = session.profile
        upsert(HistoryEntry(date: Date(), kind: .scan, profileKey: p.key, profileTitle: p.title, summary: summary))
    }

    private func upsert(_ e: HistoryEntry) {
        history.removeAll { $0.id == e.id }
        history.append(e)
        history.sort { $0.date > $1.date }
        HistoryStore.save(history)
    }

    func deleteHistory(_ ids: Set<UUID>) {
        history.removeAll { ids.contains($0.id) }
        HistoryStore.save(history)
    }

    /// Opptak (WAV), skanninger og økter som kan deles ut av appen.
    var exportFiles: [URL] {
        let fm = FileManager.default
        let rec = (try? fm.contentsOfDirectory(at: Self.docs.appendingPathComponent("opptak"), includingPropertiesForKeys: nil)) ?? []
        let top = (try? fm.contentsOfDirectory(at: Self.docs, includingPropertiesForKeys: nil)) ?? []
        return (rec.filter { $0.pathExtension == "wav" } + top.filter { $0.pathExtension == "json" })
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func saveRaw(_ x: [Double], label: String) {
        let dir = Self.docs.appendingPathComponent("opptak", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let safe = label.replacingOccurrences(of: " ", with: "_")
        try? WAV.write(dir.appendingPathComponent("\(carKey)_\(safe)_\(stamp).wav"), channels: [x.map(Float.init)])
    }

    // MARK: resultat

    var target: [Double] {
        if session.useCustomTarget == true, let pts = session.customTarget, pts.count >= 2 {
            return Target.db(points: pts)
        }
        return Target.db(bassBoost: session.bassBoost, tiltPerOct: session.tilt)
    }

    /// Valgt målkurve: en ferdig kurve, justert bassløft/diskantfall, eller en egen kurve.
    enum TargetChoice: Hashable { case preset(TargetPreset), adjusted, custom }

    var targetChoice: TargetChoice {
        if session.useCustomTarget == true { return .custom }
        for p in TargetPreset.allCases {
            let v = p.values(for: session.profile)
            if v.bass == session.bassBoost && v.tilt == session.tilt { return .preset(p) }
        }
        return .adjusted
    }

    var targetName: String {
        switch targetChoice {
        case .preset(let p): return p.title
        case .adjusted: return "Justert (bass \(CQ.db(session.bassBoost)), diskantfall \(CQ.db(session.tilt)))"
        case .custom: return "Egen"
        }
    }

    func chooseTarget(_ c: TargetChoice) {
        switch c {
        case .preset(let p):
            let v = p.values(for: session.profile)
            session.bassBoost = v.bass
            session.tilt = v.tilt
            session.useCustomTarget = false
        case .adjusted:
            session.useCustomTarget = false
        case .custom:
            // Første gang: start fra kurven som gjelder nå, så den kan justeres punkt for punkt.
            if (session.customTarget?.count ?? 0) < 2 { session.customTarget = Target.points(from: target) }
            session.useCustomTarget = true
        }
    }

    /// Leser en målkurve fra fil (linjer «frekvens dB», f.eks. en REW-målkurve).
    func importTarget(_ url: URL) {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let pts = Curve.parse(try String(contentsOf: url, encoding: .utf8))
            guard pts.count >= 2 else { message = "Fant ikke minst to linjer «frekvens dB» i fila."; return }
            session.customTarget = pts.sorted { $0.hz < $1.hz }
            session.useCustomTarget = true
        } catch { message = error.localizedDescription }
    }

    var measured: [Double]? {
        session.positions.isEmpty ? nil : Analysis.smooth(Analysis.powerAverage(session.positions), fraction: 3)
    }

    var verified: [Double]? {
        session.verification.isEmpty ? nil : Analysis.smooth(Analysis.powerAverage(session.verification), fraction: 3)
    }

    /// Anbefalingen er endret (ny målkurve, nye målinger) etter at «etter» ble målt.
    var verificationIsStale: Bool {
        guard !session.verification.isEmpty, let used = session.verificationValues else { return false }
        return used != result?.values
    }

    /// Før/etter per oktav (avvik fra målkurven, nivå fjernet). nil før «etter» er målt.
    var beforeAfterOctaves: [(hz: Double, before: Double, after: Double)]? {
        guard let m = measured, let v = verified else { return nil }
        let lo = session.profile.fitLo
        let b = Compare.octaves(m, target: target, lo: lo), a = Compare.octaves(v, target: target, lo: lo)
        var rows: [(hz: Double, before: Double, after: Double)] = []
        for (i, hz) in Compare.octaveCenters.enumerated() {
            if let x = b[i], let y = a[i] { rows.append((hz, x, y)) }
        }
        return rows
    }

    var result: FitResult? {
        guard let m = measured else { return nil }
        let p = session.profile
        return Fitter.fit(measured: m, target: target, shapes: p.bands.map(p.shape),
                          vmin: p.vmin, vmax: p.vmax, step: p.step, lo: p.fitLo, limits: p.limits)
    }

    /// Oppsett sortert fra best til dårligst.
    var rankedSetups: [(Setup, PlacementScore)] {
        session.setups.filter { !$0.positions.isEmpty }
            .map { ($0, Placement.score(positions: $0.positions, profile: session.profile, target: target)) }
            .sorted { $0.1.bassRMS < $1.1.bassRMS }
    }

    /// Lagrer skanningen og lager en kopi i Dokumenter (kan analyseres med python/roomscan.py).
    func setScan(_ scan: RoomScan) {
        session.scan = scan
        recordScan(scan)
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        if let d = try? JSONEncoder().encode(scan) {
            try? d.write(to: Self.docs.appendingPathComponent("rom_\(stamp).json"))
        }
    }

    /// Fyller inn rommål og veggavstander fra plantegningen. Åpne retninger blir tomme.
    func applyRoom(_ r: RoomGeometry.Result) {
        func near(_ hits: [RoomGeometry.Hit]) -> Double? {
            let w = hits.filter { $0.kind == .wall }.map(\.distance)
            return w.isEmpty ? nil : w.reduce(0.0, +) / Double(w.count)
        }
        session.roomLength = r.length.size
        session.roomWidth = r.width.size
        session.roomHeight = r.height
        session.speakerWall = near([r.leftFront, r.rightFront])
        session.sideWall = near([r.leftSide, r.rightSide])
        session.listenerWall = near([r.listenerBack])
        if let s = session.scan { try? JSONEncoder().encode(s).write(to: Self.docs.appendingPathComponent("rom_siste.json")) }
    }

    var roomAdvice: [String] {
        if let scan = session.scan { return RoomGeometry.analyze(scan).advice }
        guard let l = session.roomLength, let w = session.roomWidth, let h = session.roomHeight,
              l > 0, w > 0, h > 0 else { return [] }
        return Placement.advice(length: l, width: w, height: h, speakerWall: session.speakerWall,
                                sideWall: session.sideWall, listenerWall: session.listenerWall)
    }

    var balance: Double? {
        guard let l = session.left, let r = session.right else { return nil }
        return Analysis.balanceDB(left: Analysis.smooth(l, fraction: 3), right: Analysis.smooth(r, fraction: 3))
    }

    /// RMS-avvik fra målkurven etter fjerning av nivå.
    func rmsToTarget(_ m: [Double]) -> Double {
        Compare.rms(m, target: target, lo: session.profile.fitLo)
    }
}
