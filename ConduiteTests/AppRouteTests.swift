import XCTest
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
}
