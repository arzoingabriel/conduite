import Foundation

/// Export d'un trajet en CSV ou GPX, dans un fichier temporaire prêt à partager.
enum ExportService {
    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static func fileName(for trip: Trip, ext: String) -> String {
        let stamp = trip.startDate.formatted(.iso8601.year().month().day().dateSeparator(.dashed))
        return "Conduite-\(stamp).\(ext)"
    }

    static func csv(for trip: Trip) throws -> URL {
        var lines = ["horodatage,latitude,longitude,vitesse_kmh,altitude_m,precision_m"]
        for p in trip.sortedPoints {
            lines.append("\(iso.string(from: p.timestamp)),\(p.latitude),\(p.longitude),\(String(format: "%.1f", p.speed)),\(String(format: "%.1f", p.altitude)),\(String(format: "%.1f", p.horizontalAccuracy))")
        }
        lines.append("")
        lines.append("evenement,horodatage,latitude,longitude,gravite,valeur")
        for e in trip.sortedEvents {
            lines.append("\(e.typeRawValue),\(iso.string(from: e.timestamp)),\(e.latitude),\(e.longitude),\(e.severityRawValue),\(String(format: "%.2f", e.value))")
        }
        return try write(lines.joined(separator: "\n"), name: fileName(for: trip, ext: "csv"))
    }

    static func gpx(for trip: Trip) throws -> URL {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Conduite" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>\(escape(trip.displayName))</name></metadata>

        """
        for e in trip.sortedEvents {
            xml += "  <wpt lat=\"\(e.latitude)\" lon=\"\(e.longitude)\"><time>\(iso.string(from: e.timestamp))</time><name>\(escape(e.type.label))</name></wpt>\n"
        }
        xml += "  <trk><name>\(escape(trip.displayName))</name><trkseg>\n"
        for p in trip.sortedPoints {
            xml += "    <trkpt lat=\"\(p.latitude)\" lon=\"\(p.longitude)\"><ele>\(String(format: "%.1f", p.altitude))</ele><time>\(iso.string(from: p.timestamp))</time></trkpt>\n"
        }
        xml += "  </trkseg></trk>\n</gpx>\n"
        return try write(xml, name: fileName(for: trip, ext: "gpx"))
    }

    private static func write(_ text: String, name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
