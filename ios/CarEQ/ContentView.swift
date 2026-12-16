import SwiftUI
import AVFoundation
import RoomEQ

/// Rotvisningen: tre faner (Måling, Lær bilens EQ, Historikk) i mørkt «Cockpit»-tema.
struct ContentView: View {
    @StateObject private var store = Store()
    @State private var tab: CQTab = .measure
    @State private var showScanner = false
    @State private var showPlan = false
    @State private var planAfterScan = false

    enum CQTab: Hashable { case measure, learn, history }

    var body: some View {
        TabView(selection: $tab) {
            MeasureView(store: store, showScanner: $showScanner, showPlan: $showPlan, openLearn: { tab = .learn })
                .tabItem { Label("Måling", systemImage: "mic") }
                .tag(CQTab.measure)
            LearnEQView(store: store)
                .tabItem { Label(store.session.profile.room ? "Lær EQ-en" : "Lær bilens EQ", systemImage: "slider.vertical.3") }
                .tag(CQTab.learn)
            HistoryView(store: store)
                .tabItem { Label("Historikk", systemImage: "clock") }
                .tag(CQTab.history)
        }
        .tint(CQ.accent)
        .preferredColorScheme(.dark)
        .onAppear { store.refreshMics() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            // En mikrofon er koblet til eller fra: oppdater listen (automatisk valg bytter til den eksterne).
            store.refreshMics()
        }
        .disabled(store.busy != nil)
        .overlay { busyOverlay }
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
    }

    private var busyOverlay: some View { CQBusyOverlay(store: store) }
}

/// Vises mens en sweep pågår, med «Avbryt». Brukes også i ark som måler selv (telefonkalibrering).
struct CQBusyOverlay: View {
    @ObservedObject var store: Store

    var body: some View {
        if let b = store.busy {
            ZStack {
                Color.black.opacity(0.45).ignoresSafeArea()
                VStack(spacing: 14) {
                    ProgressView().tint(CQ.accent).scaleEffect(1.3)
                    Text(b).font(.headline).foregroundStyle(CQ.text)
                    Text(store.mode == .carUSB ? "Start sweep-sporet i bilen nå" : "Spiller sweep … hold stille")
                        .font(.subheadline).foregroundStyle(CQ.muted)
                    Button("Avbryt", role: .cancel) { store.cancelMeasurement() }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CQ.text)
                        .frame(minWidth: 140, minHeight: 44)
                        .background(CQ.line, in: Capsule())
                        .padding(.top, 6)
                }
                .padding(28)
                .background(CQ.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(CQ.accent.opacity(0.4), lineWidth: 1))
                .shadow(color: CQ.accent.opacity(0.25), radius: 24)
            }
        }
    }
}
