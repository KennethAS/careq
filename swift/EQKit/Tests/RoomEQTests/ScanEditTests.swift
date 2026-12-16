import XCTest
@testable import RoomEQ

/// Bytte mellom vegg og åpning, og at analysen bruker rettelsen.
final class ScanEditTests: XCTestCase {
    private typealias P = RoomScan.Point
    private typealias S = RoomScan.Segment

    /// 6 × 4 m rom; bakveggen (z = 4) er en «vegg» som egentlig er åpen.
    private var scan: RoomScan {
        RoomScan(height: 2.5,
                 walls: [S(P(0, 0), P(6, 0)), S(P(6, 0), P(6, 4)), S(P(6, 4), P(0, 4)), S(P(0, 4), P(0, 0))],
                 openings: [], objects: [],
                 markers: .init(left: P(2, 0.5), right: P(4, 0.5), listener: P(3, 3)))
    }

    func testDistance() {
        let s = S(P(0, 0), P(4, 0))
        XCTAssertEqual(RoomScan.distance(P(2, 1), to: s), 1, accuracy: 1e-9)
        XCTAssertEqual(RoomScan.distance(P(-3, 4), to: s), 5, accuracy: 1e-9)   // forbi endepunktet
        XCTAssertEqual(RoomScan.distance(P(1, 1), to: S(P(1, 2), P(1, 2))), 1, accuracy: 1e-9)  // null lengde
    }

    func testNearest() {
        let s = scan
        XCTAssertEqual(s.nearestSegment(to: P(3, 3.9), maxDistance: 0.2), .wall(2))
        XCTAssertNil(s.nearestSegment(to: P(3, 2), maxDistance: 0.2))
    }

    func testToggleRoundTripAndAnalysis() {
        var s = scan
        XCTAssertEqual(RoomGeometry.analyze(s).listenerBack.kind, .wall)
        s.toggle(.wall(2))
        XCTAssertEqual(s.walls.count, 3)
        XCTAssertEqual(s.openings, [S(P(6, 4), P(0, 4))])
        let r = RoomGeometry.analyze(s)
        XCTAssertEqual(r.listenerBack.kind, .open)
        XCTAssertTrue(r.length.open || r.width.open)
        // Tilbake igjen: samme segmenter som før (rekkefølgen kan endres)
        s.toggle(s.nearestSegment(to: P(3, 4), maxDistance: 0.1)!)
        XCTAssertEqual(Set(s.walls), Set(scan.walls))
        XCTAssertTrue(s.openings.isEmpty)
        s.toggle(.opening(5))   // ugyldig indeks: ingen endring
        XCTAssertEqual(s.walls.count, 4)
    }
}
