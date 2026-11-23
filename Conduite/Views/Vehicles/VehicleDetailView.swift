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
            VStack(spacing: 14) {
                header
                figuresGrid
                fuelSection
                actions
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(vehicle.name)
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
        VStack(spacing: 0) {
            if let photo = VehicleImageCache.photo(for: vehicle) {
                Image(uiImage: photo)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 210)
                    .frame(maxWidth: .infinity)
                    .clipped()
            }
            VStack(alignment: .leading, spacing: 6) {
                Eyebrow("Compteur estimé")
                Text("\(Fmt.number(model.odometerKm)) km")
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text([vehicle.plate, vehicle.fuelType.label].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                if !vehicle.photoCredit.isEmpty {
                    Text("Photo : \(vehicle.photoCredit)").font(.caption2).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .cardFlush()
    }

    private var figuresGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            StatCard(title: "Km suivis", value: Fmt.number(model.trackedKm), unit: "km", icon: "road.lanes")
            StatCard(title: "Trajets", value: "\(model.driverTrips.count)", icon: "car.fill")
            StatCard(title: "7 derniers jours", value: Fmt.number(model.weekKm), unit: "km", icon: "calendar")
            StatCard(title: "Vitesse max", value: Fmt.speed(model.driverTrips.map(\.maxSpeed).max() ?? 0),
                     unit: "km/h", icon: "bolt.fill", tint: Theme.warn)
        }
    }

    private var fuelSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Carburant").font(.headline)
                Spacer()
                Button { showAddFuel = true } label: {
                    Label("Ajouter un plein", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold))
                }
            }

            if let result = model.fuelResult {
                HStack(spacing: 10) {
                    figure("Consommation", "\(Fmt.number(result.consumption, 1)) \(vehicle.fuelType.consumptionUnit)")
                    figure("Coût au km", "\(Fmt.number(result.costPerKm, 2)) €")
                }
                PillLabel(text: result.reliability == .measured ? "Valeurs mesurées" : "Valeurs estimées",
                          icon: result.reliability == .measured ? "checkmark.seal.fill" : "questionmark.circle.fill",
                          color: result.reliability == .measured ? Theme.good : Theme.warn)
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
                        .foregroundStyle(Theme.accent.gradient).cornerRadius(5)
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
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            Text(value).font(.system(.headline, design: .rounded)).minimumScaleFactor(0.7).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var actions: some View {
        Button(role: .destructive) { confirmDelete = true } label: {
            Label("Supprimer le véhicule", systemImage: "trash")
                .font(.headline)
                .foregroundStyle(Theme.bad)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Theme.bad.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}
