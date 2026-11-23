import Foundation
import SwiftData
import CoreLocation

@Model
final class LocationPoint {
    var timestamp: Date = Date()
    var latitude: Double = 0
    var longitude: Double = 0
    /// km/h (lissée).
    var speed: Double = 0
    var altitude: Double = 0
    var horizontalAccuracy: Double = 0
    var trip: Trip?

    init(timestamp: Date = Date(),
         latitude: Double = 0,
         longitude: Double = 0,
         speed: Double = 0,
         altitude: Double = 0,
         horizontalAccuracy: Double = 0) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.speed = speed
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
    }
}

extension LocationPoint {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}
