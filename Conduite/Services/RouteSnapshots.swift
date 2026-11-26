import Foundation
import MapKit
import SwiftUI

/// Cadrage des cartes de la liste des trajets.
enum RouteFraming {
    /// Région carrée (en mètres) qui contient tout le tracé avec de l'air autour. Plancher : on ne zoome jamais à l'excès.
    static func region(for path: [GeoPoint]) -> MKCoordinateRegion? {
        guard let minLat = path.map(\.latitude).min(), let maxLat = path.map(\.latitude).max(),
              let minLon = path.map(\.longitude).min(), let maxLon = path.map(\.longitude).max() else { return nil }
        let midLat = (minLat + maxLat) / 2
        let midLon = (minLon + maxLon) / 2
        let cosLat = max(cos(midLat * .pi / 180), 0.1)
        let side = max(max(maxLat - minLat, (maxLon - minLon) * cosLat) * 1.7, 0.004)
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: midLat, longitude: midLon),
                                  span: MKCoordinateSpan(latitudeDelta: side, longitudeDelta: side / cosLat))
    }
}

/// Bandeau carte d'une ligne de la liste : la vraie carte satellite (Apple Plans), cadrée sur le tracé, non interactive,
/// avec le tracé dessiné dessus, et qui se fond dans la carte du trajet. Sans tracé, une silhouette sur fond neutre.
struct RouteMapBanner: View {
    let id: UUID
    let path: [GeoPoint]
    var width: CGFloat = 116
    var height: CGFloat = 108

    private var coordinates: [CLLocationCoordinate2D] {
        path.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
    }

    var body: some View {
        ZStack {
            Theme.cardStrong
            if let region = RouteFraming.region(for: path), coordinates.count > 1 {
                Map(initialPosition: .region(region), interactionModes: []) {
                    // Liseré sombre sous le trait blanc : le tracé ressort sur n'importe quelle imagerie.
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.black.opacity(0.4), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: coordinates)
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    if let start = coordinates.first {
                        Annotation("", coordinate: start, anchor: .center) {
                            Circle().fill(Color.black.opacity(0.55)).frame(width: 11, height: 11)
                                .overlay(Circle().stroke(Color.white, lineWidth: 2))
                        }
                    }
                    if let end = coordinates.last {
                        Annotation("", coordinate: end, anchor: .center) {
                            Circle().fill(Color.white).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.black.opacity(0.35), lineWidth: 1))
                        }
                    }
                }
                .mapStyle(.imagery(elevation: .flat))
                .mapControlVisibility(.hidden)
                .allowsHitTesting(false)
                // Léger voile sombre : le tracé blanc reste lisible sur les zones claires.
                .overlay(Color.black.opacity(0.16))
            } else {
                RouteGlyph(path: path, size: min(width, height) * 0.62)
            }
        }
        .frame(width: width, height: height)
        .clipped()
        // Fondu vers la carte de la ligne : l'image se dissout dans le fond, sans bord net.
        .overlay {
            LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: Theme.card, location: 1)],
                           startPoint: .leading, endPoint: .trailing)
        }
        .accessibilityHidden(true)
    }
}
