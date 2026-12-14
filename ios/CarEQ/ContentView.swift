import SwiftUI
import Charts
import UniformTypeIdentifiers
import EQCore
import RoomEQ

struct ContentView: View {
    @StateObject private var store = Store()
    @State private var showCalImporter = false
    @State private var sweepFiles: [URL] = []
    @State private var setupName = "Oppsett A"
    @State private var showScanner = false
    @State private var showPlan = false
    @State private var planAfterScan = false

    var body: some View {
        NavigationStack {
            Form {
                setupSection
                if store.session.profile.room && store.showRoom { placementSection }
                bandSection
                positionSection
                resultSection
                verifySection
                balanceSection
                Section {
                    let files = store.exportFiles
                    if files.isEmpty {
                        Text("Ingen opptak ennå.").foregroundStyle(.secondary)
                    } else {
                        ShareLink("Del opptak og skanninger (\(files.count) filer)", items: files)
                    }
                } header: { Text("Eksport") } footer: {
                    Text("WAV-opptak og rom-JSON kan analyseres med Python-verktøyet på Linux. Velg «Arkiver i Filer» eller AirDrop.")
                }
                Section {
                    Button(store.session.profile.room ? "Slett alle målinger for stua" : "Slett alle målinger for denne bilen",
                           role: .destructive) { store.resetCar() }
                }
                Section {
                    Toggle("Stue (RoomEQ, eksperimentelt)", isOn: $store.showRoom)
                } header: { Text("Eksperimentelt") } footer: {
                    Text("Viser stueprofilen (Bluesound Powernode 2), plasseringsverktøy og LiDAR-skanning. CarEQ for bilene er hovedsaken; stuedelen er ikke ferdig utviklet.")
                }
            }
            .navigationTitle("CarEQ")
            .disabled(store.busy != nil)
            .overlay {
                if let b = store.busy {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text(b).font(.headline)
                        Text(store.mode == .carUSB ? "Start sweep-sporet i bilen nå" : "Spiller sweep … hold stille")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .alert("Melding", isPresented: Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })) {
                Button("OK") { store.message = nil }
            } message: { Text(store.message ?? "") }
            .fullScreenCover(isPresented: $showScanner, onDismiss: {
                // Åpne plantegningen først når skanneren er helt lukket
                if planAfterScan { planAfterScan = false; showPlan = true }
            }) {
                ScanSheet { scan in
                    store.setScan(scan)
                    planAfterScan = true
                }
            }
            .sheet(isPresented: $showPlan) {
                if store.session.scan != nil {
                    FloorPlanView(scan: Binding(get: { store.session.scan! }, set: { store.session.scan = $0 })) {
                        store.applyRoom($0)
                    }
                }
            }
            .fileImporter(isPresented: $showCalImporter, allowedContentTypes: [.plainText, .text, .data]) { r in
                if case .success(let url) = r { store.importCalibration(url) }
            }
        }
    }

    // MARK: 1 Oppsett

    private var setupSection: some View {
        Section {
            Picker("Profil", selection: $store.carKey) {
                ForEach(store.availableProfiles) { Text($0.title).tag($0.key) }
            }
            // Glidebryterområde per bånd (f.eks. Tesla: SUB −5,5…+6, resten −8…+8) og felles trinn
            HStack {
                Text("Glidebryter-trinn")
                Spacer()
                TextField("trinn", value: $store.session.profile.step, format: .number).frame(width: 50)
            }
            .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
            .onSubmit { store.save() }
            ForEach(store.session.profile.bands.indices, id: \.self) { k in
                HStack {
                    Text(store.session.profile.bands[k].name)
                    Spacer()
                    TextField("min", value: bandRange(k, isMax: false), format: .number).frame(width: 50)
                    TextField("maks", value: bandRange(k, isMax: true), format: .number).frame(width: 50)
                }
                .font(.callout)
                .keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing)
                .onSubmit { store.save() }
            }
            Button(store.calibrationName.map { "Kalibrering: \($0)" } ?? "Importer UMIK-1-kalibreringsfil …") {
                showCalImporter = true
            }
            Picker("Avspilling", selection: $store.mode) {
                ForEach(AudioIO.Mode.allCases) { Text($0.rawValue).tag($0) }
            }
            if store.mode == .carUSB {
                Button("Lag sweep-filer for USB-pinne") { sweepFiles = store.exportSweepFiles() }
                if !sweepFiles.isEmpty {
                    ShareLink("Del sweep-filer", items: sweepFiles)
                }
            }
        } header: { Text("1 · Oppsett") } footer: {
            Text(store.session.profile.room
                 ? "Slå på Tone Controls i BluOS (bass og diskant på 0) før du måler – bryteren endrer nivået. Spill via Bluetooth til Powernode, eller legg sweep-filene på en USB-pinne i Powernode. Ikke endre volumet underveis."
                 : "Sjekk at min/maks/trinn stemmer med glidebryterne i bilen. Ikke endre volumet mellom målingene. Slå av \"immersive\"/surround-effekter mens du måler.")
        }
    }

    // MARK: Plassering (stue)

    private var placementSection: some View {
        Section {
            if RoomScanSupport.isSupported {
                Button(store.session.scan == nil ? "Skann rommet (LiDAR) …" : "Skann rommet på nytt …") { showScanner = true }
            }
            if store.session.scan != nil {
                Button("Plantegning: plasser høyttalere og lytter") { showPlan = true }
            }
            HStack {
                Text("Rom (m)")
                Spacer()
                TextField("L", value: $store.session.roomLength, format: .number).frame(width: 50)
                TextField("B", value: $store.session.roomWidth, format: .number).frame(width: 50)
                TextField("H", value: $store.session.roomHeight, format: .number).frame(width: 50)
            }
            .keyboardType(.decimalPad)
            HStack {
                Text("Høyttaler–frontvegg")
                Spacer()
                TextField("m", value: $store.session.speakerWall, format: .number).frame(width: 60)
            }
            .keyboardType(.decimalPad)
            HStack {
                Text("Høyttaler–sidevegg")
                Spacer()
                TextField("m", value: $store.session.sideWall, format: .number).frame(width: 60)
            }
            .keyboardType(.decimalPad)
            HStack {
                Text("Hode–bakvegg")
                Spacer()
                TextField("m", value: $store.session.listenerWall, format: .number).frame(width: 60)
            }
            .keyboardType(.decimalPad)
            ForEach(store.roomAdvice, id: \.self) { Text($0).font(.footnote) }

            HStack {
                TextField("Navn på oppsett", text: $setupName)
                Button("Mål") {
                    let n = setupName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    Task { await store.measure(.setup(n), label: n) }
                }
            }
            let ranked = store.rankedSetups
            ForEach(Array(ranked.enumerated()), id: \.offset) { i, item in
                let setup = item.0
                let sc = item.1
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(i == 0 ? "★ " : "")\(setup.name) (\(setup.positions.count) målinger)").font(.headline)
                    Text(String(format: "Bass-avvik %.1f dB · dypeste hakk %.0f dB ved %.0f Hz · variasjon %.1f dB",
                                sc.bassRMS, sc.worstNull, sc.worstNullHz, sc.spread))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .swipeActions {
                    Button("Slett", role: .destructive) {
                        store.session.setups.removeAll { $0.id == setup.id }; store.save()
                    }
                }
            }
        } header: { Text("Plassering") } footer: {
            Text("Mål 3–5 punkter rundt lyttehodet for hvert oppsett (høyttaler- eller sofaplassering), med bass/diskant på 0. Lavest bass-avvik vinner – det er det tonekontrollene ikke kan rette. Velg beste oppsett og fortsett med stegene under.")
        }
    }

    // MARK: 2 Båndmåling

    private var bandSection: some View {
        Section {
            measureRow("Referanse (alt på 0)", done: store.session.reference != nil) {
                await store.measure(.reference, label: "Referanse")
            }
            ForEach(Array(store.session.profile.bands.enumerated()), id: \.offset) { k, band in
                measureRow("\(band.name) på \(fmt(store.session.profile.range(band).max)), resten 0",
                           done: band.measuredShapePerStep != nil) {
                    await store.measure(.band(k), label: band.name)
                }
                .disabled(store.session.reference == nil)
            }
        } header: { Text("2 · Lær bilens equalizer") } footer: {
            Text("Mikrofonen står helt i ro på samme sted (f.eks. teipet til nakkestøtten) under alle disse målingene. Appen lærer da nøyaktig hva hver glidebryter gjør i akkurat din bil. Uten dette brukes grove gjetninger.")
        }
    }

    // MARK: 3 Posisjoner

    private var positionSection: some View {
        Section {
            measureRow("Ny posisjon (\(store.session.positions.count) målt)", done: store.session.positions.count >= 5) {
                await store.measure(.position, label: "Posisjon \(store.session.positions.count + 1)")
            }
            if !store.session.positions.isEmpty {
                Button("Fjern siste posisjon") { store.session.positions.removeLast(); store.save() }
            }
        } header: { Text("3 · Mål rundt hodet (alt på 0)") } footer: {
            Text("5–8 målinger med mikrofonen pekende opp mot taket, spredt innenfor ca. 30 cm rundt der hodet ditt er.")
        }
    }

    // MARK: 4 Resultat

    @ViewBuilder private var resultSection: some View {
        Section {
            if let res = store.result, let m = store.measured {
                if !store.session.profile.allBandsMeasured {
                    Label("Båndene er ikke målt – resultatet er usikkert.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                ForEach(Array(store.session.profile.bands.enumerated()), id: \.offset) { k, b in
                    LabeledContent(b.name, value: fmt(res.values[k]))
                        .font(.title3.monospacedDigit())
                }
                LabeledContent("Avvik fra mål (RMS)", value: String(format: "%.1f → %.1f dB", res.rmsBefore, res.rmsAfter))
                ResponseChart(target: store.target, curves: [
                    ("Målt", m, .gray),
                    ("Forventet med EQ", res.corrected.map { $0 + res.levelOffset }, .blue),
                ])
                Stepper("Bassløft i målkurve: \(fmt(store.session.bassBoost)) dB", value: $store.session.bassBoost, in: 0...12, step: 1)
                Stepper("Diskantfall: \(fmt(store.session.tilt)) dB/okt", value: $store.session.tilt, in: 0...3, step: 0.5)
            } else {
                Text("Mål minst én posisjon først.").foregroundStyle(.secondary)
            }
        } header: { Text("4 · Anbefalt EQ") } footer: {
            Text("Juster bassløft og diskantfall etter smak. Lytt alltid selv – målkurven er et utgangspunkt.")
        }
    }

    // MARK: 5 Verifisering

    @ViewBuilder private var verifySection: some View {
        if store.result != nil {
            Section {
                measureRow("Ny verifiseringsmåling (\(store.session.verification.count))", done: store.session.verification.count >= 3) {
                    await store.measure(.verification, label: "Verifisering \(store.session.verification.count + 1)")
                }
                if let v = store.verified, let m = store.measured {
                    LabeledContent("Målt avvik", value: String(format: "%.1f → %.1f dB", store.rmsToTarget(m), store.rmsToTarget(v)))
                    ResponseChart(target: store.target, curves: [("Før", m, .gray), ("Etter (målt)", v, .green)])
                    Button("Nullstill verifisering") { store.session.verification = []; store.save() }
                }
            } header: { Text("5 · Still inn bilen og mål igjen") }
        }
    }

    // MARK: 6 Balanse

    private var balanceSection: some View {
        Section {
            measureRow("Bare venstre kanal", done: store.session.left != nil) { await store.measure(.left, label: "Venstre") }
            measureRow("Bare høyre kanal", done: store.session.right != nil) { await store.measure(.right, label: "Høyre") }
            if let b = store.balance {
                Text(abs(b) < 1 ? String(format: "Balansen er god (%.1f dB).", b)
                     : String(format: "%@ er %.1f dB sterkere. Flytt balansen mot %@ og mål igjen.",
                              b > 0 ? "Venstre" : "Høyre", abs(b), b > 0 ? "høyre" : "venstre"))
            }
        } header: { Text("6 · Balanse (valgfritt)") } footer: {
            Text("Mikrofonen der hodet ditt er. Krever stereo-avspilling (Bluetooth eller USB-filene for venstre/høyre).")
        }
    }

    // MARK: hjelpere

    private func measureRow(_ title: String, done: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: done ? "checkmark.circle.fill" : "mic.circle").foregroundStyle(done ? Color.green : Color.accentColor)
            }
        }
    }

    /// Min/maks for ett bånd. Viser profilens område hvis båndet ikke har eget, og lagrer som eget område.
    private func bandRange(_ k: Int, isMax: Bool) -> Binding<Double> {
        Binding(
            get: {
                let p = store.session.profile
                guard p.bands.indices.contains(k) else { return 0 }
                let r = p.range(p.bands[k])
                return isMax ? r.max : r.min
            },
            set: { v in
                guard store.session.profile.bands.indices.contains(k) else { return }
                if isMax { store.session.profile.bands[k].vmax = v } else { store.session.profile.bands[k].vmin = v }
            })
    }

    private func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(format: "%+.0f", v) : String(format: "%+.1f", v)
    }
}

struct ResponseChart: View {
    let target: [Double]
    let curves: [(String, [Double], Color)]

    private struct Pt: Identifiable { let id = UUID(); let series: String; let f: Double; let db: Double }

    private var points: [Pt] {
        let F = EQConst.freqs
        let sel: [Int] = F.indices.filter { F[$0] >= EQConst.fitLo && F[$0] <= EQConst.fitHi }
        var pts: [Pt] = []
        // Legg kurvene på målkurvens nivå
        for curve in curves {
            let c: [Double] = curve.1
            var sum = 0.0
            for i in sel { sum += target[i] - c[i] }
            let off: Double = sum / Double(sel.count)
            for i in stride(from: 0, to: F.count, by: 2) {
                pts.append(Pt(series: curve.0, f: F[i], db: c[i] + off))
            }
        }
        for i in stride(from: 0, to: F.count, by: 2) {
            pts.append(Pt(series: "Mål", f: F[i], db: target[i]))
        }
        return pts
    }

    var body: some View {
        let pts = points
        let names: [String] = curves.map { $0.0 } + ["Mål"]
        let colors: [Color] = curves.map { $0.2 } + [Color.orange]
        Chart(pts) {
            LineMark(x: .value("Hz", $0.f), y: .value("dB", $0.db))
                .foregroundStyle(by: .value("Kurve", $0.series))
        }
        .chartXScale(domain: 20.0...20000.0, type: .log)
        .chartYScale(domain: -20.0...15.0)
        .chartForegroundStyleScale(domain: names, range: colors)
        .frame(height: 220)
    }
}
