import SwiftUI
import SwiftData

/// Lit un nombre saisi avec une virgule ou un point.
func parseDecimal(_ text: String) -> Double? {
    let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
    return Double(cleaned)
}

/// Création ou modification d'un véhicule.
struct VehicleEditView: View {
    /// `nil` = nouveau véhicule.
    let vehicle: Vehicle?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var plate = ""
    @State private var fuelType: FuelType = .petrol
    @State private var odometerText = ""
    @State private var loaded = false

    private var odometer: Double? { odometerText.isEmpty ? 0 : parseDecimal(odometerText) }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && odometer != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Véhicule") {
                    TextField("Nom (ex. Renault Clio V)", text: $name)
                    TextField("Immatriculation", text: $plate)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    Picker("Carburant", selection: $fuelType) {
                        ForEach(FuelType.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    TextField("Compteur actuel (km)", text: $odometerText)
                        .keyboardType(.decimalPad)
                } header: {
                    Text("Kilométrage")
                } footer: {
                    Text("Saisissez le compteur de la voiture aujourd'hui. Conduite y ajoutera les kilomètres de vos trajets. Vous pourrez le recaler à tout moment.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(vehicle == nil ? "Nouveau véhicule" : "Modifier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(!canSave) }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let vehicle else { return }
        name = vehicle.name
        plate = vehicle.plate
        fuelType = vehicle.fuelType
        odometerText = String(Int(VehicleViewModel(vehicle: vehicle).odometerKm.rounded()))
    }

    private func save() {
        guard let odometer else { return }
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        if let vehicle {
            vehicle.name = cleanName
            vehicle.plate = plate.trimmingCharacters(in: .whitespaces).uppercased()
            vehicle.fuelType = fuelType
            // Recalage : on repart du compteur saisi à partir de maintenant.
            let current = VehicleViewModel(vehicle: vehicle).odometerKm
            if abs(current - odometer) > 0.5 {
                vehicle.baseOdometerKm = odometer
                vehicle.baseDate = Date()
            }
        } else {
            let created = Vehicle(name: cleanName,
                                  plate: plate.trimmingCharacters(in: .whitespaces).uppercased(),
                                  fuelType: fuelType,
                                  odometerKm: odometer)
            context.insert(created)
            VehicleStore.setActive(created)
        }
        try? context.save()
        dismiss()
    }
}
