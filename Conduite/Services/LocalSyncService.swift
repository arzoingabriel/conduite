import Foundation
import Network
import SwiftData
import Observation

// MARK: - Format d'échange avec le serveur local

struct PointDTO: Codable {
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let speed: Double
    let altitude: Double
    let horizontalAccuracy: Double
}

struct EventDTO: Codable {
    let id: UUID
    let timestamp: Date
    let latitude: Double
    let longitude: Double
    let type: String
    let severity: String
    let value: Double
}

struct TripDTO: Codable {
    let id: UUID
    let name: String
    let startDate: Date
    let endDate: Date?
    let distance: Double
    let duration: Double
    let movingDuration: Double
    let averageSpeed: Double
    let maxSpeed: Double
    let isDriver: Bool
    let transport: String
    let stopCount: Int
    let isAutoDetected: Bool
    let vehicleId: UUID?
    let vehicleName: String
    let points: [PointDTO]
    let events: [EventDTO]

    init(_ trip: Trip) {
        id = trip.id
        name = trip.name
        startDate = trip.startDate
        endDate = trip.endDate
        distance = trip.distance
        duration = trip.duration
        movingDuration = trip.movingDuration
        averageSpeed = trip.averageSpeed
        maxSpeed = trip.maxSpeed
        isDriver = trip.isDriver
        transport = trip.transportRawValue
        stopCount = trip.stopCount
        isAutoDetected = trip.isAutoDetected
        vehicleId = trip.vehicle?.id
        vehicleName = trip.vehicle?.name ?? ""
        points = trip.sortedPoints.map {
            PointDTO(timestamp: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                     speed: $0.speed, altitude: $0.altitude, horizontalAccuracy: $0.horizontalAccuracy)
        }
        events = trip.sortedEvents.map {
            EventDTO(id: $0.id, timestamp: $0.timestamp, latitude: $0.latitude, longitude: $0.longitude,
                     type: $0.typeRawValue, severity: $0.severityRawValue, value: $0.value)
        }
    }
}

enum SyncError: LocalizedError {
    case notConfigured
    case badResponse(Int)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Serveur non configuré."
        case .badResponse(let code): return "Le serveur a répondu avec l'erreur \(code)."
        }
    }
}

/// Envoie les trajets terminés vers le serveur local (réseau Wi-Fi maison) dès qu'il est joignable.
@Observable
final class LocalSyncService {
    static let shared = LocalSyncService()

    private(set) var isSyncing = false
    private(set) var lastError: String?
    private(set) var lastSuccess: Date?
    private(set) var isOnline = true

    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var started = false

    private init() {}

    var baseURL: URL? {
        var text = AppSettings.serverURL
        guard !text.isEmpty else { return nil }
        if !text.lowercased().hasPrefix("http") { text = "http://" + text }
        return URL(string: text)
    }

    var isEnabled: Bool { baseURL != nil }

    func configure(context: ModelContext) {
        guard !started else { return }
        started = true
        self.context = context
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let wasOnline = self.isOnline
                self.isOnline = online
                if online && !wasOnline { await self.syncPending() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "conduite.sync.network"))
    }

    @MainActor
    func syncPending() async {
        guard isEnabled, !isSyncing, let context else { return }
        let descriptor = FetchDescriptor<Trip>(
            predicate: #Predicate { $0.isSynced == false && $0.endDate != nil },
            sortBy: [SortDescriptor(\.startDate)]
        )
        guard let pending = try? context.fetch(descriptor), !pending.isEmpty else { return }

        isSyncing = true
        defer { isSyncing = false }

        for trip in pending {
            trip.lastSyncAttempt = Date()
            do {
                try await upload(trip)
                trip.isSynced = true
                lastError = nil
                lastSuccess = Date()
            } catch {
                lastError = error.localizedDescription
                break
            }
        }
        try? context.save()
    }

    @MainActor
    private func upload(_ trip: Trip) async throws {
        guard let base = baseURL else { throw SyncError.notConfigured }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(TripDTO(trip))

        var request = URLRequest(url: base.appendingPathComponent("api/trips"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let token = AppSettings.serverToken
        if !token.isEmpty { request.setValue(token, forHTTPHeaderField: "X-Api-Key") }
        request.httpBody = body

        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SyncError.badResponse(0) }
        guard (200..<300).contains(http.statusCode) else { throw SyncError.badResponse(http.statusCode) }
    }

    /// Test de connexion depuis les réglages.
    func testConnection() async -> String {
        guard let base = baseURL else { return "Saisissez d'abord l'adresse du serveur." }
        var request = URLRequest(url: base.appendingPathComponent("health"))
        request.timeoutInterval = 6
        do {
            let (_, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                return "Serveur joignable ✓"
            }
            return "Le serveur répond, mais pas comme prévu."
        } catch {
            return "Serveur injoignable : \(error.localizedDescription)"
        }
    }
}
