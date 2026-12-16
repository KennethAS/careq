import SwiftUI
import UniformTypeIdentifiers
import EQCore

/// Egen målkurve: punkter (frekvens, dB) som interpoleres i log-frekvens. Kan importeres fra fil.
struct TargetEditorView: View {
    @ObservedObject var store: Store
    @State private var showImporter = false

    private var points: [Curve.Point] { store.session.customTarget ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ResponseChart(target: store.target, curves: [], height: 160)
                    .cqCard()
                VStack(spacing: 0) {
                    ForEach(points.indices, id: \.self) { i in
                        if i > 0 { CQDivider() }
                        row(i)
                    }
                }
                .padding(.horizontal, 16)
                .background(CQ.surface)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(CQ.line, lineWidth: 1))
                HStack(spacing: 12) {
                    Button { addPoint() } label: { Label("Legg til punkt", systemImage: "plus") }
                        .buttonStyle(CQSecondaryButtonStyle())
                    Button { showImporter = true } label: { Label("Importer", systemImage: "square.and.arrow.down") }
                        .buttonStyle(CQSecondaryButtonStyle())
                }
                Button("Start på nytt fra standardkurven") {
                    let v = TargetPreset.standard.values(for: store.session.profile)
                    store.session.customTarget = Target.points(from: Target.db(bassBoost: v.bass, tiltPerOct: v.tilt))
                }
                .font(.footnote)
                CQFootnote("Kurven er flat utenfor første og siste punkt. Bare formen teller – nivået justeres automatisk. Importfila kan ha én linje «frekvens dB» per punkt, som en målkurve fra REW.")
            }
            .padding(20)
        }
        .background(CQ.bg.ignoresSafeArea())
        .navigationTitle("Egen målkurve")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.plainText, .text, .data]) { r in
            if case .success(let url) = r { store.importTarget(url) }
        }
    }

    private func row(_ i: Int) -> some View {
        HStack(spacing: 12) {
            TextField("Hz", value: hz(i), format: .number)
                .keyboardType(.decimalPad)
                .frame(width: 70)
                .foregroundStyle(CQ.text)
            Text("Hz").font(.caption).foregroundStyle(CQ.muted)
            Spacer()
            Stepper(value: db(i), in: -20...20, step: 0.5) {
                Text("\(CQ.db(points[i].db)) dB").font(.headline.monospacedDigit()).foregroundStyle(CQ.accent)
            }
            .fixedSize()
            Button(role: .destructive) { remove(i) } label: { Image(systemName: "minus.circle") }
                .disabled(points.count <= 2)
                .accessibilityLabel("Fjern punktet")
        }
        .padding(.vertical, 8)
    }

    private func hz(_ i: Int) -> Binding<Double> {
        Binding(get: { i < points.count ? points[i].hz : 0 },
                set: { v in
                    guard var p = store.session.customTarget, i < p.count, v >= 10, v <= 24000 else { return }
                    p[i].hz = v
                    store.session.customTarget = p.sorted { $0.hz < $1.hz }
                })
    }

    private func db(_ i: Int) -> Binding<Double> {
        Binding(get: { i < points.count ? points[i].db : 0 },
                set: { v in
                    guard var p = store.session.customTarget, i < p.count else { return }
                    p[i].db = v
                    store.session.customTarget = p
                })
    }

    private func addPoint() {
        var p = points
        // Nytt punkt midt i det største gapet (i oktaver), på kurvens nivå der.
        var best = 0, gap = 0.0
        for k in 1..<max(p.count, 1) where log2(p[k].hz / p[k - 1].hz) > gap { gap = log2(p[k].hz / p[k - 1].hz); best = k }
        guard best > 0 else { return }
        let hz = (p[best - 1].hz * p[best].hz).squareRoot().rounded()
        let db = ((p[best - 1].db + p[best].db) / 2 * 2).rounded() / 2
        p.insert(Curve.Point(hz: hz, db: db), at: best)
        store.session.customTarget = p
    }

    private func remove(_ i: Int) {
        guard var p = store.session.customTarget, p.count > 2, i < p.count else { return }
        p.remove(at: i)
        store.session.customTarget = p
    }
}
