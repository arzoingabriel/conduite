import XCTest
@testable import Conduite

final class NotificationTestSetTests: XCTestCase {
    func testTheTestSetCoversExactlyTheSixAllowedNotifications() {
        let set = NotificationService.testSet()
        XCTAssertEqual(set.count, 6)
        XCTAssertEqual(Set(set.map(\.id)).count, 6, "identifiants distincts")
        XCTAssertEqual(set.map(\.title), [
            "Trajet terminé",
            "Votre bilan hebdomadaire est prêt",
            "Votre bilan mensuel est prêt",
            "Nouvelle vitesse maximale",
            "Activez votre localisation",
            "Possible flash radar"
        ])
    }

    func testTheTestSetUsesTheRealMessageFormats() {
        let bodies = Dictionary(uniqueKeysWithValues: NotificationService.testSet().map { ($0.id, $0.body) })
        XCTAssertTrue(bodies["test.trip"]!.hasPrefix("32 min · 24"))
        XCTAssertTrue(bodies["test.trip"]!.hasSuffix(" km · 112 km/h"))
        XCTAssertEqual(bodies["test.weekly"], "Découvrez votre activité de conduite de la semaine.")
        XCTAssertEqual(bodies["test.monthly"], "Retrouvez le récapitulatif de votre activité de conduite.")
        XCTAssertEqual(bodies["test.record"], "156 km/h pendant 8 secondes")
        XCTAssertEqual(bodies["test.location"], "Autorisez l'accès à votre position pour continuer à suivre vos trajets.")
        XCTAssertEqual(bodies["test.radar"], "94 km/h au passage d'un radar limité à 80 km/h.")
    }
}
