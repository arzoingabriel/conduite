import Foundation
import UIKit
import SwiftData

enum ExportError: LocalizedError {
    case unreadable
    case unsupportedVersion(Int)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Ce fichier n'est pas une sauvegarde Conduite valide."
        case .unsupportedVersion(let v): return "Sauvegarde de version \(v) non prise en charge par cette app."
        }
    }
}

// MARK: - Structure de la sauvegarde JSON (export complet et restauration)

struct ExportBundle: Codable {
    var format = "conduite-export"
    var version = 2
    var exportedAt = Date()
    var units = "distances en mètres, vitesses en km/h, durées en secondes, dates ISO 8601 (UTC), coordonnées WGS84"
    var vehicles: [VehicleExport] = []
    var fuelEntries: [FuelExport] = []
    var places: [PlaceExport] = []
    var trips: [TripExport] = []
}

struct VehicleExport: Codable {
    let id: UUID; let name: String; let plate: String; let fuelType: String
    let baseOdometerKm: Double; let baseDate: Date; let createdAt: Date
    let parkedLatitude: Double; let parkedLongitude: Double; let parkedAt: Date?
    let parkedAccuracy: Double; let parkedConfidence: Double
}

struct FuelExport: Codable {
    let id: UUID; let vehicleId: UUID?; let date: Date
    let quantity: Double; let totalCost: Double; let odometerKm: Double; let isFullTank: Bool
}

struct PlaceExport: Codable {
    let id: UUID; let name: String; let icon: String
    let latitude: Double; let longitude: Double; let radius: Double
}

struct TripExport: Codable {
    let id: UUID; let name: String; let vehicleId: UUID?
    let startDate: Date; let endDate: Date?
    let distance: Double; let duration: Double; let movingDuration: Double
    let averageSpeed: Double; let maxSpeed: Double
    let isDriver: Bool; let transport: String; let transitConfidence: Double; let isModeUserSet: Bool
    let isAutoDetected: Bool; let stopCount: Int; let maxSpeedHoldSeconds: Double
    let estimatedMeters: Double; let nightMeters: Double; let nightSeconds: Double
    let startPlaceName: String; let endPlaceName: String
    let analysis: TripAnalysis
    let points: [PointExport]
    let events: [EventExport]
}

struct PointExport: Codable {
    let timestamp: Date; let latitude: Double; let longitude: Double
    let speedKmh: Double; let altitude: Double
    /// Précision horizontale en mètres : indicateur de fiabilité de la mesure.
    let horizontalAccuracy: Double
}

struct EventExport: Codable {
    let id: UUID; let timestamp: Date; let latitude: Double; let longitude: Double
    let type: String; let severity: String; let value: Double; let speedKmh: Double
}

/// Exports et restauration. Les valeurs estimées restent signalées comme telles dans les fichiers.
enum ExportService {
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().dateSeparator(.dash))
    }

    private static func write(_ text: String, name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func csvField(_ text: String) -> String {
        text.contains(",") || text.contains("\"") || text.contains("\n")
            ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    private static func num(_ value: Double, _ decimals: Int = 2) -> String { String(format: "%.\(decimals)f", value) }

    // MARK: CSV

    /// Un trajet : positions puis événements, arrêts et dépassements.
    static func csv(for trip: Trip) throws -> URL {
        var lines = ["horodatage,latitude,longitude,vitesse_kmh,altitude_m,precision_m"]
        for p in trip.sortedPoints {
            lines.append("\(iso.string(from: p.timestamp)),\(p.latitude),\(p.longitude),\(num(p.speed, 1)),\(num(p.altitude, 1)),\(num(p.horizontalAccuracy, 1))")
        }
        lines.append("")
        lines.append("evenement,horodatage,latitude,longitude,gravite,valeur,vitesse_kmh")
        for e in trip.sortedEvents {
            lines.append("\(e.typeRawValue),\(iso.string(from: e.timestamp)),\(e.latitude),\(e.longitude),\(e.severityRawValue),\(num(e.value)),\(num(e.speedKmh, 1))")
        }
        let analysis = trip.analysis
        lines.append("")
        lines.append("arret,debut,fin,duree_s,latitude,longitude,type")
        for s in analysis.stops {
            lines.append("arret,\(iso.string(from: s.start)),\(iso.string(from: s.end)),\(num(s.duration, 0)),\(s.latitude),\(s.longitude),\(s.kind.rawValue)")
        }
        lines.append("")
        lines.append("depassement,debut,fin,duree_s,vitesse_max_kmh,limitation_kmh,route")
        for d in analysis.speeding {
            lines.append("depassement,\(iso.string(from: d.start)),\(iso.string(from: d.end)),\(num(d.duration, 0)),\(num(d.maxKmh, 1)),\(num(d.limitKmh, 0)),\(csvField(d.roadName ?? ""))")
        }
        lines.append("")
        lines.append("perte_signal,debut,fin,duree_s,distance_estimee_m,reconstituee")
        for g in analysis.gaps {
            lines.append("perte_signal,\(iso.string(from: g.start)),\(iso.string(from: g.end)),\(num(g.duration, 0)),\(num(g.estimatedMeters, 0)),\(g.isPlausible ? "estimation" : "non")")
        }
        return try write(lines.joined(separator: "\n"), name: "Conduite-trajet-\(stamp(trip.startDate)).csv")
    }

    /// Historique de tous les trajets, une ligne par trajet.
    static func tripsCSV(_ trips: [Trip]) throws -> URL {
        var lines = ["id,debut,fin,nom,vehicule,conducteur,mode,distance_km,duree_s,duree_mouvement_s,vitesse_moy_globale_kmh,vitesse_moy_mouvement_kmh,vitesse_max_kmh,arrets,depart,arrivee,nuit_km,estime_km,depassements_detectes"]
        for t in trips.sorted(by: { $0.startDate < $1.startDate }) where t.isFinished {
            lines.append([t.id.uuidString, iso.string(from: t.startDate), t.endDate.map { iso.string(from: $0) } ?? "",
                          csvField(t.name), csvField(t.vehicle?.name ?? ""), t.isDriver ? "oui" : "non", t.transportRawValue,
                          num(t.distance / 1000), num(t.duration, 0), num(t.movingDuration, 0),
                          num(t.averageOverallSpeed, 1), num(t.averageMovingSpeed, 1), num(t.maxSpeed, 1),
                          String(t.stopCount), csvField(t.startPlaceName), csvField(t.endPlaceName),
                          num(t.nightMeters / 1000), num(t.estimatedMeters / 1000), String(t.analysis.speeding.count)]
                .joined(separator: ","))
        }
        return try write(lines.joined(separator: "\n"), name: "Conduite-trajets-\(stamp(Date())).csv")
    }

    /// Statistiques par période (conducteur uniquement).
    static func statsCSV(_ trips: [Trip]) throws -> URL {
        let stats = StatsViewModel(trips: trips)
        var lines = ["periode,trajets,distance_km,duree_s,duree_mouvement_s,vitesse_moy_globale_kmh,vitesse_moy_mouvement_kmh,vitesse_max_kmh"]
        for period in StatsPeriod.allCases {
            let s = stats.summary(for: period)
            lines.append("\(period.rawValue),\(s.count),\(num(s.distance / 1000)),\(num(s.duration, 0)),\(num(s.movingDuration, 0)),\(num(s.averageSpeed, 1)),\(num(s.averageMovingSpeed, 1)),\(num(s.maxSpeed, 1))")
        }
        return try write(lines.joined(separator: "\n"), name: "Conduite-statistiques-\(stamp(Date())).csv")
    }

    // MARK: GPX

    static func gpx(for trip: Trip) throws -> URL {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Conduite" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>\(escape(trip.displayName))</name></metadata>

        """
        for e in trip.sortedEvents {
            xml += "  <wpt lat=\"\(e.latitude)\" lon=\"\(e.longitude)\"><time>\(iso.string(from: e.timestamp))</time><name>\(escape(e.type.label))</name></wpt>\n"
        }
        if let parking = trip.analysis.parking {
            xml += "  <wpt lat=\"\(parking.latitude)\" lon=\"\(parking.longitude)\"><time>\(iso.string(from: parking.date))</time><name>Stationnement (±\(Int(parking.accuracyMeters)) m)</name></wpt>\n"
        }
        xml += "  <trk><name>\(escape(trip.displayName))</name><trkseg>\n"
        for p in trip.sortedPoints {
            xml += "    <trkpt lat=\"\(p.latitude)\" lon=\"\(p.longitude)\"><ele>\(num(p.altitude, 1))</ele><time>\(iso.string(from: p.timestamp))</time></trkpt>\n"
        }
        xml += "  </trkseg></trk>\n</gpx>\n"
        return try write(xml, name: "Conduite-\(stamp(trip.startDate)).gpx")
    }

    // MARK: JSON

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    static func export(_ trip: Trip) -> TripExport {
        TripExport(id: trip.id, name: trip.name, vehicleId: trip.vehicle?.id,
                   startDate: trip.startDate, endDate: trip.endDate,
                   distance: trip.distance, duration: trip.duration, movingDuration: trip.movingDuration,
                   averageSpeed: trip.averageOverallSpeed, maxSpeed: trip.maxSpeed,
                   isDriver: trip.isDriver, transport: trip.transportRawValue, transitConfidence: trip.transitConfidence,
                   isModeUserSet: trip.isModeUserSet, isAutoDetected: trip.isAutoDetected,
                   stopCount: trip.stopCount, maxSpeedHoldSeconds: trip.maxSpeedHoldSeconds,
                   estimatedMeters: trip.estimatedMeters, nightMeters: trip.nightMeters, nightSeconds: trip.nightSeconds,
                   startPlaceName: trip.startPlaceName, endPlaceName: trip.endPlaceName,
                   analysis: trip.analysis,
                   points: trip.sortedPoints.map {
                       PointExport(timestamp: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                                   speedKmh: $0.speed, altitude: $0.altitude, horizontalAccuracy: $0.horizontalAccuracy)
                   },
                   events: trip.sortedEvents.map {
                       EventExport(id: $0.id, timestamp: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                                   type: $0.typeRawValue, severity: $0.severityRawValue, value: $0.value, speedKmh: $0.speedKmh)
                   })
    }

    static func json(for trip: Trip) throws -> URL {
        var bundle = ExportBundle()
        bundle.trips = [export(trip)]
        let data = try encoder().encode(bundle)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Conduite-trajet-\(stamp(trip.startDate)).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Export complet : véhicules, pleins, lieux, trajets avec positions, événements et analyses.
    @MainActor
    static func fullJSON(context: ModelContext) throws -> URL {
        var bundle = ExportBundle()
        let vehicles = (try? context.fetch(FetchDescriptor<Vehicle>())) ?? []
        bundle.vehicles = vehicles.map {
            VehicleExport(id: $0.id, name: $0.name, plate: $0.plate, fuelType: $0.fuelTypeRawValue,
                          baseOdometerKm: $0.baseOdometerKm, baseDate: $0.baseDate, createdAt: $0.createdAt,
                          parkedLatitude: $0.parkedLatitude, parkedLongitude: $0.parkedLongitude, parkedAt: $0.parkedAt,
                          parkedAccuracy: $0.parkedAccuracy, parkedConfidence: $0.parkedConfidence)
        }
        for vehicle in vehicles {
            for f in vehicle.fuelEntries ?? [] {
                bundle.fuelEntries.append(FuelExport(id: f.id, vehicleId: vehicle.id, date: f.date, quantity: f.quantity,
                                                     totalCost: f.totalCost, odometerKm: f.odometerKm, isFullTank: f.isFullTank))
            }
        }
        bundle.places = ((try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []).map {
            PlaceExport(id: $0.id, name: $0.name, icon: $0.icon, latitude: $0.latitude, longitude: $0.longitude, radius: $0.radius)
        }
        let trips = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.endDate != nil }))) ?? []
        bundle.trips = trips.sorted { $0.startDate < $1.startDate }.map(export)
        let data = try encoder().encode(bundle)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Conduite-sauvegarde-\(stamp(Date())).json")
        try data.write(to: url, options: .atomic)
        return url
    }

    struct ImportResult {
        var trips = 0, vehicles = 0, places = 0, fuel = 0, skipped = 0
    }

    /// Restaure une sauvegarde. Fusion par identifiant : rien n'est jamais supprimé ni écrasé.
    @MainActor
    static func importJSON(from url: URL, context: ModelContext) throws -> ImportResult {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let bundle = try? decoder.decode(ExportBundle.self, from: data), bundle.format == "conduite-export" else {
            throw ExportError.unreadable
        }
        guard bundle.version <= 2 else { throw ExportError.unsupportedVersion(bundle.version) }

        var result = ImportResult()
        var vehicles = Dictionary(uniqueKeysWithValues: ((try? context.fetch(FetchDescriptor<Vehicle>())) ?? []).map { ($0.id, $0) })
        let existingTrips = Set(((try? context.fetch(FetchDescriptor<Trip>())) ?? []).map(\.id))
        let existingPlaces = Set(((try? context.fetch(FetchDescriptor<SavedPlace>())) ?? []).map(\.id))
        let existingFuel = Set(((try? context.fetch(FetchDescriptor<FuelEntry>())) ?? []).map(\.id))

        for v in bundle.vehicles where vehicles[v.id] == nil {
            let vehicle = Vehicle(name: v.name, plate: v.plate, fuelType: FuelType(rawValue: v.fuelType) ?? .petrol, odometerKm: v.baseOdometerKm)
            vehicle.id = v.id; vehicle.baseDate = v.baseDate; vehicle.createdAt = v.createdAt
            vehicle.parkedLatitude = v.parkedLatitude; vehicle.parkedLongitude = v.parkedLongitude; vehicle.parkedAt = v.parkedAt
            vehicle.parkedAccuracy = v.parkedAccuracy; vehicle.parkedConfidence = v.parkedConfidence
            context.insert(vehicle)
            vehicles[v.id] = vehicle
            result.vehicles += 1
        }
        for f in bundle.fuelEntries where !existingFuel.contains(f.id) {
            let entry = FuelEntry(date: f.date, quantity: f.quantity, totalCost: f.totalCost, odometerKm: f.odometerKm, isFullTank: f.isFullTank)
            entry.id = f.id
            context.insert(entry)
            entry.vehicle = f.vehicleId.flatMap { vehicles[$0] }
            result.fuel += 1
        }
        for p in bundle.places where !existingPlaces.contains(p.id) {
            let place = SavedPlace(name: p.name, icon: p.icon, latitude: p.latitude, longitude: p.longitude)
            place.id = p.id; place.radius = p.radius
            context.insert(place)
            result.places += 1
        }
        for t in bundle.trips {
            guard !existingTrips.contains(t.id) else { result.skipped += 1; continue }
            let trip = Trip(startDate: t.startDate, isAutoDetected: t.isAutoDetected)
            trip.id = t.id; trip.name = t.name; trip.endDate = t.endDate
            trip.distance = t.distance; trip.duration = t.duration; trip.movingDuration = t.movingDuration
            trip.averageSpeed = t.averageSpeed; trip.maxSpeed = t.maxSpeed
            trip.isDriver = t.isDriver; trip.transportRawValue = t.transport; trip.transitConfidence = t.transitConfidence
            trip.isModeUserSet = t.isModeUserSet; trip.stopCount = t.stopCount; trip.maxSpeedHoldSeconds = t.maxSpeedHoldSeconds
            trip.estimatedMeters = t.estimatedMeters; trip.nightMeters = t.nightMeters; trip.nightSeconds = t.nightSeconds
            trip.startPlaceName = t.startPlaceName; trip.endPlaceName = t.endPlaceName
            trip.analysis = t.analysis
            context.insert(trip)
            trip.vehicle = t.vehicleId.flatMap { vehicles[$0] }
            for p in t.points {
                let point = LocationPoint(timestamp: p.timestamp, latitude: p.latitude, longitude: p.longitude,
                                          speed: p.speedKmh, altitude: p.altitude, horizontalAccuracy: p.horizontalAccuracy)
                context.insert(point)
                point.trip = trip
            }
            for e in t.events {
                let event = DrivingEvent(type: EventType(rawValue: e.type) ?? .hardBraking,
                                         severity: EventSeverity(rawValue: e.severity) ?? .moderate,
                                         value: e.value, timestamp: e.timestamp, latitude: e.latitude, longitude: e.longitude)
                event.id = e.id; event.speedKmh = e.speedKmh
                context.insert(event)
                event.trip = trip
            }
            TripAnalyzerPathRestore.restorePath(trip)
            result.trips += 1
        }
        try context.save()
        return result
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}

/// Recalcule la trajectoire compacte d'un trajet restauré (utilisée pour les comparaisons).
enum TripAnalyzerPathRestore {
    static func restorePath(_ trip: Trip) {
        trip.routePathJSON = TripAnalyzer.encodePath(TripAnalyzer.samples(from: trip), count: 40)
    }
}
