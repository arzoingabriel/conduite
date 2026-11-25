import SwiftUI
import SwiftData
import Charts

/// Fiche d'un véhicule : chiffres clés, carburant, historique des pleins.
struct VehicleDetailView: View {
    let vehicle: Vehicle

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var showEdit = false
    @State private var showAddFuel = false
    @State private var confirmDelete = false

    private var model: VehicleViewModel { VehicleViewModel(vehicle: vehicle) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                header
                figuresGrid
                fuelSection
                actions
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Modifier") { showEdit = true }
            }
        }
        .sheet(isPresented: $showEdit) { VehicleEditView(vehicle: vehicle) }
        .sheet(isPresented: $showAddFuel) { FuelEntryView(vehicle: vehicle) }
        .confirmationDialog("Supprimer ce véhicule ?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Supprimer le véhicule et ses pleins", role: .destructive) {
                context.delete(vehicle)
                try? context.save()
                dismiss()
            }
        } message: {
            Text("Les trajets sont conservés, mais ne seront plus rattachés à un véhicule.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let photo = VehicleImageCache.photo(for: vehicle) {
                PhotoBanner(image: photo, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(vehicle.name.isEmpty ? "Véhicule" : vehicle.name)
                    .font(.largeTitle.weight(.bold)).tracking(-0.8)
                Text([vehicle.plate, vehicle.fuelType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Compteur estimé")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.number(model.odometerKm))
                        .font(.system(size: 52, weight: .light)).tracking(-1.5).monospacedDigit()
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text("km").font(.body).foregroundStyle(Theme.textSecondary)
                }
            }
            if !vehicle.photoCredit.isEmpty {
                Text("Photo : \(vehicle.photoCredit)").font(.caption2).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private var figuresGrid: some View {
        VStack(alignment: .leading, spacing: 18) {
            Rectangle().fill(Theme.hairline).frame(height: 0.5)
            HStack(alignment: .top, spacing: 0) {
                figure("Distance suivie", "\(Fmt.number(model.trackedKm)) km")
                figure("Trajets", "\(model.driverTrips.count)")
                figure("Cette semaine", "\(Fmt.number(model.weekKm)) km")
            }
            HStack(alignment: .top, spacing: 0) {
                figure("Vitesse max", "\(Fmt.speed(model.driverTrips.map(\.maxSpeed).max() ?? 0)) km/h")
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
            }
            Rectangle().fill(Theme.hairline).frame(height: 0.5)
        }
    }

    private var fuelSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Carburant").font(.headline)
                Spacer()
                Button { showAddFuel = true } label: {
                    Text("Ajouter un plein").font(.subheadline.weight(.medium))
                }
            }

            if let result = model.fuelResult {
                HStack(alignment: .top, spacing: 0) {
                    figure("Consommation", "\(Fmt.number(result.consumption, 1)) \(vehicle.fuelType.consumptionUnit)")
                    figure("Coût au km", "\(Fmt.number(result.costPerKm, 2)) €")
                }
                Text(result.reliability == .measured ? "Valeurs mesurées entre pleins complets." : "Valeurs estimées : renseignez le compteur à chaque plein.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }

            if model.consumptionSeries.count >= 2 {
                Text("Évolution de la consommation").font(.subheadline.weight(.semibold))
                Chart(model.consumptionSeries, id: \.date) { point in
                    LineMark(x: .value("Date", point.date), y: .value("L/100 km", point.per100))
                        .foregroundStyle(Theme.accent).interpolationMethod(.monotone)
                    PointMark(x: .value("Date", point.date), y: .value("L/100 km", point.per100))
                        .foregroundStyle(Theme.accent)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 120)
            }

            if model.monthlySpend.count >= 1 {
                Text("Dépenses de carburant par mois").font(.subheadline.weight(.semibold))
                Chart(model.monthlySpend, id: \.month) { bucket in
                    BarMark(x: .value("Mois", bucket.month, unit: .month), y: .value("€", bucket.euros))
                        .foregroundStyle(Theme.accent).cornerRadius(5)
                }
                .frame(height: 110)
            }

            let entries = model.sortedFuelEntries
            if entries.isEmpty {
                Text("Aucun plein enregistré.").font(.footnote).foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(entries) { entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.subheadline.weight(.medium))
                            Text(entry.odometerKm > 0 ? "\(Fmt.number(entry.odometerKm)) km" + (entry.isFullTank ? "" : " · partiel") : "Compteur non renseigné")
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("\(Fmt.number(entry.quantity, 1)) \(vehicle.fuelType.quantityUnit)")
                                .font(.subheadline.weight(.medium)).monospacedDigit()
                            Text("\(Fmt.number(entry.totalCost, 2)) €").font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Button(role: .destructive) {
                            context.delete(entry)
                            try? context.save()
                        } label: {
                            Image(systemName: "trash").font(.footnote)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Supprimer ce plein")
                    }
                    if entry.id != entries.last?.id { Divider() }
                }
            }
        }
        .card()
    }

    private func figure(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.body.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actions: some View {
        Button(role: .destructive) { confirmDelete = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "trash").font(.system(size: 15, weight: .medium)).frame(width: 22)
                Text("Supprimer le véhicule").font(.body)
                Spacer()
            }
            .foregroundStyle(Theme.bad)
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cardFlush()
    }
}
