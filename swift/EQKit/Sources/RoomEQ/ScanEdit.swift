import Foundation

/// Manuelle rettelser av en skanning: bytt et segment mellom vegg og åpning når RoomPlan har tatt feil.
/// Formatet endres ikke, så python/roomscan.py leser den rettede skanningen som før.
extension RoomScan {
    public enum SegmentRef: Hashable {
        case wall(Int), opening(Int)
    }

    /// Korteste avstand (meter) fra punktet til segmentet.
    public static func distance(_ p: Point, to s: Segment) -> Double {
        let ex: Double = s.b.x - s.a.x, ez: Double = s.b.z - s.a.z
        let wx: Double = p.x - s.a.x, wz: Double = p.z - s.a.z
        let l2: Double = ex * ex + ez * ez
        var t: Double = l2 > 1e-12 ? (wx * ex + wz * ez) / l2 : 0
        t = Swift.max(0, Swift.min(1, t))
        return hypot(wx - t * ex, wz - t * ez)
    }

    /// Nærmeste vegg eller åpning innen `maxDistance` meter, eller nil.
    public func nearestSegment(to p: Point, maxDistance: Double) -> SegmentRef? {
        var best: (ref: SegmentRef, d: Double)?
        for (i, s) in walls.enumerated() {
            let d = Self.distance(p, to: s)
            if d <= maxDistance, d < (best?.d ?? .infinity) { best = (.wall(i), d) }
        }
        for (i, s) in openings.enumerated() {
            let d = Self.distance(p, to: s)
            if d <= maxDistance, d < (best?.d ?? .infinity) { best = (.opening(i), d) }
        }
        return best?.ref
    }

    /// Flytter segmentet fra vegger til åpninger eller omvendt. Ugyldig indeks gjør ingenting.
    public mutating func toggle(_ ref: SegmentRef) {
        switch ref {
        case .wall(let i):
            guard walls.indices.contains(i) else { return }
            openings.append(walls.remove(at: i))
        case .opening(let i):
            guard openings.indices.contains(i) else { return }
            walls.append(openings.remove(at: i))
        }
    }
}
