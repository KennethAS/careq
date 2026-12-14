import Foundation
import EQCore

/// Romskanning sett ovenfra (meter). Samme format og algoritme som python/roomscan.py.
/// Ingen Apple-avhengigheter: RoomPlan-konverteringen ligger i appen.
public struct RoomScan: Codable, Hashable {
    public struct Point: Codable, Hashable {
        public var x: Double, z: Double
        public init(_ x: Double, _ z: Double) { self.x = x; self.z = z }
    }
    public struct Segment: Codable, Hashable {
        public var a: Point, b: Point
        public init(_ a: Point, _ b: Point) { self.a = a; self.b = b }
    }
    public struct Object: Codable, Hashable {
        public var category: String
        public var center: Point
        public var width: Double, depth: Double
        public var yaw: Double      // rotasjon i planet (radianer), langs bredden
        public init(category: String, center: Point, width: Double, depth: Double, yaw: Double) {
            self.category = category; self.center = center; self.width = width; self.depth = depth; self.yaw = yaw
        }
    }
    public struct Markers: Codable, Hashable {
        public var left: Point, right: Point, listener: Point
        public init(left: Point, right: Point, listener: Point) { self.left = left; self.right = right; self.listener = listener }
    }

    public var version = 1
    public var height: Double?
    public var walls: [Segment] = []      // vegger, vinduer og lukkede dører
    public var openings: [Segment] = []   // åpninger og åpne dører
    public var objects: [Object] = []
    public var markers: Markers?

    public init(height: Double?, walls: [Segment], openings: [Segment], objects: [Object], markers: Markers? = nil) {
        self.height = height; self.walls = walls; self.openings = openings; self.objects = objects; self.markers = markers
    }

    /// Utstrekning for tegning. Markørene tas bare med når det ikke finnes vegger,
    /// ellers ville tegningen skalert seg om mens man drar dem.
    public var bounds: (minX: Double, minZ: Double, maxX: Double, maxZ: Double) {
        var pts = (walls + openings).flatMap { [$0.a, $0.b] } + objects.map(\.center)
        if pts.isEmpty, let m = markers { pts += [m.left, m.right, m.listener] }
        guard !pts.isEmpty else { return (-3, -3, 3, 3) }
        return (pts.map(\.x).min()!, pts.map(\.z).min()!, pts.map(\.x).max()!, pts.map(\.z).max()!)
    }
}

public enum RoomGeometry {
    public static let c = 343.0
    public static let openRange = 15.0
    public static let sbirRange = 4.0
    public static let sameHit = 0.05

    public enum Kind: String, Codable { case wall, far, open }
    public struct Hit: Codable, Hashable { public var distance: Double; public var kind: Kind }
    public struct Dim: Codable, Hashable { public var size: Double?; public var open: Bool; public var position: Double? }

    public struct Result: Codable, Hashable {
        public var markers: RoomScan.Markers
        public var leftFront: Hit, rightFront: Hit, leftSide: Hit, rightSide: Hit, listenerBack: Hit
        public var length: Dim, width: Dim, height: Double?
        public var spacing: Double, distLeft: Double, distRight: Double, angleDeg: Double
        public var advice: [String]
    }

    typealias V = (x: Double, z: Double)
    static func sub(_ a: V, _ b: V) -> V { (a.x - b.x, a.z - b.z) }
    static func add(_ a: V, _ b: V) -> V { (a.x + b.x, a.z + b.z) }
    static func mul(_ a: V, _ s: Double) -> V { (a.x * s, a.z * s) }
    static func dot(_ a: V, _ b: V) -> Double { a.x * b.x + a.z * b.z }
    static func cross(_ a: V, _ b: V) -> Double { a.x * b.z - a.z * b.x }
    static func len(_ a: V) -> Double { hypot(a.x, a.z) }
    static func norm(_ a: V) -> V { let n = len(a); return n > 1e-9 ? (a.x / n, a.z / n) : (0, 0) }
    static func v(_ p: RoomScan.Point) -> V { (p.x, p.z) }
    static func p(_ v: V) -> RoomScan.Point { RoomScan.Point(v.x, v.z) }

    static func raySegment(_ o: V, _ d: V, _ s: RoomScan.Segment) -> Double? {
        let pa = v(s.a), e = sub(v(s.b), pa)
        let den = cross(d, e)
        guard abs(den) > 1e-12 else { return nil }
        let w = sub(pa, o)
        let t = cross(w, e) / den, u = cross(w, d) / den
        return (t > 1e-6 && u >= -1e-6 && u <= 1 + 1e-6) ? t : nil
    }

    /// Første treff i retning d: vegg eller åpen (åpning først/samtidig, eller ingenting innen rekkevidde).
    static func cast(_ scan: RoomScan, _ o: V, _ d0: V, maxRange: Double = openRange) -> (Double, Bool) {
        let d = norm(d0)
        let tw = scan.walls.compactMap { raySegment(o, d, $0) }.min()
        let to = scan.openings.compactMap { raySegment(o, d, $0) }.min()
        guard let w = tw, w <= maxRange else {
            if let t = to, t <= maxRange { return (t, true) }
            return (maxRange, true)
        }
        if let t = to, t <= w + sameHit { return (t, true) }
        return (w, false)
    }

    /// Hovedretning (0..π/2): lengdevektet sirkulært middel av veggvinkler mod 90°.
    public static func principalAngle(_ scan: RoomScan) -> Double {
        var s = 0.0, cs = 0.0
        for w in scan.walls {
            let dx = w.b.x - w.a.x, dz = w.b.z - w.a.z, L = hypot(dx, dz)
            guard L > 0.3 else { continue }
            let a = atan2(dz, dx).truncatingRemainder(dividingBy: .pi / 2)
            s += L * sin(4 * a); cs += L * cos(4 * a)
        }
        guard s != 0 || cs != 0 else { return 0 }
        var r = atan2(s, cs) / 4
        r = r.truncatingRemainder(dividingBy: .pi / 2)
        return r < 0 ? r + .pi / 2 : r
    }

    /// Startgjetning: lytter i sofaen, høyttalere TV-bredde/2 + 0,4 m (minst 1 m) til hver side av TV-en.
    public static func defaultMarkers(_ scan: RoomScan) -> RoomScan.Markers {
        let b = scan.bounds
        let mid: V = ((b.minX + b.maxX) / 2, (b.minZ + b.maxZ) / 2)
        let sofa = scan.objects.first { $0.category == "sofa" }
        let tv = scan.objects.first { $0.category == "television" }
        let listener: V = sofa.map { v($0.center) } ?? mid
        var left: V, right: V
        if let tv {
            let c = v(tv.center), side: V = (cos(tv.yaw), sin(tv.yaw))
            let half = max(1.0, tv.width / 2 + 0.4)
            let toward = norm(sub(listener, c))
            left = add(sub(c, mul(side, half)), mul(toward, 0.3))
            right = add(add(c, mul(side, half)), mul(toward, 0.3))
        } else {
            left = add(listener, (-1.2, -2.5)); right = add(listener, (1.2, -2.5))
        }
        return RoomScan.Markers(left: p(left), right: p(right), listener: p(listener))
    }

    public static func analyze(_ scan: RoomScan, markers m0: RoomScan.Markers? = nil) -> Result {
        let m = m0 ?? scan.markers ?? defaultMarkers(scan)
        let L = v(m.left), R = v(m.right), P = v(m.listener)
        let mid = mul(add(L, R), 0.5)
        let back = norm(sub(mid, P)), across = norm(sub(R, L))

        func info(_ o: V, _ d: V) -> Hit {
            let (dist, isOpen) = cast(scan, o, d)
            if isOpen { return Hit(distance: dist, kind: .open) }
            return Hit(distance: dist, kind: dist > sbirRange ? .far : .wall)
        }
        let lf = info(L, back), rf = info(R, back)
        let ls = info(L, mul(across, -1)), rs = info(R, across)
        let lb = info(P, mul(back, -1))

        let a = principalAngle(scan)
        var ax1: V = (cos(a), sin(a)), ax2: V = (-sin(a), cos(a))
        if abs(dot(ax1, back)) < abs(dot(ax2, back)) { swap(&ax1, &ax2) }
        func dim(_ ax: V) -> Dim {
            let (d1, o1) = cast(scan, P, ax), (d2, o2) = cast(scan, P, mul(ax, -1))
            let closed = !o1 && !o2
            return Dim(size: closed ? d1 + d2 : nil, open: o1 || o2, position: closed ? d2 / (d1 + d2) : nil)
        }
        let dl = len(sub(P, L)), dr = len(sub(P, R)), sp = len(sub(R, L))
        let num: Double = dl * dl + dr * dr - sp * sp
        let raw: Double = num / (2 * dl * dr)
        let cosang: Double = Swift.max(-1.0, Swift.min(1.0, raw))
        var r = Result(markers: m, leftFront: lf, rightFront: rf, leftSide: ls, rightSide: rs, listenerBack: lb,
                       length: dim(ax1), width: dim(ax2), height: scan.height,
                       spacing: sp, distLeft: dl, distRight: dr, angleDeg: acos(cosang) * 180.0 / Double.pi, advice: [])
        r.advice = advice(r)
        return r
    }

    static func null(_ d: Double) -> Double { c / (4 * d) }
    static func f0(_ x: Double) -> String { String(format: "%.0f", x) }
    static func f2(_ x: Double) -> String { String(format: "%.2f", x) }

    static func advice(_ r: Result) -> [String] {
        var t: [String] = []
        let diff = r.distLeft - r.distRight
        if abs(diff) > 0.03 {
            let near = diff < 0 ? "venstre" : "høyre"
            t.append("Lytteplassen er \(f0(abs(diff) * 100)) cm nærmere \(near) høyttaler. Flytt deg ca. \(f0(abs(diff) * 50)) cm mot den andre siden (eller flytt \(near) høyttaler bakover) for riktig stereobilde.")
        }
        if r.angleDeg < 45 {
            t.append("Vinkelen mellom høyttalerne sett fra lytteplassen er \(f0(r.angleDeg))°. 50–60° gir bredere stereobilde: sett høyttalerne lenger fra hverandre eller sitt nærmere.")
        } else if r.angleDeg > 70 {
            t.append("Vinkelen mellom høyttalerne er \(f0(r.angleDeg))°. Over ca. 65° kan midten bli tynn: sett dem nærmere hverandre eller sitt lenger unna.")
        }
        for (name, f) in [("Venstre", r.leftFront), ("Høyre", r.rightFront)] {
            if f.kind == .wall {
                let hz = null(f.distance)
                var line = "\(name) høyttaler står \(f2(f.distance)) m fra veggen bak: hakk rundt \(f0(hz)) Hz."
                if hz > 60 && hz < 250 {
                    line += " Prøv ≤ 0,3 m (hakket over \(f0(null(0.3))) Hz) eller ≥ 1,2 m (ned til \(f0(null(1.2))) Hz)."
                }
                t.append(line)
            } else {
                t.append("\(name) høyttaler har åpent rom bak seg – ingen veggrefleks der, men også mindre bass fra veggen.")
            }
        }
        let ls = r.leftSide, rs = r.rightSide
        if (ls.kind == .wall) != (rs.kind == .wall) {
            let side = ls.kind == .wall ? "venstre" : "høyre"
            t.append("Bare \(side) høyttaler har vegg ved siden (den andre siden er åpen). Det gir ofte mer bass på \(side) side. Kjør balansesjekken, og vurder å flytte oppsettet så begge sider blir like.")
        } else if ls.kind == .wall && rs.kind == .wall && abs(ls.distance - rs.distance) > 0.3 {
            t.append("Avstanden til sideveggene er ulik (\(f2(ls.distance)) / \(f2(rs.distance)) m). Mer symmetri gir jevnere bass og stereobilde.")
        }
        for (side, s, fr) in [("Venstre", ls, r.leftFront), ("Høyre", rs, r.rightFront)]
        where s.kind == .wall && fr.kind == .wall && abs(s.distance - fr.distance) < 0.15 {
            t.append("\(side) høyttaler har nesten lik avstand til bak- og sidevegg – hakkene forsterker hverandre. Gjør avstandene ulike.")
        }
        let lb = r.listenerBack
        if lb.kind == .wall && lb.distance < 1.5 {
            t.append("Hodet er \(f2(lb.distance)) m fra veggen bak: hakk rundt \(f0(null(lb.distance))) Hz" +
                     (lb.distance > 0.35 ? " – gjerne ≤ 0,3 m eller ≥ 1,2 m fra veggen." : ". Så nær veggen gir det mer bass i stedet."))
        }
        for (d, label, isLength) in [(r.length, "lengderetningen", true), (r.width, "bredderetningen", false)] {
            if d.open {
                t.append("Rommet er åpent i \(label): modiene blir svakere og mer utydelige der – en fordel for jevn bass.")
            } else if let s = d.size {
                var line = "Første modus i \(label): \(f0(c / (2 * s))) Hz (\(String(format: "%.1f", s)) m)."
                if isLength, let pos = d.position, pos > 0.42 && pos < 0.58 {
                    line += " Du sitter nær midten – der er hakket fra denne modusen dypest. Prøv rundt 38 % fra en vegg."
                }
                t.append(line)
            }
        }
        return t
    }
}
