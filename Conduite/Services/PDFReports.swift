import Foundation
import UIKit
import CoreLocation

/// Petit moteur de mise en page PDF (A4) : texte, tableaux, tracé du parcours et courbe de vitesse.
private final class PDFCanvas {
    let ctx: UIGraphicsPDFRendererContext
    let width: CGFloat = 595
    let height: CGFloat = 842
    let margin: CGFloat = 40
    var y: CGFloat = 40

    init(ctx: UIGraphicsPDFRendererContext) {
        self.ctx = ctx
        newPage()
    }

    var contentWidth: CGFloat { width - 2 * margin }

    func newPage() {
        ctx.beginPage()
        y = margin
    }

    func ensure(_ needed: CGFloat) {
        if y + needed > height - margin { newPage() }
    }

    @discardableResult
    func text(_ string: String, size: CGFloat = 11, bold: Bool = false, color: UIColor = .black, indent: CGFloat = 0, after: CGFloat = 4) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
            .foregroundColor: color
        ]
        let w = contentWidth - indent
        let box = (string as NSString).boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                                                    options: [.usesLineFragmentOrigin], attributes: attributes, context: nil)
        ensure(box.height + after)
        (string as NSString).draw(in: CGRect(x: margin + indent, y: y, width: w, height: box.height + 1), withAttributes: attributes)
        y += box.height + after
        return box.height
    }

    func row(_ label: String, _ value: String, bold: Bool = false) {
        let font = UIFont.systemFont(ofSize: 11, weight: bold ? .semibold : .regular)
        let gray: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.darkGray]
        let black: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        ensure(18)
        (label as NSString).draw(in: CGRect(x: margin, y: y, width: contentWidth * 0.55, height: 16), withAttributes: gray)
        (value as NSString).draw(in: CGRect(x: margin + contentWidth * 0.55, y: y, width: contentWidth * 0.45, height: 16), withAttributes: black)
        y += 17
    }

    func divider() {
        ensure(10)
        UIColor(white: 0.85, alpha: 1).setStroke()
        let path = UIBezierPath()
        path.move(to: CGPoint(x: margin, y: y + 3))
        path.addLine(to: CGPoint(x: width - margin, y: y + 3))
        path.lineWidth = 0.5
        path.stroke()
        y += 10
    }

    func heading(_ string: String) {
        y += 6
        text(string, size: 14, bold: true, color: UIColor(red: 0.12, green: 0.42, blue: 1, alpha: 1), after: 6)
    }

    /// Tracé du parcours (sans fond de carte) avec départ, arrivée, arrêts et événements.
    func route(_ samples: [TrackSample], events: [DrivingEvent], stops: [StopRecord], height h: CGFloat = 200) {
        ensure(h + 10)
        let rect = CGRect(x: margin, y: y, width: contentWidth, height: h)
        UIColor(white: 0.96, alpha: 1).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 8).fill()
        guard samples.count > 1 else { y += h + 10; return }

        let lats = samples.map(\.latitude), lons = samples.map(\.longitude)
        let minLat = lats.min()!, maxLat = lats.max()!, minLon = lons.min()!, maxLon = lons.max()!
        let kx = cos((minLat + maxLat) / 2 * .pi / 180)
        let spanX = max((maxLon - minLon) * kx, 1e-5), spanY = max(maxLat - minLat, 1e-5)
        let scale = min((rect.width - 24) / spanX, (rect.height - 24) / spanY)
        let offsetX = rect.midX - (spanX * scale) / 2
        let offsetY = rect.midY + (spanY * scale) / 2

        func map(_ lat: Double, _ lon: Double) -> CGPoint {
            CGPoint(x: offsetX + (lon - minLon) * kx * scale, y: offsetY - (lat - minLat) * scale)
        }
        let limit = AppSettings.speedLimit
        for index in 1..<samples.count {
            let a = samples[index - 1], b = samples[index]
            let band = SpeedBand.from(b.speedKmh, limit: limit)
            let color: UIColor = band == .low ? UIColor(red: 0.09, green: 0.64, blue: 0.29, alpha: 1)
                : (band == .mid ? UIColor(red: 0.88, green: 0.53, blue: 0, alpha: 1) : UIColor(red: 0.86, green: 0.15, blue: 0.15, alpha: 1))
            color.setStroke()
            let path = UIBezierPath()
            path.move(to: map(a.latitude, a.longitude))
            path.addLine(to: map(b.latitude, b.longitude))
            path.lineWidth = 2
            path.stroke()
        }
        func dot(_ p: CGPoint, _ color: UIColor, _ r: CGFloat) {
            color.setFill()
            UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)).fill()
        }
        for stop in stops where stop.kind != .parking { dot(map(stop.latitude, stop.longitude), .gray, 2.5) }
        for event in events { dot(map(event.latitude, event.longitude), .systemOrange, 3.5) }
        dot(map(samples.first!.latitude, samples.first!.longitude), .systemGreen, 5)
        dot(map(samples.last!.latitude, samples.last!.longitude), .systemBlue, 5)
        y += h + 10
    }

    func speedChart(_ samples: [TrackSample], height h: CGFloat = 110) {
        ensure(h + 24)
        let rect = CGRect(x: margin, y: y, width: contentWidth, height: h)
        UIColor(white: 0.96, alpha: 1).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: 8).fill()
        guard samples.count > 1, let first = samples.first?.time, let last = samples.last?.time, last > first else { y += h + 10; return }
        let maxSpeed = max(samples.map(\.speedKmh).max() ?? 10, 10) * 1.1
        let total = last.timeIntervalSince(first)
        let path = UIBezierPath()
        for (index, s) in samples.enumerated() {
            let p = CGPoint(x: rect.minX + 8 + (rect.width - 16) * s.time.timeIntervalSince(first) / total,
                            y: rect.maxY - 8 - (rect.height - 16) * s.speedKmh / maxSpeed)
            index == 0 ? path.move(to: p) : path.addLine(to: p)
        }
        UIColor(red: 0.12, green: 0.42, blue: 1, alpha: 1).setStroke()
        path.lineWidth = 1.5
        path.stroke()
        let label: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.darkGray]
        ("\(Int(maxSpeed)) km/h" as NSString).draw(at: CGPoint(x: rect.minX + 10, y: rect.minY + 3), withAttributes: label)
        y += h + 10
    }

    func bars(_ values: [(label: String, value: Double)], height h: CGFloat = 90) {
        ensure(h + 24)
        let rect = CGRect(x: margin, y: y, width: contentWidth, height: h)
        let maxValue = max(values.map(\.value).max() ?? 1, 1)
        let slot = rect.width / CGFloat(max(values.count, 1))
        let label: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.darkGray]
        for (index, item) in values.enumerated() {
            let barH = (h - 16) * CGFloat(item.value / maxValue)
            UIColor(red: 0.12, green: 0.42, blue: 1, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: rect.minX + CGFloat(index) * slot + slot * 0.2, y: rect.minY + (h - 16) - barH,
                                             width: slot * 0.6, height: barH), cornerRadius: 3).fill()
            (item.label as NSString).draw(at: CGPoint(x: rect.minX + CGFloat(index) * slot + slot * 0.2, y: rect.maxY - 12), withAttributes: label)
        }
        y += h + 10
    }
}

extension ExportService {
    private static func pdfURL(_ name: String, data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func fmtDate(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute())
    }

    /// Rapport détaillé d'un trajet.
    @MainActor
    static func pdf(for trip: Trip, fuelEstimate: FuelTripEstimate?) throws -> URL {
        let analysis = trip.analysis
        let samples = TripAnalyzer.samples(from: trip)
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let data = renderer.pdfData { context in
            let c = PDFCanvas(ctx: context)
            c.text("Conduite · Rapport de trajet", size: 11, color: .darkGray)
            c.text(trip.displayName, size: 22, bold: true, after: 2)
            c.text("\(fmtDate(trip.startDate)) → \(Fmt.time(trip.endDate ?? trip.startDate))", size: 11, color: .darkGray)
            if let vehicle = trip.vehicle { c.text("Véhicule : \(vehicle.name) \(vehicle.plate)", size: 11, color: .darkGray) }
            if trip.transport == .transit { c.text("Déplacement détecté comme transport en commun (estimation).", size: 10, color: .systemOrange) }
            c.divider()

            c.heading("Essentiel")
            c.row("Distance", Fmt.km(trip.distance), bold: true)
            c.row("Durée", Fmt.duration(trip.duration), bold: true)
            c.row("Vitesse moyenne globale", "\(Fmt.speed(trip.averageOverallSpeed)) km/h")
            c.row("Vitesse moyenne en mouvement", "\(Fmt.speed(trip.averageMovingSpeed)) km/h")
            c.row("Vitesse maximale", "\(Fmt.speed(trip.maxSpeed)) km/h")
            c.row("Arrêts en cours de route", "\(trip.stopCount)")
            if trip.estimatedMeters > 50 {
                c.row("Distance estimée (signal perdu)", "\(Fmt.number(trip.estimatedMeters / 1000, 1)) km (estimation)")
            }
            if trip.nightSeconds > 0 {
                c.row("Conduite de nuit", "\(Fmt.km(trip.nightMeters)) · \(Fmt.duration(trip.nightSeconds))")
            }

            c.heading("Parcours")
            c.route(samples, events: trip.sortedEvents, stops: analysis.stops)
            c.text("Vert : fluide · orange : rapide · rouge : excessive · gris : arrêts · orange plein : événements", size: 8, color: .darkGray)

            c.heading("Vitesse")
            c.speedChart(samples)
            let bands = analysis.speedBandSeconds
            if bands.count == 6 {
                for (index, seconds) in bands.enumerated() where seconds >= 1 {
                    c.row("\(TripAnalysis.speedBandLabels[index]) km/h", Fmt.duration(seconds))
                }
            }

            if !analysis.stops.isEmpty {
                c.heading("Arrêts")
                for stop in analysis.stops.prefix(25) {
                    c.row("\(stop.kind.label) · \(Fmt.time(stop.start))", Fmt.duration(stop.duration))
                }
            }

            if !analysis.roads.isEmpty {
                c.heading("Types de route")
                for road in analysis.roads {
                    c.row(road.roadClass, "\(Fmt.km(road.meters)) · \(Fmt.duration(road.seconds)) · \(Fmt.speed(road.averageKmh)) km/h")
                }
            }

            c.heading("Limitations de vitesse")
            if analysis.limitsChecked {
                if analysis.speeding.isEmpty { c.text("Aucun dépassement détecté sur les routes dont la limitation est connue.", size: 10) }
                for s in analysis.speeding {
                    c.row("\(Fmt.time(s.start)) · \(s.roadName ?? "route")", "\(Fmt.speed(s.maxKmh)) pour \(Fmt.speed(s.limitKmh)) km/h · \(Fmt.duration(s.duration))")
                }
                c.text("Données OpenStreetMap, à titre informatif, sans valeur juridique.", size: 8, color: .darkGray)
            } else {
                c.text("Analyse non disponible pour ce trajet.", size: 10)
            }

            if !trip.sortedEvents.isEmpty {
                c.heading("Accélérations et freinages")
                for e in trip.sortedEvents.prefix(30) {
                    c.row("\(e.type.label) · \(Fmt.time(e.timestamp)) · \(Fmt.speed(e.speedKmh)) km/h",
                          e.type == .speedingPeak ? "\(Fmt.speed(e.value)) km/h" : Fmt.g(e.value))
                }
            }

            if let estimate = fuelEstimate {
                c.heading("Carburant (estimation)")
                c.row("Consommé", "\(Fmt.number(estimate.liters, 2)) \(trip.vehicle?.fuelType.quantityUnit ?? "L")")
                c.row("Coût estimé", "\(Fmt.number(estimate.cost, 2)) € (\(Fmt.number(estimate.costPerKm, 2)) €/km)")
                c.text("Estimation d'après la consommation moyenne du véhicule : ce n'est pas une dépense enregistrée.", size: 8, color: .darkGray)
            }

            c.heading("Qualité des données")
            c.row("Positions de précision ≤ 10 m", "\(Int((analysis.gpsGoodFraction * 100).rounded())) %")
            c.row("Précision moyenne", "±\(Int(analysis.meanAccuracyMeters.rounded())) m")
            c.row("Pertes de signal", "\(analysis.gaps.count)")
            if let parking = analysis.parking {
                c.row("Stationnement", "±\(Int(parking.accuracyMeters.rounded())) m · confiance \(parking.confidenceLabel.lowercased())")
            }

            c.y += 10
            c.text("Document généré par Conduite le \(Date().formatted(date: .long, time: .shortened)). Les valeurs marquées « estimation » ne sont pas des mesures.", size: 8, color: .darkGray)
        }
        return try pdfURL("Conduite-rapport-\(trip.startDate.formatted(.iso8601.year().month().day().dateSeparator(.dash))).pdf", data: data)
    }

    /// Bilan d'un mois : totaux, semaines, types de route, nuit, carburant (réel et estimé, distingués).
    @MainActor
    static func monthlyPDF(month: Date, trips: [Trip], vehicles: [Vehicle]) throws -> URL {
        let calendar = Calendar.current
        let interval = calendar.dateInterval(of: .month, for: month) ?? DateInterval(start: month, duration: 86_400 * 30)
        let monthTrips = trips.filter { $0.isFinished && $0.isDriver && interval.contains($0.startDate) }
            .sorted { $0.startDate < $1.startDate }
        let summary = StatsViewModel(trips: monthTrips).summary(for: .all)
        let title = month.formatted(.dateTime.month(.wide).year()).capitalized

        let recorded = vehicles.flatMap { $0.fuelEntries ?? [] }.filter { interval.contains($0.date) }.reduce(0) { $0 + $1.totalCost }
        let estimated = monthTrips.compactMap { trip in trip.vehicle.flatMap { VehicleViewModel(vehicle: $0).estimate(for: trip)?.cost } }.reduce(0, +)

        var roads: [String: RoadStat] = [:]
        for trip in monthTrips {
            for r in trip.analysis.roads {
                var stat = roads[r.roadClass] ?? RoadStat(roadClass: r.roadClass, meters: 0, seconds: 0)
                stat.meters += r.meters; stat.seconds += r.seconds
                roads[r.roadClass] = stat
            }
        }
        let nightMeters = monthTrips.reduce(0) { $0 + $1.nightMeters }
        let nightSeconds = monthTrips.reduce(0) { $0 + $1.nightSeconds }

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let data = renderer.pdfData { context in
            let c = PDFCanvas(ctx: context)
            c.text("Conduite · Bilan mensuel", size: 11, color: .darkGray)
            c.text(title, size: 24, bold: true)
            c.divider()

            c.heading("Activité")
            c.row("Trajets", "\(summary.count)", bold: true)
            c.row("Distance", Fmt.km(summary.distance), bold: true)
            c.row("Temps de conduite", Fmt.duration(summary.duration))
            c.row("Vitesse moyenne globale", "\(Fmt.speed(summary.averageSpeed)) km/h")
            c.row("Vitesse moyenne en mouvement", "\(Fmt.speed(summary.averageMovingSpeed)) km/h")
            c.row("Vitesse maximale", "\(Fmt.speed(summary.maxSpeed)) km/h")

            c.heading("Distance par semaine")
            var weeks: [Date: Double] = [:]
            for trip in monthTrips {
                let week = calendar.dateInterval(of: .weekOfYear, for: trip.startDate)?.start ?? trip.startDate
                weeks[week, default: 0] += trip.distance / 1000
            }
            c.bars(weeks.sorted { $0.key < $1.key }.map { (label: $0.key.formatted(.dateTime.day().month(.abbreviated)), value: $0.value) })

            if !roads.isEmpty {
                c.heading("Types de route")
                for road in RoadClass.all.compactMap({ roads[$0] }) {
                    c.row(road.roadClass, "\(Fmt.km(road.meters)) · \(Fmt.duration(road.seconds)) · \(Fmt.speed(road.averageKmh)) km/h")
                }
            }

            if nightSeconds > 0 {
                c.heading("Conduite de nuit")
                c.row("Distance", Fmt.km(nightMeters))
                c.row("Durée", Fmt.duration(nightSeconds))
                c.row("Part des déplacements", "\(Int((summary.duration > 0 ? nightSeconds / summary.duration * 100 : 0).rounded())) %")
            }

            c.heading("Carburant")
            c.row("Dépenses enregistrées", "\(Fmt.number(recorded, 2)) €")
            c.row("Dépenses estimées (trajets)", estimated > 0 ? "\(Fmt.number(estimated, 2)) € (estimation)" : "–")

            c.heading("Trajets")
            for trip in monthTrips {
                c.row("\(trip.startDate.formatted(.dateTime.day().month(.abbreviated))) · \(Fmt.time(trip.startDate)) · \(trip.displayName)",
                      "\(Fmt.km(trip.distance)) · \(Fmt.duration(trip.duration))")
            }
            c.y += 10
            c.text("Document généré par Conduite le \(Date().formatted(date: .long, time: .shortened)). Seuls les trajets où vous conduisiez sont comptés.", size: 8, color: .darkGray)
        }
        return try pdfURL("Conduite-bilan-\(month.formatted(.iso8601.year().month().dateSeparator(.dash))).pdf", data: data)
    }
}
