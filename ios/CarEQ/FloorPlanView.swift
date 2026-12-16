import SwiftUI
import EQCore
import RoomEQ

/// Plantegning fra skanningen. Dra V, H og lytteren (●) dit de står; analysen oppdateres fortløpende.
/// Knip/dra for å zoome og flytte utsnittet, og trykk på en vegg for å bytte mellom vegg og åpning.
struct FloorPlanView: View {
    @Binding var scan: RoomScan
    var onApply: (RoomGeometry.Result) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var viewport = Viewport()
    @State private var panStart: Viewport?
    @State private var pinchStart: (zoom: Double, world: RoomScan.Point, at: CGPoint)?
    @State private var fullScreen = false

    private var markers: RoomScan.Markers { scan.markers ?? RoomGeometry.defaultMarkers(scan) }

    var body: some View {
        NavigationStack {
            let result = RoomGeometry.analyze(scan, markers: markers)
            List {
                Section {
                    plan.frame(height: 360).listRowInsets(EdgeInsets())
                } footer: {
                    Text("Heltrukken strek = vegg, stiplet = åpning. Dra V og H til høyttalerne og ● til der hodet ditt er. Knip for å zoome og dra på tomt område for å flytte. Trykk på en vegg for å bytte mellom vegg og åpning.")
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
            .fullScreenCover(isPresented: $fullScreen) { fullScreenPlan() }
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

    /// Hele skjermen til plantegningen, med stereotrekanten og avstandene bak høyttalerne nederst.
    private func fullScreenPlan() -> some View {
        let live = RoomGeometry.analyze(scan, markers: markers)
        return VStack(spacing: 0) {
            plan
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "Stereotrekant %.2f m · %.0f° · lytter %.2f / %.2f m", live.spacing, live.angleDeg, live.distLeft, live.distRight))
                Text("Vegg bak V / H: \(text(live.leftFront)) / \(text(live.rightFront))")
            }
            .font(.footnote.monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.bar)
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

    /// Utsnitt: zoom rundt midten av tegneflaten, så forskyvning i punkter.
    private struct Viewport: Equatable {
        var zoom: Double = 1
        var panX: Double = 0, panY: Double = 0
    }
    static let maxZoom: Double = 15

    /// Omregning mellom meter i skanningen og punkter på skjermen for gitt flate og utsnitt.
    private struct Mapping {
        var minX: Double, minZ: Double
        var scale: Double           // punkter per meter, med zoom
        var ox: Double, oz: Double  // skjermposisjon for (minX, minZ)

        init(scan: RoomScan, size: CGSize, viewport v: Viewport) {
            let b = scan.bounds
            let gw: Double = Double(size.width), gh: Double = Double(size.height)
            let pad: Double = 24
            let w: Double = max(b.maxX - b.minX, 1)
            let h: Double = max(b.maxZ - b.minZ, 1)
            let s: Double = min((gw - 2 * pad) / w, (gh - 2 * pad) / h)
            let cx: Double = gw / 2, cy: Double = gh / 2
            let fx: Double = (gw - w * s) / 2, fz: Double = (gh - h * s) / 2
            minX = b.minX; minZ = b.minZ
            scale = s * v.zoom
            ox = cx + (fx - cx) * v.zoom + v.panX
            oz = cy + (fz - cy) * v.zoom + v.panY
        }
        func view(_ p: RoomScan.Point) -> CGPoint {
            let x: Double = ox + (p.x - minX) * scale
            let y: Double = oz + (p.z - minZ) * scale
            return CGPoint(x: x, y: y)
        }
        func world(_ c: CGPoint) -> RoomScan.Point {
            let x: Double = minX + (Double(c.x) - ox) / scale
            let z: Double = minZ + (Double(c.y) - oz) / scale
            return RoomScan.Point(x, z)
        }
    }

    /// Nytt utsnitt med gitt zoom der verdenspunktet `w` havner under skjermpunktet `at`.
    private func fitted(zoom z: Double, keeping w: RoomScan.Point, at: CGPoint, size: CGSize) -> Viewport {
        let base = Mapping(scan: scan, size: size, viewport: Viewport(zoom: z))
        let p = base.view(w)
        return Viewport(zoom: z, panX: Double(at.x) - Double(p.x), panY: Double(at.y) - Double(p.y))
    }

    private func zoomBy(_ factor: Double, size: CGSize) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let w = Mapping(scan: scan, size: size, viewport: viewport).world(center)
        let z: Double = min(Self.maxZoom, max(1, viewport.zoom * factor))
        withAnimation(.easeOut(duration: 0.2)) { viewport = fitted(zoom: z, keeping: w, at: center, size: size) }
    }

    private var plan: some View {
        GeometryReader { geo in
            let size = geo.size
            let map = Mapping(scan: scan, size: size, viewport: viewport)
            ZStack {
                Canvas { ctx, _ in
                    let s: Double = map.scale
                    for o in scan.objects {
                        let c = map.view(o.center)
                        let ow: Double = o.width * s, od: Double = o.depth * s
                        let r0 = CGRect(x: -ow / 2, y: -od / 2, width: ow, height: od)
                        let rot = CGAffineTransform(rotationAngle: CGFloat(o.yaw))
                        let mv = CGAffineTransform(translationX: c.x, y: c.y)
                        let rect = Path(r0).applying(rot).applying(mv)
                        ctx.fill(rect, with: .color(.gray.opacity(0.2)))
                        ctx.draw(Text(label(o.category)).font(.caption2).foregroundColor(.secondary), at: c)
                    }
                    for wseg in scan.walls {
                        var p = Path(); p.move(to: map.view(wseg.a)); p.addLine(to: map.view(wseg.b))
                        ctx.stroke(p, with: .color(.primary), lineWidth: 3)
                    }
                    for oseg in scan.openings {
                        var p = Path(); p.move(to: map.view(oseg.a)); p.addLine(to: map.view(oseg.b))
                        ctx.stroke(p, with: .color(.orange), style: StrokeStyle(lineWidth: 3, dash: [6, 4]))
                    }
                    let m = markers
                    var tri = Path()
                    tri.move(to: map.view(m.left)); tri.addLine(to: map.view(m.right)); tri.addLine(to: map.view(m.listener)); tri.closeSubpath()
                    ctx.stroke(tri, with: .color(.blue.opacity(0.5)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .contentShape(Rectangle())
                .gesture(tapOrPan(map: map))
                .simultaneousGesture(pinch(map: map, size: size))
                handle("V", at: map.view(markers.left), color: .blue) { scan.markers = with(markers, left: map.world($0)) }
                handle("H", at: map.view(markers.right), color: .red) { scan.markers = with(markers, right: map.world($0)) }
                handle("●", at: map.view(markers.listener), color: .green) { scan.markers = with(markers, listener: map.world($0)) }
                zoomButtons(size: size)
            }
            .clipped()
        }
    }

    /// Trykk på en vegg bytter heltrukken/stiplet; dra på tomt område flytter utsnittet.
    private func tapOrPan(map: Mapping) -> some Gesture {
        SpatialTapGesture()
            .onEnded { t in
                let hitMeters: Double = 22 / map.scale   // 22 punkter, uansett zoom
                if let ref = scan.nearestSegment(to: map.world(t.location), maxDistance: hitMeters) {
                    scan.toggle(ref)
                }
            }
            .exclusively(before: DragGesture(minimumDistance: 8)
                .onChanged { d in
                    guard pinchStart == nil else { return }
                    let start = panStart ?? viewport
                    if panStart == nil { panStart = viewport }
                    viewport.panX = start.panX + Double(d.translation.width)
                    viewport.panY = start.panY + Double(d.translation.height)
                }
                .onEnded { _ in panStart = nil })
    }

    /// Knip for å zoome; punktet mellom fingrene blir liggende i ro.
    private func pinch(map: Mapping, size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { g in
                if pinchStart == nil {
                    pinchStart = (viewport.zoom, map.world(g.startLocation), g.startLocation)
                    panStart = nil
                }
                guard let p = pinchStart else { return }
                let z: Double = min(Self.maxZoom, max(1, p.zoom * Double(g.magnification)))
                viewport = fitted(zoom: z, keeping: p.world, at: p.at, size: size)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func zoomButtons(size: CGSize) -> some View {
        VStack(spacing: 8) {
            Button { zoomBy(2, size: size) } label: { Image(systemName: "plus.magnifyingglass") }
            Button { zoomBy(0.5, size: size) } label: { Image(systemName: "minus.magnifyingglass") }
                .disabled(viewport.zoom <= 1)
            Button { withAnimation(.easeOut(duration: 0.2)) { viewport = Viewport() } } label: {
                Image(systemName: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left")
            }
            .disabled(viewport == Viewport())
            Button { fullScreen.toggle() } label: {
                Image(systemName: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .padding(8)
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
