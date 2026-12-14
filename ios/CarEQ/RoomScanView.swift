import SwiftUI
import RoomPlan
import EQCore
import RoomEQ

// MARK: - RoomPlan -> RoomScan (plan sett ovenfra, x/z i meter)

extension RoomScan {
    init(captured room: CapturedRoom) {
        func segment(_ s: CapturedRoom.Surface) -> RoomScan.Segment {
            let t = s.transform
            let pos = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
            let right = SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)  // flatens bredderetning
            let half = s.dimensions.x / 2
            let a = pos - right * half, b = pos + right * half
            return RoomScan.Segment(RoomScan.Point(Double(a.x), Double(a.z)), RoomScan.Point(Double(b.x), Double(b.z)))
        }
        var walls = room.walls.map(segment) + room.windows.map(segment)  // vinduer reflekterer som vegg
        var openings = room.openings.map(segment)
        for d in room.doors {
            if case .door(let isOpen) = d.category, isOpen { openings.append(segment(d)) } else { walls.append(segment(d)) }
        }
        let objects: [RoomScan.Object] = room.objects.map { o in
            let t = o.transform
            let yaw = atan2(Double(t.columns.0.z), Double(t.columns.0.x))
            return RoomScan.Object(category: String(describing: o.category),
                                   center: RoomScan.Point(Double(t.columns.3.x), Double(t.columns.3.z)),
                                   width: Double(o.dimensions.x), depth: Double(o.dimensions.z), yaw: yaw)
        }
        let height = room.walls.map { Double($0.dimensions.y) }.max()
        self.init(height: height, walls: walls, openings: openings, objects: objects)
    }
}

enum RoomScanSupport {
    static var isSupported: Bool { RoomCaptureSession.isSupported }  // krever LiDAR (iPhone 16 Pro har det)
}

// MARK: - Skanner (RoomCaptureView i SwiftUI)

struct RoomScanner: UIViewRepresentable {
    var stopRequested: Bool
    var onResult: (CapturedRoom) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onResult: onResult) }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.delegate = context.coordinator
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {
        if stopRequested && !context.coordinator.stopped {
            context.coordinator.stopped = true
            view.captureSession.stop()   // RoomPlan behandler og viser resultatet, så kalles didPresent
        }
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: Coordinator) {
        if !coordinator.stopped { view.captureSession.stop() }
    }

    @objc(CarEQRoomScanCoordinator)   // fast Objective-C-navn, kreves for NSCoding
    final class Coordinator: NSObject, RoomCaptureViewDelegate {
        let onResult: (CapturedRoom) -> Void
        var stopped = false
        init(onResult: @escaping (CapturedRoom) -> Void) { self.onResult = onResult; super.init() }

        // RoomCaptureViewDelegate arver NSCoding
        required init?(coder: NSCoder) { return nil }
        func encode(with coder: NSCoder) {}

        func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool { true }
        func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
            onResult(processedResult)
        }
    }
}

struct ScanSheet: View {
    var onDone: (RoomScan) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var stop = false
    @State private var result: CapturedRoom?

    var body: some View {
        ZStack(alignment: .bottom) {
            RoomScanner(stopRequested: stop) { result = $0 }
                .ignoresSafeArea()
            VStack(spacing: 10) {
                if !stop {
                    Text("Gå rolig rundt og pek mot vegger, gulv og møbler. Er lytteplassen del av en åpen stue: ta med hele det åpne området (spisedel, kjøkken) så appen ser hvor rommet faktisk slutter.")
                        .font(.footnote).multilineTextAlignment(.center)
                        .padding(10).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                HStack {
                    Button("Avbryt", role: .cancel) { dismiss() }
                        .buttonStyle(.bordered)
                    Spacer()
                    if result != nil {
                        Button("Bruk skanningen") {
                            if let r = result { onDone(RoomScan(captured: r)) }
                            dismiss()
                        }.buttonStyle(.borderedProminent)
                    } else {
                        Button(stop ? "Behandler …" : "Ferdig") { stop = true }
                            .buttonStyle(.borderedProminent).disabled(stop)
                    }
                }
            }
            .padding()
        }
    }
}
