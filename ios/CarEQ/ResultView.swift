import SwiftUI
import EQCore

/// Anbefalt EQ: avvik, kurve, glidebryterne slik de skal stå i bilen, målkurve-justering og verifisering.
struct ResultView: View {
    @ObservedObject var store: Store

    private var profile: EQProfile { store.session.profile }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let res = store.result, let m = store.measured {
                    if !profile.allBandsMeasured {
                        Label("Båndene er ikke målt – resultatet er usikkert.", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(CQ.warning)
                            .cqCard(padding: 14)
                    }
                    chartCard(res, m)
                    VStack(alignment: .leading, spacing: 12) {
                        Text(profile.room ? "Still tonekontrollene slik" : "Still glidebryterne i bilen slik")
                            .font(.footnote).foregroundStyle(CQ.muted)
                        CQFaderBank(profile: profile, values: res.values)
                    }
                    .cqCard()
                    targetCard
                    verifyCard(m)
                } else {
                    Text("Mål minst én posisjon først.")
                        .foregroundStyle(CQ.muted)
                        .cqCard()
                }
            }
            .padding(20)
        }
        .background(CQ.bg.ignoresSafeArea())
        .navigationTitle("Anbefalt EQ")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func chartCard(_ res: FitResult, _ m: [Double]) -> some View {
        let offset: Double = res.levelOffset
        let expected: [Double] = res.corrected.map { $0 + offset }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Avvik fra målkurven").font(.footnote).foregroundStyle(CQ.muted)
                Spacer()
                rmsText(res.rmsBefore, res.rmsAfter)
            }
            .font(.title2.weight(.bold).monospacedDigit())
            ResponseChart(target: store.target, curves: [("Målt", m, CQ.measured), ("Med EQ", expected, CQ.accent)])
        }
        .cqCard()
    }

    private func rmsText(_ before: Double, _ after: Double) -> Text {
        let a: Text = Text(String(format: "%.1f", before)).foregroundColor(CQ.muted)
        let arrow: Text = Text(" → ").foregroundColor(CQ.text)
        let b: Text = Text(String(format: "%.1f dB", after)).foregroundColor(CQ.accent)
        return a + arrow + b
    }

    private var targetCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Målkurve").font(.footnote).foregroundStyle(CQ.muted)
                .padding(.bottom, 8)
            Picker("Målkurve", selection: targetChoice) {
                ForEach(TargetPreset.allCases) { p in
                    Text(p.title).tag(Store.TargetChoice.preset(p))
                }
                Text("Egen").tag(Store.TargetChoice.custom)
            }
            .pickerStyle(.segmented)
            .padding(.bottom, 6)
            if store.targetChoice == .custom {
                NavigationLink {
                    TargetEditorView(store: store)
                } label: {
                    HStack {
                        stepperLabel("Egen målkurve", "\(store.session.customTarget?.count ?? 0) punkter")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(CQ.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, 10)
            } else {
                Stepper(value: $store.session.bassBoost, in: -3...12, step: 1) {
                    stepperLabel("Bassløft i målkurven", "\(CQ.db(store.session.bassBoost)) dB")
                }
                .padding(.vertical, 10)
                CQDivider()
                Stepper(value: $store.session.tilt, in: 0...3, step: 0.5) {
                    stepperLabel("Diskantfall", "\(CQ.db(store.session.tilt)) dB/okt")
                }
                .padding(.vertical, 10)
            }
            Text(targetHelp)
                .font(.footnote).foregroundStyle(CQ.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 6)
        }
        .cqCard(padding: 16)
    }

    private var targetChoice: Binding<Store.TargetChoice> {
        Binding(get: { store.targetChoice }, set: { store.chooseTarget($0) })
    }

    private var targetHelp: String {
        switch store.targetChoice {
        case .preset(.standard): return "Standard: bassløft og diskantfall som passer de fleste i \(profile.room ? "stue" : "bil"). Juster etter smak – lytt alltid selv."
        case .preset(.flat): return "Flat: nøytral, uten bassløft og diskantfall. Låter ofte tynt og skarpt i bil."
        case .preset(.littBass): return "Litt bass: halvparten av standard bassløft og diskantfall."
        case .adjusted: return "Justert: egne verdier for bassløft og diskantfall."
        case .custom: return "Egen: tegn kurven punkt for punkt, eller importer en målkurve (frekvens dB per linje, f.eks. fra REW)."
        }
    }

    private func stepperLabel(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(CQ.muted)
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(CQ.text)
        }
    }

    private func verifyCard(_ m: [Double]) -> some View {
        let count = store.session.verification.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Før og etter").font(.headline).foregroundStyle(CQ.text)
                Spacer()
                Text("\(count) / 3").font(.footnote.monospacedDigit()).foregroundStyle(count >= 3 ? CQ.accent : CQ.muted)
            }
            Text(profile.room
                 ? "Still tonekontrollene som over, og mål 3 ganger der du sitter. Ikke endre volumet."
                 : "Still glidebryterne som over, og mål 3 ganger der hodet ditt er. Ikke endre volumet.")
                .font(.footnote).foregroundStyle(CQ.muted)
                .fixedSize(horizontal: false, vertical: true)
            if store.verificationIsStale {
                staleWarning
            }
            Button {
                Task { await store.measure(.verification, label: "Etter \(count + 1)") }
            } label: {
                Label(store.verificationIsStale ? "Mål etter på nytt" : "Mål etter", systemImage: "mic")
            }
            .buttonStyle(CQSecondaryButtonStyle())
            if let v = store.verified, !store.verificationIsStale {
                afterResult(m, v)
            }
        }
        .cqCard()
    }

    private var staleWarning: some View {
        let names = profile.bands.map { CQ.shortBandName($0.name) }
        let used = store.session.verificationValues ?? []
        let text = zip(names, used).map { "\($0) \(CQ.db($1))" }.joined(separator: ", ")
        return Label("Anbefalingen er endret etter at du målte. Målingene du har gjelder \(text). Still inn de nye verdiene og mål på nytt.",
                     systemImage: "exclamationmark.triangle.fill")
            .font(.footnote).foregroundStyle(CQ.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func afterResult(_ m: [Double], _ v: [Double]) -> some View {
        let expected: Double? = store.result?.rmsAfter
        HStack(alignment: .firstTextBaseline) {
            Text("Avvik fra målkurven").font(.footnote).foregroundStyle(CQ.muted)
            Spacer()
            rmsText(store.rmsToTarget(m), store.rmsToTarget(v)).font(.headline.monospacedDigit())
        }
        if let e = expected {
            Text(String(format: "Forventet med EQ: %.1f dB", e))
                .font(.caption).foregroundStyle(CQ.muted)
        }
        if let res = store.result {
            let offset: Double = res.levelOffset
            let x: [Double] = res.corrected.map { $0 + offset }
            ResponseChart(target: store.target, curves: [("Før", m, CQ.measured), ("Forventet", x, CQ.violet),
                                                         ("Etter (målt)", v, CQ.accent)])
        }
        if let rows = store.beforeAfterOctaves, !rows.isEmpty {
            octaveTable(rows)
        }
        Button("Nullstill etter-målingene", role: .destructive) {
            store.session.verification = []
            store.session.verificationValues = nil
            store.save()
        }
        .font(.footnote)
    }

    /// Avvik per oktav før og etter (+ = for sterkt). Grønn når etter er nærmere målkurven.
    private func octaveTable(_ rows: [(hz: Double, before: Double, after: Double)]) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text("Oktav").frame(maxWidth: .infinity, alignment: .leading)
                Text("Før").frame(width: 60, alignment: .trailing)
                Text("Etter").frame(width: 60, alignment: .trailing)
            }
            .font(.caption).foregroundStyle(CQ.muted)
            ForEach(rows.indices, id: \.self) { i in
                octaveRow(rows[i])
            }
            Text("Avvik fra målkurven i dB, + betyr for sterkt.")
                .font(.caption2).foregroundStyle(CQ.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func octaveRow(_ r: (hz: Double, before: Double, after: Double)) -> some View {
        let name: String = r.hz >= 1000 ? "\(Int(r.hz / 1000)) kHz" : "\(Int(r.hz)) Hz"
        let better: Bool = abs(r.after) <= abs(r.before)
        return HStack {
            Text(name).foregroundStyle(CQ.text).frame(maxWidth: .infinity, alignment: .leading)
            Text(String(format: "%+.1f", r.before)).foregroundStyle(CQ.muted).frame(width: 60, alignment: .trailing)
            Text(String(format: "%+.1f", r.after)).foregroundStyle(better ? CQ.accent : CQ.warning)
                .frame(width: 60, alignment: .trailing)
        }
        .font(.footnote.monospacedDigit())
    }
}
