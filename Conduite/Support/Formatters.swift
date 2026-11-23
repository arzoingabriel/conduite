import Foundation

enum Fmt {
    static func number(_ value: Double, _ decimals: Int = 0) -> String {
        value.formatted(.number.precision(.fractionLength(decimals)))
    }

    /// Distance en km, sans l'unité.
    static func distance(_ meters: Double) -> String {
        let km = meters / 1000
        return number(km, km >= 100 ? 0 : (km >= 10 ? 1 : 2))
    }

    static func km(_ meters: Double) -> String { distance(meters) + " km" }

    static func speed(_ kmh: Double) -> String { number(kmh) }

    /// « 1 h 05 », « 18 min », « 45 s ».
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return "\(h) h " + String(format: "%02d", m) }
        if m > 0 { return "\(m) min" }
        return "\(s) s"
    }

    /// Chronomètre « 01:05:09 » ou « 05:09 ».
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func dayTitle(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Aujourd'hui" }
        if Calendar.current.isDateInYesterday(date) { return "Hier" }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized
    }

    static func g(_ value: Double) -> String { number(value, 2) + " G" }
}
