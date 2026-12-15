import SwiftUI

/// Holder nivåmåleren i gang mens arket er åpent.
@MainActor
final class LevelModel: ObservableObject {
    @Published var rms: Double = -90
    @Published var peak: Double = -90
    /// Toppen holdes litt, så den er lett å lese mens volumet justeres.
    @Published var hold: Double = -90
    @Published var micName: String = ""
    @Published var error: String?

    private let monitor = LevelMonitor()
    private var holdTime = Date.distantPast

    func start(store: Store, playSweep: Bool) {
        monitor.onLevel = { [weak self] r, p in self?.update(rms: r, peak: p) }
        do {
            let mic = try monitor.start(mode: store.mode, preferredMic: store.micID, playSweep: playSweep)
            micName = mic.name
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() { monitor.stop() }

    private func update(rms r: Double, peak p: Double) {
        rms = r
        peak = p
        let now = Date()
        if p >= hold || now.timeIntervalSince(holdTime) > 1.5 {
            hold = p
            holdTime = now
        }
    }
}

/// Nivåsjekk før måling: viser hvor kraftig mikrofonen tar opp, mens sweepen spilles i loop.
/// Grensene følger kontrollen i målingen: under −50 dBFS er for svakt, nær 0 dBFS er overstyrt.
struct LevelCheckView: View {
    @ObservedObject var store: Store
    @StateObject private var model = LevelModel()
    @State private var playSweep = true
    @Environment(\.dismiss) private var dismiss

    private static let lo: Double = -70

    private var verdict: (String, Color) {
        let p = model.hold
        if p < -50 { return ("For lavt – skru opp volumet", Color(cqHex: 0xF87171)) }
        if p < -30 { return ("Litt lavt – skru gjerne opp", CQ.warning) }
        if p < -6 { return ("Bra nivå", CQ.accent) }
        if p < -1 { return ("Høyt – skru litt ned", CQ.warning) }
        return ("Overstyrt – skru ned", Color(cqHex: 0xF87171))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text(store.mode == .phoneBluetooth
                     ? "Sweepen spilles i loop. Skru opp volumet i bilen til måleren står i det grønne feltet, og la volumet stå slik under alle målingene."
                     : "Start sweep-sporet fra USB-pinnen, og skru opp volumet i bilen til måleren står i det grønne feltet. La volumet stå slik under alle målingene.")
                    .font(.subheadline).foregroundStyle(CQ.muted)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(verdict.0).font(.title3.weight(.bold)).foregroundStyle(verdict.1)
                        Spacer()
                        Text(String(format: "%.0f dBFS", max(model.hold, -90)))
                            .font(.title3.weight(.semibold).monospacedDigit())
                            .foregroundStyle(CQ.text)
                    }
                    meter.frame(height: 28)
                    HStack {
                        Text("−70").font(.caption2.monospacedDigit()).foregroundStyle(CQ.muted)
                        Spacer()
                        Text("−30").font(.caption2.monospacedDigit()).foregroundStyle(CQ.muted)
                        Spacer()
                        Text("−6").font(.caption2.monospacedDigit()).foregroundStyle(CQ.muted)
                        Text("0 dBFS").font(.caption2.monospacedDigit()).foregroundStyle(CQ.muted)
                    }
                    if !model.micName.isEmpty {
                        Label(model.micName, systemImage: "mic.fill").font(.footnote).foregroundStyle(CQ.muted)
                    }
                }
                .cqCard()

                if store.mode == .phoneBluetooth {
                    Toggle("Spill sweep i loop", isOn: $playSweep)
                        .tint(CQ.accent)
                        .foregroundStyle(CQ.text)
                        .cqCard(padding: 14)
                }
                if let e = model.error {
                    Text(e).font(.footnote).foregroundStyle(Color(cqHex: 0xF87171))
                }
                Spacer()
            }
            .padding(20)
            .background(CQ.bg.ignoresSafeArea())
            .navigationTitle("Nivåsjekk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
            .onAppear { model.start(store: store, playSweep: playSweep) }
            .onDisappear { model.stop() }
            .onChange(of: playSweep) { _, on in model.start(store: store, playSweep: on) }
        }
        .preferredColorScheme(.dark)
    }

    private func x(_ db: Double, _ w: Double) -> Double {
        (min(max(db, Self.lo), 0) - Self.lo) / -Self.lo * w
    }

    private var meter: some View {
        GeometryReader { g in
            let w: Double = Double(g.size.width)
            let h: CGFloat = g.size.height
            let xLow: Double = x(-50, w), xOk: Double = x(-30, w), xHigh: Double = x(-6, w), xClip: Double = x(-1, w)
            let xPeak: Double = x(model.peak, w), xHold: Double = x(model.hold, w), xRms: Double = x(model.rms, w)
            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    Rectangle().fill(Color(cqHex: 0xF87171).opacity(0.18)).frame(width: CGFloat(xLow))
                    Rectangle().fill(CQ.warning.opacity(0.18)).frame(width: CGFloat(xOk - xLow))
                    Rectangle().fill(CQ.accent.opacity(0.22)).frame(width: CGFloat(xHigh - xOk))
                    Rectangle().fill(CQ.warning.opacity(0.18)).frame(width: CGFloat(xClip - xHigh))
                    Rectangle().fill(Color(cqHex: 0xF87171).opacity(0.25))
                }
                Rectangle().fill(verdict.1.opacity(0.85)).frame(width: CGFloat(xPeak))
                Rectangle().fill(CQ.text.opacity(0.5)).frame(width: 2, height: h).offset(x: CGFloat(xRms))
                Rectangle().fill(CQ.text).frame(width: 3, height: h).offset(x: CGFloat(max(xHold - 1.5, 0)))
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(.linear(duration: 0.08), value: model.peak)
        }
        .accessibilityElement()
        .accessibilityLabel("Nivå \(Int(model.hold)) dBFS. \(verdict.0)")
    }
}
