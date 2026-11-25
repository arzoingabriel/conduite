import SwiftUI
import SwiftData

/// Saisie d'un plein de carburant (ou d'une recharge).
struct FuelEntryView: View {
    let vehicle: Vehicle

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var date = Date()
    @State private var quantityText = ""
    @State private var costText = ""
    @State private var odometerText = ""
    @State private var isFullTank = true
    @State private var loaded = false

    private var quantity: Double? { parseDecimal(quantityText).flatMap { $0 > 0 ? $0 : nil } }
    private var cost: Double? { costText.isEmpty ? 0 : parseDecimal(costText) }
    private var odometer: Double? { odometerText.isEmpty ? 0 : parseDecimal(odometerText) }
    private var canSave: Bool { quantity != nil && cost != nil && odometer != nil }

    private var unitPrice: String? {
        guard let quantity, let cost, cost > 0 else { return nil }
        return Fmt.number(cost / quantity, 3) + " €/\(vehicle.fuelType.quantityUnit)"
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    LabeledContent("Quantité (\(vehicle.fuelType.quantityUnit))") {
                        TextField("0", text: $quantityText).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                    }
                    LabeledContent("Prix total (€)") {
                        TextField("0", text: $costText).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                    }
                    if let unitPrice {
                        LabeledContent("Prix à l'unité", value: unitPrice)
                    }
                }
                Section {
                    LabeledContent("Compteur (km)") {
                        TextField("0", text: $odometerText).multilineTextAlignment(.trailing).keyboardType(.decimalPad)
                    }
                    Toggle("Plein complet", isOn: $isFullTank)
                } footer: {
                    Text("La consommation se calcule entre deux pleins complets dont le compteur est renseigné.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Nouveau plein")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(!canSave) }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                odometerText = String(Int(VehicleViewModel(vehicle: vehicle).odometerKm.rounded()))
            }
        }
    }

    private func save() {
        guard let quantity, let cost, let odometer else { return }
        let entry = FuelEntry(date: date, quantity: quantity, totalCost: cost,
                              odometerKm: odometer, isFullTank: isFullTank)
        context.insert(entry)
        entry.vehicle = vehicle
        try? context.save()
        dismiss()
    }
}
