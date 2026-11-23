import Foundation
import SwiftData
import CoreLocation

@Model
final class DrivingEvent {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var latitude: Double = 0
    var longitude: Double = 0
    /// Stocké en String pour une compatibilité CloudKit sans faille.
    var typeRawValue: String = EventType.hardBraking.rawValue
    var severityRawValue: String = EventSeverity.moderate.rawValue
    /// Force G enregistrée, ou vitesse en km/h pour `.speedingPeak`.
    var value: Double = 0
    /// Vitesse du véhicule au moment de l'événement (km/h).
    var speedKmh: Double = 0
    var trip: Trip?

    init(type: EventType = .hardBraking,
         severity: EventSeverity = .moderate,
         value: Double = 0,
         timestamp: Date = Date(),
         latitude: Double = 0,
         longitude: Double = 0) {
        self.typeRawValue = type.rawValue
        self.severityRawValue = severity.rawValue
        self.value = value
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
    }

    var type: EventType {
        get { EventType(rawValue: typeRawValue) ?? .hardBraking }
        set { typeRawValue = newValue.rawValue }
    }

    var severity: EventSeverity {
        get { EventSeverity(rawValue: severityRawValue) ?? .moderate }
        set { severityRawValue = newValue.rawValue }
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
