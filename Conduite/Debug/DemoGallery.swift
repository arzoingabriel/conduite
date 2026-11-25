import SwiftUI
import SwiftData

/// Affiche un écran précis de l'app (argument de lancement « -gallery nom ») pour le photographier automatiquement.
struct DemoGallery: View {
    let name: String
    @Query(sort: \Trip.startDate, order: .reverse) private var trips: [Trip]
    @Query(sort: \Vehicle.createdAt) private var vehicles: [Vehicle]

    var body: some View {
        NavigationStack { content }
    }

    @ViewBuilder
    private var content: some View {
        switch name {
        case "trip":
            if let trip = trips.first { TripDetailView(trip: trip) }
        case "vehicle":
            if let vehicle = vehicles.first { VehicleDetailView(vehicle: vehicle) }
        case "vehicleEdit":
            VehicleEditView(vehicle: vehicles.first)
        case "vehicleNew":
            VehicleEditView(vehicle: nil)
        case "fuel":
            if let vehicle = vehicles.first { FuelEntryView(vehicle: vehicle) }
        case "place":
            PlaceEditView(place: nil, prefill: nil)
        case "onboarding":
            OnboardingView { }
        default:
            if let section = SettingsSection(rawValue: name) { SettingsView(only: section) }
        }
    }
}
