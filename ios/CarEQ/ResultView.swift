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
        VStack(spacing: 0) {
            Stepper(value: $store.session.bassBoost, in: 0...12, step: 1) {
                stepperLabel("Bassløft i målkurven", "\(CQ.db(store.session.bassBoost)) dB")
            }
            .padding(.vertical, 10)
            CQDivider()
            Stepper(value: $store.session.tilt, in: 0...3, step: 0.5) {
                stepperLabel("Diskantfall", "\(CQ.db(store.session.tilt)) dB/okt")
            }
            .padding(.vertical, 10)
            Text("Juster etter smak. Lytt alltid selv – målkurven er et utgangspunkt.")
                .font(.footnote).foregroundStyle(CQ.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 6)
        }
        .cqCard(padding: 16)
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
                Text("Still inn og mål igjen").font(.headline).foregroundStyle(CQ.text)
                Spacer()
                Text("\(count) / 3").font(.footnote.monospacedDigit()).foregroundStyle(count >= 3 ? CQ.accent : CQ.muted)
            }
            Text("Still glidebryterne som over, og mål 3 ganger der hodet ditt er.")
                .font(.footnote).foregroundStyle(CQ.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await store.measure(.verification, label: "Verifisering \(count + 1)") }
            } label: {
                Label("Ny verifiseringsmåling", systemImage: "mic")
            }
            .buttonStyle(CQSecondaryButtonStyle())
            if let v = store.verified {
                HStack {
                    Text("Målt avvik").font(.footnote).foregroundStyle(CQ.muted)
                    Spacer()
                    Text(String(format: "%.1f → %.1f dB", store.rmsToTarget(m), store.rmsToTarget(v)))
                        .font(.headline.monospacedDigit()).foregroundStyle(CQ.text)
                }
                ResponseChart(target: store.target, curves: [("Før", m, CQ.measured), ("Etter (målt)", v, CQ.accent)])
                Button("Nullstill verifisering", role: .destructive) {
                    store.session.verification = []
                    store.save()
                }
                .font(.footnote)
            }
        }
        .cqCard()
    }
}
