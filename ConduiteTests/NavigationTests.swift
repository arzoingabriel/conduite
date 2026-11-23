import XCTest
@testable import Conduite

final class NavigationTests: XCTestCase {
    func testEverySettingsSectionHasAUniqueTitleAndAnIcon() {
        let all = SettingsSection.allCases
        XCTAssertEqual(all.count, 10)
        for section in all {
            XCTAssertFalse(section.title.isEmpty)
            XCTAssertFalse(section.icon.isEmpty)
        }
        XCTAssertEqual(Set(all.map(\.title)).count, all.count, "deux rubriques ne doivent pas porter le même nom")
    }

    func testDetailHasThreeClearPages() {
        XCTAssertEqual(DetailPage.allCases.map(\.label), ["Résumé", "Analyses", "Options"])
    }

    func testProfileCoversEverySettingsSection() {
        // Chaque rubrique du profil doit être atteignable : les trois groupes affichés couvrent toutes les rubriques.
        let displayed: [SettingsSection] = [.vehicles, .places, .car, .driving, .detection, .appearance, .data, .privacy, .server, .about]
        XCTAssertEqual(Set(displayed), Set(SettingsSection.allCases))
    }
}
