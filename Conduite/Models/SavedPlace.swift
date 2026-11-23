import Foundation
import SwiftData
import CoreLocation

/// Lieu favori (Maison, Travail…) utilisé pour nommer automatiquement les trajets.
@Model
final class SavedPlace {
    var id: UUID = UUID()
    var name: String = ""
    var icon: String = "mappin.circle.fill"
    var latitude: Double = 0
    var longitude: Double = 0
    /// Mètres.
    var radius: Double = 200

    init(name: String = "", icon: String = "mappin.circle.fill", latitude: Double = 0, longitude: Double = 0) {
        self.name = name
        self.icon = icon
        self.latitude = latitude
        self.longitude = longitude
    }

    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
}
