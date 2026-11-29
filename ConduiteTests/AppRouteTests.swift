import XCTest
import SwiftUI
@testable import Conduite

final class AppRouteTests: XCTestCase {
    func testRoutesSurviveTheNotificationRoundTrip() {
        let id = UUID()
        let routes: [AppRoute] = [.home, .trip(id), .stats(.week), .stats(.month), .settings(.detection)]
        for route in routes {
            XCTAssertEqual(AppRoute(rawValue: route.rawValue), route)
        }
    }

    func testInvalidRoutesAreIgnored() {
        XCTAssertNil(AppRoute(rawValue: ""))
        XCTAssertNil(AppRoute(rawValue: "trip:pas-un-uuid"))
        XCTAssertNil(AppRoute(rawValue: "stats:hier"))
        XCTAssertNil(AppRoute(rawValue: "inconnue:1"))
    }

    func testEachRouteOpensTheRightTab() {
        XCTAssertEqual(AppRoute.home.tab, 0)
        XCTAssertEqual(AppRoute.trip(UUID()).tab, 1)
        XCTAssertEqual(AppRoute.stats(.month).tab, 2)
        XCTAssertEqual(AppRoute.settings(.detection).tab, 3)
    }

    func testTestNotificationsPointToTheirScreens() {
        XCTAssertEqual(NotificationService.testRoute(for: "test.weekly"), .stats(.week))
        XCTAssertEqual(NotificationService.testRoute(for: "test.monthly"), .stats(.month))
        XCTAssertEqual(NotificationService.testRoute(for: "test.location"), .settings(.detection))
    }

    func testTripNotificationTestsOpenTheLatestTrip() {
        let id = UUID()
        for name in ["test.trip", "test.record", "test.radar"] {
            XCTAssertEqual(NotificationService.testRoute(for: name, latestTrip: id), .trip(id), name)
            XCTAssertEqual(NotificationService.testRoute(for: name), .home, name)
        }
    }

    @MainActor
    func testRouterHandsOverAPendingRouteOnlyOnce() {
        let router = AppRouter()
        let id = UUID()
        router.open(.trip(id))
        let none: StatsPeriod? = router.take { if case .stats(let p) = $0 { return p } else { return nil } }
        XCTAssertNil(none)
        XCTAssertEqual(router.pending, .trip(id))
        let taken: UUID? = router.take { if case .trip(let id) = $0 { return id } else { return nil } }
        XCTAssertEqual(taken, id)
        XCTAssertNil(router.pending)
    }

    // MARK: Silhouette de trajet

    func testGlyphKeepsTheShapeOfACurvedRoute() {
        // Un arc de 50 points dont la flèche (écart au segment direct) vaut 12 % de la longueur : ce n'est pas une droite.
        let arc = (0...50).map { i -> CGPoint in
            let t = CGFloat(i) / 50
            return CGPoint(x: 6 + 38 * t, y: 40 - 6 * 4 * t * (1 - t) * 1.0 - 4 * t)
        }
        let simplified = RouteGlyph.simplified(arc, tolerance: RouteGlyph.tolerance(for: 50))
        XCTAssertGreaterThanOrEqual(simplified.count, 4, "la courbe doit rester visible")
        XCTAssertLessThan(simplified.count, arc.count, "le bruit est tout de même gommé")
    }

    func testGlyphTurnsStayVisibleForAnLShapedRoute() {
        var points: [CGPoint] = []
        for i in 0...20 { points.append(CGPoint(x: 8, y: 8 + CGFloat(i))) }
        for i in 1...20 { points.append(CGPoint(x: 8 + CGFloat(i), y: 28)) }
        let simplified = RouteGlyph.simplified(points, tolerance: RouteGlyph.tolerance(for: 50))
        XCTAssertEqual(simplified.count, 3, "départ, coude, arrivée")
    }

    func testGlyphOfAStraightRouteIsASegment() {
        let line = (0...30).map { CGPoint(x: CGFloat($0), y: CGFloat($0) * 0.5) }
        XCTAssertEqual(RouteGlyph.simplified(line, tolerance: RouteGlyph.tolerance(for: 50)).count, 2)
    }
}
