import XCTest
import SwiftData
import UIKit
@testable import Conduite

final class VehiclePhotoTests: XCTestCase {
    func testSearchResultsAreOrderedByRelevanceAndSkipPagesWithoutImage() {
        let json = """
        {"query":{"pages":{
          "1":{"title":"Renault Clio","index":2,"thumbnail":{"source":"https://upload.wikimedia.org/a.jpg"}},
          "2":{"title":"Renault Clio V","index":1,"thumbnail":{"source":"https://upload.wikimedia.org/b.jpg"}},
          "3":{"title":"Sans image","index":3}
        }}}
        """.data(using: .utf8)!
        let found = VehiclePhotoFinder.parse(json, host: "fr.wikipedia.org")
        XCTAssertEqual(found.map(\.title), ["Renault Clio V", "Renault Clio"])
        XCTAssertEqual(found.first?.credit, "Wikipédia : Renault Clio V")
        XCTAssertEqual(found.first?.thumbnailURL.absoluteString, "https://upload.wikimedia.org/b.jpg")
    }

    func testInvalidResponsesGiveNoCandidate() {
        XCTAssertTrue(VehiclePhotoFinder.parse(Data("n'importe quoi".utf8), host: "fr.wikipedia.org").isEmpty)
        XCTAssertTrue(VehiclePhotoFinder.parse(Data("{\"query\":{}}".utf8), host: "fr.wikipedia.org").isEmpty)
    }

    func testSearchURLOnlyCarriesTheModelName() throws {
        let url = try XCTUnwrap(VehiclePhotoFinder.searchURL(model: "Renault Clio V", host: "fr.wikipedia.org"))
        let text = url.absoluteString
        XCTAssertTrue(text.hasPrefix("https://fr.wikipedia.org/w/api.php?"))
        XCTAssertTrue(text.contains("gsrsearch=Renault%20Clio%20V"))
        XCTAssertFalse(text.lowercased().contains("lat"), "aucune position ne doit partir avec la requête")
    }

    func testPhotoIsDownscaledAndThumbnailIsSmall() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 2400, height: 1200), format: format).image { ctx in
            UIColor.systemTeal.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 2400, height: 1200))
        }
        let original = try XCTUnwrap(big.jpegData(compressionQuality: 1))
        let processed = try XCTUnwrap(VehiclePhotoProcessor.process(original))

        let photo = try XCTUnwrap(UIImage(data: processed.photo))
        let thumb = try XCTUnwrap(UIImage(data: processed.thumb))
        XCTAssertLessThanOrEqual(max(photo.size.width, photo.size.height), 1000)
        XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height), 240)
        XCTAssertEqual(photo.size.width / photo.size.height, 2, accuracy: 0.02, "les proportions sont conservées")
        XCTAssertLessThan(processed.thumb.count, processed.photo.count)
        XCTAssertNil(VehiclePhotoProcessor.process(Data("pas une image".utf8)))
    }

    @MainActor
    func testVehiclePhotoIsStoredAndShownInLists() throws {
        let container = try ModelContainer(for: Persistence.schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        let context = container.mainContext
        let vehicle = Vehicle(name: "Renault Clio V", plate: "AB-123-CD")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        let processed = try XCTUnwrap(VehiclePhotoProcessor.process(try XCTUnwrap(image.pngData())))
        vehicle.photoData = processed.photo
        vehicle.thumbData = processed.thumb
        vehicle.photoCredit = "Wikipédia : Renault Clio V"
        context.insert(vehicle)
        try context.save()

        let fetched = try XCTUnwrap(try context.fetch(FetchDescriptor<Vehicle>()).first)
        XCTAssertEqual(fetched.photoData, processed.photo)
        XCTAssertEqual(fetched.photoCredit, "Wikipédia : Renault Clio V")
        XCTAssertNotNil(VehicleImageCache.thumb(for: fetched))
        XCTAssertNotNil(VehicleImageCache.photo(for: fetched))
        XCTAssertNil(VehicleImageCache.thumb(for: Vehicle(name: "Sans photo")), "sans photo : initiales à la place")
    }

    // MARK: Détourage du fond blanc

    private func alpha(of image: UIImage, x: Int, y: Int) -> UInt8 {
        let cg = image.cgImage!
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: -(cg.height - 1 - y), width: cg.width, height: cg.height))
        return pixel[3]
    }

    func testWhiteBackgroundBecomesTransparentButCarBodyAndHighlightsStay() {
        let size = CGSize(width: 120, height: 80)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill(); context.fill(CGRect(x: 20, y: 20, width: 80, height: 40))
            UIColor.white.setFill(); context.fill(CGRect(x: 50, y: 30, width: 20, height: 10))   // reflet : reste opaque
        }
        let result = VehiclePhotoProcessor.removingWhiteBackground(source)
        XCTAssertEqual(alpha(of: result, x: 2, y: 2), 0, "le fond blanc relié aux bords devient transparent")
        XCTAssertEqual(alpha(of: result, x: 30, y: 30), 255, "la carrosserie reste opaque")
        XCTAssertEqual(alpha(of: result, x: 60, y: 35), 255, "un reflet blanc à l'intérieur n'est pas troué")
        XCTAssertEqual(result.size, source.size)
    }

    func testPhotoWithoutWhiteBorderIsLeftUntouched() {
        let size = CGSize(width: 60, height: 40)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let source = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        let result = VehiclePhotoProcessor.removingWhiteBackground(source)
        XCTAssertEqual(alpha(of: result, x: 1, y: 1), 255)
    }
}
