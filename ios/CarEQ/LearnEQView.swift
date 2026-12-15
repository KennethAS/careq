import SwiftUI
import UniformTypeIdentifiers
import EQCore

/// «Lær bilens EQ»: referanse og ett bånd om gangen, med mikrofonen helt i ro.
/// Appen lærer da hva hver glidebryter gjør i akkurat denne bilen.
struct LearnEQView: View {
    @ObservedObject var store: Store
    @State private var showCalImporter = false
    @State private var confirmReset = false

    private var profile: EQProfile { store.session.profile }
    private var learned: Int { profile.bands.filter { $0.measuredShapePerStep != nil }.count }
    private var earlier: [HistoryEntry] {
        store.history.filter { $0.kind == .calibration && $0.profileKey == profile.key }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(profile.room
                         ? "Appen måler hva bass- og diskantkontrollen gjør i akkurat ditt rom. Gjøres én gang."
                         : "Appen måler hva hver glidebryter gjør i akkurat din bil. Gjøres én gang per bil.")
                        .font(.subheadline).foregroundStyle(CQ.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    MicPicker(store: store)
                    statusCard
                    bandsCard
                    CQFootnote(profile.room
                        ? "Slå på Tone Controls i BluOS (bass og diskant på 0) før du måler – bryteren endrer nivået. Ikke endre volumet underveis."
                        : "Mikrofonen står helt i ro på samme sted (f.eks. teipet til nakkestøtten) under alle disse målingene. Ikke endre volumet. Uten dette brukes grove gjetninger.")
                    if store.session.reference != nil || learned > 0 {
                        Button(role: .destructive) { confirmReset = true } label: {
                            Label("Nullstill og lær på nytt", systemImage: "arrow.counterclockwise")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Color(cqHex: 0xF87171))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(CQ.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(cqHex: 0xF87171).opacity(0.4), lineWidth: 1))
                        }
                        .confirmationDialog("Nullstille det appen har lært om EQ-en?", isPresented: $confirmReset, titleVisibility: .visible) {
                            Button("Nullstill referanse og bånd", role: .destructive) { store.resetLearning() }
                        } message: {
                            Text("Referansen og alle båndmålingene slettes. Posisjonsmålingene rundt hodet beholdes, og historikken er uendret.")
                        }
                    }
                    if !earlier.isEmpty { earlierCard }
                }
                .padding(20)
            }
            .background(CQ.bg.ignoresSafeArea())
            .navigationTitle(profile.room ? "Lær EQ-en" : "Lær bilens EQ")
            .fileImporter(isPresented: $showCalImporter, allowedContentTypes: [.plainText, .text, .data]) { r in
                if case .success(let url) = r { store.importCalibration(url) }
            }
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "slider.vertical.3")
                    .font(.title3)
                    .foregroundStyle(CQ.accent)
                    .frame(width: 44, height: 44)
                    .background(CQ.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.allBandsMeasured ? "\(profile.title) er lært" : "\(learned) av \(profile.bands.count) bånd lært")
                        .font(.headline).foregroundStyle(CQ.text)
                    Text(store.session.reference == nil ? "Start med referansen (alt på 0)." : "Referansen er målt.")
                        .font(.footnote).foregroundStyle(CQ.muted)
                }
            }
            Button {
                showCalImporter = true
            } label: {
                Label(store.calibrationName.map { "Kalibrering: \($0)" } ?? "Importer UMIK-1-kalibreringsfil …",
                      systemImage: store.calibrationName == nil ? "square.and.arrow.down" : "checkmark.seal")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .buttonStyle(CQSecondaryButtonStyle())
        }
        .cqCard()
    }

    private var bandsCard: some View {
        VStack(spacing: 0) {
            measureRow(title: "Referanse", detail: "alt på 0", done: store.session.reference != nil, shape: nil) {
                await store.measure(.reference, label: "Referanse")
            }
            ForEach(Array(profile.bands.enumerated()), id: \.offset) { k, band in
                CQDivider()
                measureRow(title: band.name,
                           detail: "på \(CQ.db(profile.range(band).max)), resten 0",
                           done: band.measuredShapePerStep != nil,
                           shape: profile.shape(band)) {
                    await store.measure(.band(k), label: band.name)
                }
                .disabled(store.session.reference == nil)
            }
        }
        .background(CQ.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(CQ.line, lineWidth: 1))
    }

    private func measureRow(title: String, detail: String, done: Bool, shape: [Double]?,
                            action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            HStack(spacing: 12) {
                Image(systemName: done ? "checkmark.circle.fill" : "mic.circle")
                    .font(.title3)
                    .foregroundStyle(CQ.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(CQ.text)
                    Text(done ? "målt · trykk for å måle på nytt" : detail)
                        .font(.caption).foregroundStyle(CQ.muted)
                }
                Spacer(minLength: 8)
                if let shape {
                    CQBandShape(shape: shape, color: done ? CQ.accent : CQ.muted)
                        .frame(width: 80, height: 28)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var earlierCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CQOverline("Tidligere")
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                ForEach(Array(earlier.prefix(5).enumerated()), id: \.element.id) { i, e in
                    if i > 0 { CQDivider() }
                    HStack {
                        Text(e.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(CQ.text)
                        Spacer()
                        Text(e.summary).font(.footnote).foregroundStyle(CQ.muted)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .background(CQ.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(CQ.line, lineWidth: 1))
        }
    }
}
