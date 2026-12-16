import SwiftUI
import EQCore
import RoomEQ

/// Måling-fanen: profil, bilen sett ovenfra med målepunkter, stegene og den store måleknappen.
struct MeasureView: View {
    @ObservedObject var store: Store
    @Binding var showScanner: Bool
    @Binding var showPlan: Bool
    var openLearn: () -> Void

    @State private var showSettings = false
    @State private var showResult = false

    private var profile: EQProfile { store.session.profile }
    private var positions: Int { store.session.positions.count }
    private var bandsLearned: Int { profile.bands.filter { $0.measuredShapePerStep != nil }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    MicPicker(store: store)
                    if profile.room {
                        if store.showRoom { PlacementCard(store: store, showScanner: $showScanner, showPlan: $showPlan) }
                    } else {
                        heroCard
                    }
                    progress
                    steps
                    balanceCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(CQ.bg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) { measureButton }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showResult) { ResultView(store: store) }
            .sheet(isPresented: $showSettings) { SettingsView(store: store) }
        }
    }

    // MARK: topp

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                CQOverline("Profil")
                Menu {
                    Picker("Profil", selection: $store.carKey) {
                        ForEach(store.availableProfiles) { Text($0.title).tag($0.key) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(profile.title)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(CQ.text)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Image(systemName: "chevron.down")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(CQ.muted)
                    }
                }
            }
            Spacer()
            Button { showSettings = true } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color(cqHex: 0xC5D1DE))
                    .frame(width: 44, height: 44)
                    .background(CQ.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CQ.line, lineWidth: 1))
            }
            .accessibilityLabel("Innstillinger")
        }
    }

    // MARK: bilen

    private var heroCard: some View {
        ZStack(alignment: .topLeading) {
            CQGridBackground()
            CQCarDiagram(measured: positions)
                .padding(.vertical, 16)
            HStack(spacing: 6) {
                Circle().fill(CQ.amber).frame(width: 8, height: 8)
                Text("Høyttalere")
                Circle().fill(CQ.accent).frame(width: 8, height: 8).padding(.leading, 8)
                Text("Målepunkter")
            }
            .font(.caption)
            .foregroundStyle(CQ.muted)
            .padding(16)
            VStack(alignment: .leading, spacing: 2) {
                Spacer()
                Text(positions < 5 ? "Neste punkt" : "Målt")
                    .font(.caption).foregroundStyle(CQ.muted)
                Text(positions < 5 ? "\(positions + 1) av 5 rundt hodet" : "\(positions) punkter rundt hodet")
                    .font(.headline).foregroundStyle(CQ.text)
            }
            .padding(16)
        }
        .frame(height: 260)
        .frame(maxWidth: .infinity)
        .background(CQ.surface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(CQ.line, lineWidth: 1))
    }

    // MARK: steg

    private var progress: some View {
        let learn: Double = profile.bands.isEmpty ? 0 : Double(bandsLearned) / Double(profile.bands.count)
        let pos: Double = Double(positions) / 5
        let res: Double = store.result == nil ? 0 : 1
        let ver: Double = Double(store.session.verification.count) / 3
        let bal: Double = store.balance == nil ? 0 : 1
        return CQSegments(progress: [learn, pos, res, ver, bal])
    }

    private var steps: some View {
        VStack(spacing: 0) {
            Button(action: openLearn) {
                CQStepRow(title: profile.room ? "EQ-en er lært" : "Bilens EQ er lært",
                          detail: "\(bandsLearned) / \(profile.bands.count)",
                          status: profile.allBandsMeasured ? .done : .todo, chevron: true)
            }
            CQDivider()
            CQStepRow(title: "Mål rundt hodet", detail: "\(positions) målt",
                      status: positions >= 5 ? .done : .active)
            if positions > 0 {
                Button(role: .destructive) {
                    store.session.positions.removeLast()
                    store.save()
                } label: {
                    Text("Fjern siste posisjon")
                        .font(.footnote)
                        .foregroundStyle(Color(cqHex: 0xF87171))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 50)
                        .padding(.bottom, 10)
                }
            }
            CQDivider()
            Button { showResult = true } label: {
                CQStepRow(title: "Anbefalt EQ og mål igjen",
                          detail: store.result == nil ? nil : "\(store.session.verification.count) / 3",
                          status: store.result == nil ? .todo : (store.session.verification.count >= 3 ? .done : .active),
                          chevron: store.result != nil)
            }
            .disabled(store.result == nil)
        }
        .background(CQ.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(CQ.line, lineWidth: 1))
        .buttonStyle(.plain)
    }

    // MARK: balanse

    private var balanceCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Balanse").font(.headline).foregroundStyle(CQ.text)
                Text("valgfritt").font(.footnote).foregroundStyle(CQ.muted)
            }
            HStack(spacing: 10) {
                channelButton("Venstre", done: store.session.left != nil) { await store.measure(.left, label: "Venstre") }
                channelButton("Høyre", done: store.session.right != nil) { await store.measure(.right, label: "Høyre") }
            }
            if let b = store.balance {
                Text(abs(b) < 1 ? String(format: "Balansen er god (%.1f dB).", b)
                     : String(format: "%@ er %.1f dB sterkere. Flytt balansen mot %@ og mål igjen.",
                              b > 0 ? "Venstre" : "Høyre", abs(b), b > 0 ? "høyre" : "venstre"))
                    .font(.subheadline)
                    .foregroundStyle(abs(b) < 1 ? CQ.accent : CQ.warning)
            }
            Text("Mikrofonen der hodet ditt er. Krever stereo-avspilling (Bluetooth eller USB-filene for venstre/høyre).")
                .font(.footnote).foregroundStyle(CQ.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .cqCard()
    }

    private func channelButton(_ title: String, done: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Label(title, systemImage: done ? "checkmark.circle.fill" : "mic")
        }
        .buttonStyle(CQSecondaryButtonStyle())
    }

    // MARK: måleknapp

    private var measureButton: some View {
        Button {
            Task { await store.measure(.position, label: "Posisjon \(positions + 1)") }
        } label: {
            Label("Mål posisjon \(positions + 1)", systemImage: "mic.fill")
        }
        .buttonStyle(CQPrimaryButtonStyle())
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(CQ.bg.opacity(0.92))
    }
}

/// Valg av mikrofon. «Automatisk» bruker en ekstern mikrofon (USB) når den er tilkoblet, ellers telefonens egen.
struct MicPicker: View {
    @ObservedObject var store: Store
    @State private var showLevel = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                menu
                Button { showLevel = true } label: {
                    Image(systemName: "waveform")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CQ.accent)
                        .frame(width: 44, height: 44)
                        .background(CQ.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CQ.line, lineWidth: 1))
                }
                .accessibilityLabel("Sjekk nivået")
            }
            if store.activeMic?.isBuiltIn == true {
                if store.phoneCalibration != nil {
                    Text("Telefonens mikrofon er kalibrert mot UMIK-1.")
                        .font(.caption).foregroundStyle(CQ.muted)
                        .padding(.horizontal, 4)
                } else {
                    Text("Telefonens egen mikrofon er ikke kalibrert, så svaret blir grovere. Koble til UMIK-1, eller kalibrer telefonen mot den under Innstillinger.")
                        .font(.caption).foregroundStyle(CQ.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
        }
        .sheet(isPresented: $showLevel) { LevelCheckView(store: store) }
    }

    private var menu: some View {
            Menu {
                Picker("Mikrofon", selection: $store.micID) {
                    Text("Automatisk").tag(String?.none)
                    ForEach(store.mics) { m in
                        Text(m.name).tag(String?.some(m.id))
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: store.activeMic?.isBuiltIn == true ? "iphone" : "mic.fill")
                        .foregroundStyle(CQ.accent)
                    Text(store.activeMic?.name ?? "Ingen mikrofon")
                        .foregroundStyle(CQ.text)
                        .lineLimit(1)
                    if store.micID == nil {
                        Text("auto").font(.caption).foregroundStyle(CQ.muted)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(CQ.muted)
                }
                .font(.subheadline)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(CQ.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(CQ.line, lineWidth: 1))
            }
            .accessibilityLabel("Mikrofon")
    }
}

/// Plassering i stua (eksperimentelt): skanning, rommål og rangering av oppsett.
struct PlacementCard: View {
    @ObservedObject var store: Store
    @Binding var showScanner: Bool
    @Binding var showPlan: Bool
    @State private var setupName = "Oppsett A"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Plassering").font(.headline).foregroundStyle(CQ.text)
                Text("eksperimentelt").font(.footnote).foregroundStyle(CQ.muted)
            }
            if RoomScanSupport.isSupported {
                Button(store.session.scan == nil ? "Skann rommet (LiDAR) …" : "Skann rommet på nytt …") { showScanner = true }
                    .buttonStyle(CQSecondaryButtonStyle())
            }
            if store.session.scan != nil {
                Button("Plantegning: plasser høyttalere og lytter") { showPlan = true }
                    .buttonStyle(CQSecondaryButtonStyle())
            }
            HStack {
                Text("Rom (m)")
                Spacer()
                TextField("L", value: $store.session.roomLength, format: .number).frame(width: 50)
                TextField("B", value: $store.session.roomWidth, format: .number).frame(width: 50)
                TextField("H", value: $store.session.roomHeight, format: .number).frame(width: 50)
            }
            .keyboardType(.decimalPad)
            numberRow("Høyttaler–frontvegg", $store.session.speakerWall)
            numberRow("Høyttaler–sidevegg", $store.session.sideWall)
            numberRow("Hode–bakvegg", $store.session.listenerWall)
            ForEach(store.roomAdvice, id: \.self) { Text($0).font(.footnote).foregroundStyle(CQ.muted) }
            HStack {
                TextField("Navn på oppsett", text: $setupName)
                Button("Mål") {
                    let n = setupName.trimmingCharacters(in: .whitespaces)
                    guard !n.isEmpty else { return }
                    Task { await store.measure(.setup(n), label: n) }
                }
                .font(.body.weight(.semibold))
            }
            let ranked = store.rankedSetups
            ForEach(Array(ranked.enumerated()), id: \.offset) { i, item in
                setupRow(rank: i, setup: item.0, score: item.1)
            }
            Text("Mål 3–5 punkter rundt lyttehodet for hvert oppsett (høyttaler- eller sofaplassering), med bass/diskant på 0. Lavest bass-avvik vinner – det er det tonekontrollene ikke kan rette.")
                .font(.footnote).foregroundStyle(CQ.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(CQ.text)
        .cqCard()
    }

    private func numberRow(_ title: String, _ value: Binding<Double?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("m", value: value, format: .number).frame(width: 60).multilineTextAlignment(.trailing)
        }
        .keyboardType(.decimalPad)
    }

    private func setupRow(rank: Int, setup: Setup, score: PlacementScore) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(rank == 0 ? "★ " : "")\(setup.name) (\(setup.positions.count) målinger)").font(.headline)
                Text(String(format: "Bass-avvik %.1f dB · dypeste hakk %.0f dB ved %.0f Hz · variasjon %.1f dB",
                            score.bassRMS, score.worstNull, score.worstNullHz, score.spread))
                    .font(.footnote).foregroundStyle(CQ.muted)
            }
            Spacer()
            Button(role: .destructive) {
                store.session.setups.removeAll { $0.id == setup.id }
                store.save()
            } label: {
                Image(systemName: "trash").foregroundStyle(Color(cqHex: 0xF87171)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Slett \(setup.name)")
        }
    }
}
