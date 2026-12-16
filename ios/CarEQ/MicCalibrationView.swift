import SwiftUI
import EQCore

/// Egen kalibrering av telefonens mikrofon: mål med UMIK-1 og med telefonen på samme plass, og lagre
/// forskjellen. Etterpå blir målinger med bare telefonen mye nærmere UMIK-1 i bass og diskant.
struct MicCalibrationView: View {
    @ObservedObject var store: Store

    private var hasUSB: Bool { store.mics.contains { $0.isUSB } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusCard
                stepCard(number: 1, title: "Mål med UMIK-1",
                         text: "Fest UMIK-1 på et fast sted, pekende mot taket (f.eks. ved nakkestøtten). Mål 2–3 ganger uten å flytte den.",
                         count: store.micCalReference.count, button: "Mål med UMIK-1",
                         disabled: !hasUSB || store.calibration == nil,
                         hint: store.calibration == nil ? "Importer kalibreringsfila til UMIK-1 under Innstillinger først."
                             : (hasUSB ? nil : "Koble til UMIK-1.")) {
                    await store.measure(.micReference, label: "Kalibrering UMIK-1 \(store.micCalReference.count + 1)")
                }
                stepCard(number: 2, title: "Mål med telefonen",
                         text: "Legg telefonen slik at mikrofonen i bunnen er der UMIK-1 var, og mål like mange ganger. Ikke endre volumet. UMIK-1 kan gjerne være koblet til – appen bruker telefonens mikrofon her.",
                         count: store.micCalTest.count, button: "Mål med telefonen",
                         disabled: store.micCalReference.isEmpty, hint: nil) {
                    await store.measure(.micTest, label: "Kalibrering telefon \(store.micCalTest.count + 1)")
                }
                if let c = store.micCalPreview {
                    resultCard(c)
                }
                CQFootnote("Kalibreringen gjelder denne telefonen og trekkes fra alle målinger med telefonens egen mikrofon. Den lagres bare på telefonen. Mål gjerne på nytt med sweepen spilt i bilen du skal måle i.")
            }
            .padding(20)
        }
        .background(CQ.bg.ignoresSafeArea())
        .navigationTitle("Kalibrer telefonens mikrofon")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(store.busy != nil)
        .overlay { CQBusyOverlay(store: store) }
        .onAppear { store.refreshMics() }
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            Image(systemName: store.phoneCalibration == nil ? "iphone" : "checkmark.seal.fill")
                .font(.title2).foregroundStyle(store.phoneCalibration == nil ? CQ.muted : CQ.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(store.phoneCalibration == nil ? "Ikke kalibrert" : "Kalibrert mot UMIK-1")
                    .font(.headline).foregroundStyle(CQ.text)
                if let d = store.phoneCalibrationDate {
                    Text(d.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(CQ.muted)
                }
            }
            Spacer()
            if store.phoneCalibration != nil {
                Button("Slett", role: .destructive) { store.deletePhoneCalibration() }.font(.footnote)
            }
        }
        .cqCard()
    }

    private func stepCard(number: Int, title: String, text: String, count: Int, button: String,
                          disabled: Bool, hint: String?, action: @escaping () async -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(number). \(title)").font(.headline).foregroundStyle(CQ.text)
                Spacer()
                Text("\(count) målt").font(.footnote.monospacedDigit()).foregroundStyle(count > 0 ? CQ.accent : CQ.muted)
            }
            Text(text).font(.footnote).foregroundStyle(CQ.muted).fixedSize(horizontal: false, vertical: true)
            if let hint {
                Text(hint).font(.caption).foregroundStyle(CQ.warning)
            }
            Button { Task { await action() } } label: { Label(button, systemImage: "mic") }
                .buttonStyle(CQSecondaryButtonStyle())
                .disabled(disabled)
        }
        .cqCard()
    }

    private func resultCard(_ c: [Double]) -> some View {
        let zero = [Double](repeating: 0, count: c.count)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Telefonens avvik fra UMIK-1").font(.headline).foregroundStyle(CQ.text)
            ResponseChart(target: zero, curves: [("Telefonen", c, CQ.accent)], height: 170, showTarget: false)
            Text("Under 0 = telefonen tar opp svakere enn UMIK-1 der. Bare formen lagres; nivået ved 200 Hz–2 kHz settes til 0 dB, og korreksjonen begrenses til ±15 dB.")
                .font(.caption).foregroundStyle(CQ.muted).fixedSize(horizontal: false, vertical: true)
            if store.micCalReference.count != store.micCalTest.count {
                Text("Tips: mål like mange ganger med hver mikrofon.").font(.caption).foregroundStyle(CQ.warning)
            }
            Button { store.savePhoneCalibration() } label: { Label("Lagre kalibreringen", systemImage: "checkmark") }
                .buttonStyle(CQPrimaryButtonStyle())
            Button("Forkast målingene", role: .destructive) { store.resetMicCal() }.font(.footnote)
        }
        .cqCard()
    }
}
