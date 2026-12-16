import SwiftUI
import Charts
import EQCore

/// Historikk: tidligere måleøkter, «lær EQ-en» og romskanninger, med utvikling over tid.
struct HistoryView: View {
    @ObservedObject var store: Store
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "Alle", measurement = "Målinger", calibration = "Lær EQ", scan = "Skann"
        var id: String { rawValue }
        var kind: HistoryEntry.Kind? {
            switch self {
            case .all: return nil
            case .measurement: return .measurement
            case .calibration: return .calibration
            case .scan: return .scan
            }
        }
    }

    private var entries: [HistoryEntry] {
        guard let k = filter.kind else { return store.history }
        return store.history.filter { $0.kind == k }
    }

    /// Målinger for gjeldende profil, eldste først, til trendgrafen.
    private var trend: [HistoryEntry] {
        store.history
            .filter { $0.kind == .measurement && $0.profileKey == store.session.profile.key && $0.rmsAfter != nil }
            .sorted { $0.date < $1.date }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Vis", selection: $filter) {
                        ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                if trend.count >= 2 && (filter == .all || filter == .measurement) {
                    Section {
                        TrendChart(entries: trend, title: store.session.profile.title)
                    }
                    .listRowBackground(CQ.surface)
                }

                Section {
                    if entries.isEmpty {
                        Text("Ingen økter ennå. Målinger, «lær EQ-en» og skanninger dukker opp her etter hvert.")
                            .font(.subheadline)
                            .foregroundStyle(CQ.muted)
                    }
                    ForEach(entries) { e in
                        NavigationLink {
                            HistoryDetailView(entry: e)
                        } label: {
                            HistoryRow(entry: e)
                        }
                    }
                    .onDelete { idx in
                        let ids = Set(idx.map { entries[$0].id })
                        store.deleteHistory(ids)
                    }
                }
                .listRowBackground(CQ.surface)
            }
            .scrollContentBackground(.hidden)
            .background(CQ.bg.ignoresSafeArea())
            .navigationTitle("Historikk")
        }
    }
}

private struct HistoryRow: View {
    let entry: HistoryEntry

    private var color: Color {
        switch entry.kind {
        case .measurement: return CQ.accent
        case .calibration: return CQ.violet
        case .scan: return CQ.amber
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.kind.symbol)
                .foregroundStyle(color)
                .frame(width: 40, height: 40)
                .background(Color(cqHex: 0x1A232D), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(entry.kind.title).font(.body.weight(.semibold)).foregroundStyle(CQ.text)
                    Spacer()
                    Text(entry.date.formatted(.dateTime.day().month(.abbreviated)))
                        .font(.footnote).foregroundStyle(CQ.muted)
                }
                Text("\(entry.profileTitle) · \(entry.summary)")
                    .font(.footnote).foregroundStyle(Color(cqHex: 0xA9B6C4))
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Avvik etter EQ over tid for gjeldende profil.
private struct TrendChart: View {
    let entries: [HistoryEntry]
    let title: String

    private var change: Double? {
        guard let a = entries.first?.rmsAfter, let b = entries.last?.rmsAfter else { return nil }
        return b - a
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(title) · avvik etter EQ").font(.footnote).foregroundStyle(CQ.muted)
                Spacer()
                if let c = change {
                    Text(String(format: "%+.1f dB", c))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(c <= 0 ? CQ.accent : CQ.warning)
                }
            }
            Chart(entries) { e in
                AreaMark(x: .value("Dato", e.date), y: .value("dB", e.rmsAfter ?? 0))
                    .foregroundStyle(LinearGradient(colors: [CQ.accent.opacity(0.3), CQ.accent.opacity(0)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Dato", e.date), y: .value("dB", e.rmsAfter ?? 0))
                    .foregroundStyle(CQ.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                PointMark(x: .value("Dato", e.date), y: .value("dB", e.rmsAfter ?? 0))
                    .foregroundStyle(CQ.accent)
            }
            .chartYAxis {
                AxisMarks { _ in
                    AxisGridLine().foregroundStyle(CQ.line)
                    AxisValueLabel().foregroundStyle(CQ.muted)
                }
            }
            .chartXAxis {
                AxisMarks { _ in
                    AxisValueLabel().foregroundStyle(CQ.muted)
                }
            }
            .frame(height: 120)
        }
        .padding(.vertical, 6)
    }
}

/// Detaljer for én oppføring: kurven og verdiene slik de var da.
struct HistoryDetailView: View {
    let entry: HistoryEntry

    private var positionsNote: String? {
        guard let p = entry.positions else { return nil }
        var s = "\(p) posisjoner rundt hodet."
        if let v = entry.rmsVerified { s += String(format: " Målt avvik etter innstilling: %.1f dB.", v) }
        if let t = entry.targetName { s += " Målkurve: \(t)." }
        return s
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    CQOverline(entry.kind.title)
                    Text(entry.profileTitle).font(.title2.weight(.semibold)).foregroundStyle(CQ.text)
                    Text(entry.date.formatted(date: .long, time: .shortened)).font(.subheadline).foregroundStyle(CQ.muted)
                }
                Text(entry.summary).foregroundStyle(CQ.text).cqCard()
                if let m = entry.measured, let x = entry.expected, let t = entry.target {
                    if let v = entry.verified {
                        ResponseChart(target: t, curves: [("Før", m, CQ.measured), ("Forventet", x, CQ.violet),
                                                          ("Etter (målt)", v, CQ.accent)])
                            .cqCard()
                    } else {
                        ResponseChart(target: t, curves: [("Målt", m, CQ.measured), ("Med EQ", x, CQ.accent)])
                            .cqCard()
                    }
                }
                if let names = entry.bandNames, let values = entry.values, names.count == values.count {
                    VStack(spacing: 0) {
                        ForEach(names.indices, id: \.self) { i in
                            if i > 0 { CQDivider() }
                            HStack {
                                Text(names[i]).foregroundStyle(CQ.text)
                                Spacer()
                                Text(CQ.db(values[i])).font(.headline.monospacedDigit()).foregroundStyle(CQ.accent)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                        }
                    }
                    .background(CQ.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(CQ.line, lineWidth: 1))
                }
                if let note = positionsNote {
                    CQFootnote(note)
                }
            }
            .padding(20)
        }
        .background(CQ.bg.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}
