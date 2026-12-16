import SwiftUI
import UniformTypeIdentifiers
import EQCore

/// Innstillinger: glidebryterområder, kalibreringsfil, avspilling, eksport, sletting og eksperimentelt.
struct SettingsView: View {
    @ObservedObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var showCalImporter = false
    @State private var sweepFiles: [URL] = []

    var body: some View {
        NavigationStack {
            Form {
                setupSection
                playbackSection
                exportSection
                Section {
                    Button(store.session.profile.room ? "Slett alle målinger for stua" : "Slett alle målinger for denne bilen",
                           role: .destructive) { store.resetCar() }
                } footer: {
                    Text("Historikken beholdes. Den kan slettes oppføring for oppføring under Historikk.")
                }
                Section {
                    Toggle("Stue (RoomEQ, eksperimentelt)", isOn: $store.showRoom)
                } header: { Text("Eksperimentelt") } footer: {
                    Text("Viser stueprofilen (Bluesound Powernode 2), plasseringsverktøy og LiDAR-skanning. CarEQ for bilene er hovedsaken; stuedelen er ikke ferdig utviklet.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(CQ.bg.ignoresSafeArea())
            .navigationTitle("Innstillinger")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Ferdig") { dismiss() } }
            }
            .fileImporter(isPresented: $showCalImporter, allowedContentTypes: [.plainText, .text, .data]) { r in
                if case .success(let url) = r { store.importCalibration(url) }
            }
        }
        .preferredColorScheme(.dark)
        .tint(CQ.accent)
    }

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
        } header: { Text("Oppsett") } footer: {
            Text(store.session.profile.room
                 ? "Spill via Bluetooth til Powernode, eller legg sweep-filene på en USB-pinne i Powernode. Ikke endre volumet underveis."
                 : "Sjekk at min/maks/trinn stemmer med glidebryterne i bilen. Ikke endre volumet mellom målingene. Slå av \"immersive\"/surround-effekter mens du måler.")
        }
    }

    private var playbackSection: some View {
        Section {
            Picker("Mikrofon", selection: $store.micID) {
                Text("Automatisk").tag(String?.none)
                ForEach(store.mics) { m in
                    Text(m.name).tag(String?.some(m.id))
                }
            }
            NavigationLink {
                MicCalibrationView(store: store)
            } label: {
                HStack {
                    Text("Kalibrer telefonens mikrofon")
                    Spacer()
                    Text(store.phoneCalibration == nil ? "Ikke gjort" : "Kalibrert").foregroundStyle(.secondary)
                }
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
        } header: { Text("Mikrofon og avspilling") } footer: {
            Text("Automatisk bruker en USB-mikrofon (UMIK-1) når den er tilkoblet, ellers telefonens egen. Kalibreringsfila brukes bare med USB-mikrofonen. Telefonens egen mikrofon kan kalibreres mot UMIK-1; da brukes den kalibreringen når du måler uten UMIK-1.")
        }
    }

    private var exportSection: some View {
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
}
