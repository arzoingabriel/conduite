import XCTest
import MapKit
@testable import Conduite

final class RouteSnapshotTests: XCTestCase {
    private let route = [GeoPoint(latitude: 48.99, longitude: 2.36), GeoPoint(latitude: 48.995, longitude: 2.38),
                         GeoPoint(latitude: 48.97, longitude: 2.41)]

    func testRegionContainsTheWholeRouteAndIsSquareInMeters() throws {
        let region = try XCTUnwrap(RouteSnapshotStore.region(for: route))
        for point in route {
            XCTAssertLessThanOrEqual(abs(point.latitude - region.center.latitude), region.span.latitudeDelta / 2)
            XCTAssertLessThanOrEqual(abs(point.longitude - region.center.longitude), region.span.longitudeDelta / 2)
        }
        let heightMeters = region.span.latitudeDelta * 111_000
        let widthMeters = region.span.longitudeDelta * 111_000 * cos(region.center.latitude * .pi / 180)
        XCTAssertEqual(heightMeters, widthMeters, accuracy: heightMeters * 0.01, "le cadre est carré")
    }

    func testTinyRouteDoesNotZoomInTooFar() throws {
        let tiny = [GeoPoint(latitude: 48.0, longitude: 2.0), GeoPoint(latitude: 48.00001, longitude: 2.00001)]
        let region = try XCTUnwrap(RouteSnapshotStore.region(for: tiny))
        XCTAssertGreaterThanOrEqual(region.span.latitudeDelta, 0.004)
    }

    func testEmptyRouteHasNoRegion() {
        XCTAssertNil(RouteSnapshotStore.region(for: []))
    }

    func testCacheKeyIsStableAndChangesWithTheRoute() {
        let id = UUID()
        let a = RouteSnapshotStore.cacheKey(id: id, path: route, size: CGSize(width: 216, height: 208), scale: 3)
        XCTAssertEqual(a, RouteSnapshotStore.cacheKey(id: id, path: route, size: CGSize(width: 216, height: 208), scale: 3))
        XCTAssertNotEqual(a, RouteSnapshotStore.cacheKey(id: id, path: Array(route.dropLast()), size: CGSize(width: 216, height: 208), scale: 3))
        XCTAssertNotEqual(a, RouteSnapshotStore.cacheKey(id: id, path: route, size: CGSize(width: 216, height: 208), scale: 2))
        XCTAssertNotEqual(a, RouteSnapshotStore.cacheKey(id: UUID(), path: route, size: CGSize(width: 216, height: 208), scale: 3))
    }

    func testRoundedPathKeepsTheEndpoints() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 20, y: 0), CGPoint(x: 20, y: 20)]
        let bounds = RouteGlyph.roundedPath(points, radius: 4).boundingRect
        XCTAssertEqual(bounds.minX, 0, accuracy: 0.5)
        XCTAssertEqual(bounds.maxX, 20, accuracy: 0.5)
        XCTAssertEqual(bounds.maxY, 20, accuracy: 0.5)
    }

    func testBlankMapTilesAreRejected() {
        let size = CGSize(width: 64, height: 64)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let flat = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.78, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
        }
        XCTAssertTrue(RouteSnapshotStore.isBlank(flat))

        let textured = UIGraphicsImageRenderer(size: size, format: format).image { context in
            for x in stride(from: 0, to: 64, by: 8) {
                for y in stride(from: 0, to: 64, by: 8) {
                    UIColor(white: CGFloat((x / 8 + y / 8) % 2 == 0 ? 0.15 : 0.7), alpha: 1).setFill()
                    context.fill(CGRect(x: x, y: y, width: 8, height: 8))
                }
            }
        }
        XCTAssertFalse(RouteSnapshotStore.isBlank(textured))
    }
}
