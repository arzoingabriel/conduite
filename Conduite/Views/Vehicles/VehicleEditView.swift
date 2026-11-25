import SwiftUI
import SwiftData
import PhotosUI

/// Lit un nombre saisi avec une virgule ou un point.
func parseDecimal(_ text: String) -> Double? {
    let cleaned = text.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
    return Double(cleaned)
}

/// Création ou modification d'un véhicule, avec sa photo : importée, ou trouvée automatiquement par son modèle.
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

    @State private var pickerItem: PhotosPickerItem?
    @State private var photoData: Data?
    @State private var thumbData: Data?
    @State private var credit = ""
    @State private var candidates: [PhotoCandidate] = []
    @State private var searching = false
    @State private var photoMessage: String?

    private var odometer: Double? { odometerText.isEmpty ? 0 : parseDecimal(odometerText) }
    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && odometer != nil }
    private var canSearch: Bool { name.trimmingCharacters(in: .whitespaces).count >= 3 && !searching }

    var body: some View {
        NavigationStack {
            Form {
                photoSection

                Section("Véhicule") {
                    LabeledContent("Nom") {
                        TextField("Ex. Renault Clio V", text: $name).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Plaque") {
                        TextField("AB-123-CD", text: $plate)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                    Picker("Carburant", selection: $fuelType) {
                        ForEach(FuelType.allCases) { Text($0.label).tag($0) }
                    }
                }
                Section {
                    LabeledContent("Compteur (km)") {
                        TextField("0", text: $odometerText)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.decimalPad)
                    }
                } header: {
                    Text("Kilométrage")
                } footer: {
                    Text("Saisissez le compteur du véhicule aujourd'hui. Conduite y ajoutera les kilomètres de vos trajets. Vous pourrez le corriger à tout moment.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(vehicle == nil ? "Nouveau véhicule" : "Modifier le véhicule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(!canSave) }
            }
            .onAppear(perform: load)
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task { await importPhoto(item) }
            }
        }
    }

    // MARK: - Photo

    private var photoSection: some View {
        Section {
            VStack(spacing: 14) {
                photoPreview

                HStack(spacing: 12) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Text("Choisir une photo")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 42)
                            .background(Theme.cardStrong, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    Button {
                        Task { await findPhoto() }
                    } label: {
                        Group {
                            if searching { ProgressView() } else { Text("Trouver par le modèle") }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(Theme.accent.opacity(canSearch ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSearch)
                }

                if !candidates.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Eyebrow("Propositions : touchez la bonne")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(candidates) { candidate in
                                    Button { Task { await choose(candidate) } } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            AsyncImage(url: candidate.thumbnailURL) { image in
                                                image.resizable().scaledToFill()
                                            } placeholder: {
                                                Theme.cardStrong
                                            }
                                            .frame(width: 130, height: 84)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            Text(candidate.title).font(.caption2).lineLimit(1).frame(width: 130, alignment: .leading)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                if let photoMessage {
                    Text(photoMessage).font(.footnote).foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if photoData != nil {
                    HStack {
                        if !credit.isEmpty { Text("Source : \(credit)").font(.caption2).foregroundStyle(Theme.textSecondary) }
                        Spacer()
                        Button("Retirer", role: .destructive) { removePhoto() }.font(.footnote)
                    }
                }
            }
            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
        } footer: {
            Text("La recherche envoie uniquement le nom du modèle à Wikipédia, jamais une position. Vous pouvez aussi choisir votre propre photo.")
        }
    }

    @ViewBuilder
    private var photoPreview: some View {
        if let photoData, let image = UIImage(data: photoData) {
            PhotoBanner(image: image, height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.cardStrong)
                .frame(height: 120)
                .overlay {
                    Text("Aucune photo").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
        }
    }

    @MainActor
    private func importPhoto(_ item: PhotosPickerItem) async {
        photoMessage = nil
        guard let data = try? await item.loadTransferable(type: Data.self),
              let processed = VehiclePhotoProcessor.process(data) else {
            photoMessage = "Cette photo n'a pas pu être lue."
            return
        }
        photoData = processed.photo
        thumbData = processed.thumb
        credit = ""
        candidates = []
        pickerItem = nil
    }

    @MainActor
    private func findPhoto() async {
        searching = true
        photoMessage = nil
        defer { searching = false }
        do {
            let found = try await VehiclePhotoFinder.search(model: name)
            candidates = found
            if found.isEmpty { photoMessage = "Aucune photo trouvée pour « \(name) ». Précisez le modèle ou choisissez votre photo." }
        } catch {
            photoMessage = "Recherche impossible (connexion requise)."
        }
    }

    @MainActor
    private func choose(_ candidate: PhotoCandidate) async {
        searching = true
        defer { searching = false }
        do {
            let data = try await VehiclePhotoFinder.download(candidate)
            guard let processed = VehiclePhotoProcessor.process(data) else {
                photoMessage = "Cette image n'a pas pu être lue."
                return
            }
            photoData = processed.photo
            thumbData = processed.thumb
            credit = candidate.credit
            candidates = []
        } catch {
            photoMessage = "Téléchargement impossible (connexion requise)."
        }
    }

    private func removePhoto() {
        photoData = nil
        thumbData = nil
        credit = ""
    }

    // MARK: - Chargement et enregistrement

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let vehicle else { return }
        name = vehicle.name
        plate = vehicle.plate
        fuelType = vehicle.fuelType
        odometerText = String(Int(VehicleViewModel(vehicle: vehicle).odometerKm.rounded()))
        photoData = vehicle.photoData
        thumbData = vehicle.thumbData
        credit = vehicle.photoCredit
    }

    private func save() {
        guard let odometer else { return }
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        let cleanPlate = plate.trimmingCharacters(in: .whitespaces).uppercased()
        if let vehicle {
            vehicle.name = cleanName
            vehicle.plate = cleanPlate
            vehicle.fuelType = fuelType
            vehicle.photoData = photoData
            vehicle.thumbData = thumbData
            vehicle.photoCredit = credit
            // Recalage : on repart du compteur saisi à partir de maintenant.
            let current = VehicleViewModel(vehicle: vehicle).odometerKm
            if abs(current - odometer) > 0.5 {
                vehicle.baseOdometerKm = odometer
                vehicle.baseDate = Date()
            }
        } else {
            let created = Vehicle(name: cleanName, plate: cleanPlate, fuelType: fuelType, odometerKm: odometer)
            created.photoData = photoData
            created.thumbData = thumbData
            created.photoCredit = credit
            context.insert(created)
            VehicleStore.setActive(created)
        }
        try? context.save()
        dismiss()
    }
}
