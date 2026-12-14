import SwiftUI
import EQCore
import RoomEQ

/// Plantegning fra skanningen. Dra V, H og lytteren (●) dit de står; analysen oppdateres fortløpende.
struct FloorPlanView: View {
    @Binding var scan: RoomScan
    var onApply: (RoomGeometry.Result) -> Void
    @Environment(\.dismiss) private var dismiss

    private var markers: RoomScan.Markers { scan.markers ?? RoomGeometry.defaultMarkers(scan) }

    var body: some View {
        NavigationStack {
            let result = RoomGeometry.analyze(scan, markers: markers)
            List {
                Section {
                    plan.frame(height: 360).listRowInsets(EdgeInsets())
                } footer: {
                    Text("Heltrukken strek = vegg, stiplet = åpning. Dra V og H til høyttalerne og ● til der hodet ditt er.")
                }
                Section("Avstander") {
                    row("Venstre: vegg bak / side", result.leftFront, result.leftSide)
                    row("Høyre: vegg bak / side", result.rightFront, result.rightSide)
                    LabeledContent("Lytter: vegg bak", value: text(result.listenerBack))
                    LabeledContent("Rom (L × B × H)", value: "\(dim(result.length)) × \(dim(result.width)) × \(result.height.map { String(format: "%.1f m", $0) } ?? "?")")
                    LabeledContent("Stereotrekant", value: String(format: "%.2f m · %.0f°", result.spacing, result.angleDeg))
                }
                Section("Råd") {
                    ForEach(result.advice, id: \.self) { Text($0).font(.footnote) }
                }
            }
            .navigationTitle("Plantegning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Lukk") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bruk mål") { scan.markers = markers; onApply(result); dismiss() }
                }
            }
        }
    }

    private func row(_ title: String, _ a: RoomGeometry.Hit, _ b: RoomGeometry.Hit) -> some View {
        LabeledContent(title, value: "\(text(a)) / \(text(b))")
    }
    private func text(_ h: RoomGeometry.Hit) -> String {
        switch h.kind {
        case .open: return "åpent"
        case .far: return String(format: "%.1f m (langt)", h.distance)
        case .wall: return String(format: "%.2f m", h.distance)
        }
    }
    private func dim(_ d: RoomGeometry.Dim) -> String {
        d.open ? "åpent" : (d.size.map { String(format: "%.1f m", $0) } ?? "?")
    }

    // MARK: tegning

    private var plan: some View {
        GeometryReader { geo in
            let b = scan.bounds
            // Alt regnes i Double og konverteres eksplisitt: blanding av CGFloat og Double
            // i samme uttrykk gjør typesjekken i Swift Playgrounds for treg.
            let gw: Double = Double(geo.size.width), gh: Double = Double(geo.size.height)
            let pad: Double = 24
            let w: Double = max(b.maxX - b.minX, 1)
            let h: Double = max(b.maxZ - b.minZ, 1)
            let sx: Double = (gw - 2 * pad) / w
            let sz: Double = (gh - 2 * pad) / h
            let s: Double = min(sx, sz)
            let ox: Double = (gw - w * s) / 2
            let oz: Double = (gh - h * s) / 2
            let toView = { (p: RoomScan.Point) -> CGPoint in
                let x: Double = ox + (p.x - b.minX) * s
                let y: Double = oz + (p.z - b.minZ) * s
                return CGPoint(x: x, y: y)
            }
            let toWorld = { (c: CGPoint) -> RoomScan.Point in
                let x: Double = b.minX + (Double(c.x) - ox) / s
                let z: Double = b.minZ + (Double(c.y) - oz) / s
                return RoomScan.Point(x, z)
            }
            ZStack {
                Canvas { ctx, _ in
                    for o in scan.objects {
                        let c = toView(o.center)
                        let ow: Double = o.width * s, od: Double = o.depth * s
                        let r0 = CGRect(x: -ow / 2, y: -od / 2, width: ow, height: od)
                        let rot = CGAffineTransform(rotationAngle: CGFloat(o.yaw))
                        let mv = CGAffineTransform(translationX: c.x, y: c.y)
                        let rect = Path(r0).applying(rot).applying(mv)
                        ctx.fill(rect, with: .color(.gray.opacity(0.2)))
                        ctx.draw(Text(label(o.category)).font(.caption2).foregroundColor(.secondary), at: c)
                    }
                    for wseg in scan.walls {
                        var p = Path(); p.move(to: toView(wseg.a)); p.addLine(to: toView(wseg.b))
                        ctx.stroke(p, with: .color(.primary), lineWidth: 3)
                    }
                    for oseg in scan.openings {
                        var p = Path(); p.move(to: toView(oseg.a)); p.addLine(to: toView(oseg.b))
                        ctx.stroke(p, with: .color(.orange), style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
                    }
                    let m = markers
                    var tri = Path()
                    tri.move(to: toView(m.left)); tri.addLine(to: toView(m.right)); tri.addLine(to: toView(m.listener)); tri.closeSubpath()
                    ctx.stroke(tri, with: .color(.blue.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                handle("V", at: toView(markers.left), color: .blue) { scan.markers = with(markers, left: toWorld($0)) }
                handle("H", at: toView(markers.right), color: .red) { scan.markers = with(markers, right: toWorld($0)) }
                handle("●", at: toView(markers.listener), color: .green) { scan.markers = with(markers, listener: toWorld($0)) }
            }
        }
    }

    private func handle(_ title: String, at p: CGPoint, color: Color, move: @escaping (CGPoint) -> Void) -> some View {
        Text(title).font(.caption.bold()).foregroundStyle(.white)
            .frame(width: 30, height: 30).background(color, in: Circle())
            .position(p)
            .gesture(DragGesture(coordinateSpace: .local).onChanged { move($0.location) })
    }

    private func with(_ m: RoomScan.Markers, left: RoomScan.Point? = nil, right: RoomScan.Point? = nil,
                      listener: RoomScan.Point? = nil) -> RoomScan.Markers {
        RoomScan.Markers(left: left ?? m.left, right: right ?? m.right, listener: listener ?? m.listener)
    }

    private func label(_ c: String) -> String {
        ["sofa": "Sofa", "table": "Bord", "chair": "Stol", "storage": "Hylle/skap", "television": "TV",
         "bed": "Seng", "fireplace": "Peis", "refrigerator": "Kjøleskap", "stove": "Komfyr", "oven": "Stekeovn",
         "sink": "Vask", "dishwasher": "Oppvask", "stairs": "Trapp"][c] ?? c
    }
}
