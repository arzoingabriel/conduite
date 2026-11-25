import SwiftUI
import SwiftData
import MapKit
import CoreLocation

/// Création ou modification d'un lieu personnalisé (nombre illimité), par adresse, position ou zone.
struct PlaceEditView: View {
    var place: SavedPlace?
    var prefill: CLLocationCoordinate2D?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var icon = "mappin.circle.fill"
    @State private var address = ""
    @State private var coordinate: CLLocationCoordinate2D?
    @State private var radius: Double = 150
    @State private var message: String?
    @State private var searching = false
    @State private var camera: MapCameraPosition = .automatic
    @State private var loaded = false

    private static let icons: [(symbol: String, label: String)] = [
        ("house.fill", "Domicile"), ("briefcase.fill", "Travail"), ("dumbbell.fill", "Sport"),
        ("person.2.fill", "Famille"), ("cart.fill", "Courses"), ("mappin.circle.fill", "Autre")
    ]

    private var canSave: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && coordinate != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("Lieu") {
                    TextField("Nom (ex. Salle de sport)", text: $name)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.icons, id: \.symbol) { item in
                                Button {
                                    icon = item.symbol
                                    if name.isEmpty, item.label != "Autre" { name = item.label }
                                } label: {
                                    Label(item.label, systemImage: item.symbol)
                                        .font(.footnote.weight(icon == item.symbol ? .semibold : .regular))
                                        .padding(.horizontal, 12).padding(.vertical, 7)
                                        .background(icon == item.symbol ? Theme.accent.opacity(0.18) : Theme.cardStrong, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section {
                    HStack {
                        TextField("Adresse", text: $address)
                            .textContentType(.fullStreetAddress)
                            .submitLabel(.search)
                            .onSubmit { Task { await search() } }
                        if searching { ProgressView() }
                        else { Button("Chercher") { Task { await search() } }.disabled(address.isEmpty) }
                    }
                    Button { Task { await useCurrentLocation() } } label: {
                        Label("Utiliser ma position actuelle", systemImage: "location.fill")
                    }
                    if let message { Text(message).font(.footnote).foregroundStyle(Theme.textSecondary) }

                    if let coordinate {
                        Map(position: $camera, interactionModes: []) {
                            Marker(name.isEmpty ? "Lieu" : name, systemImage: icon, coordinate: coordinate).tint(Theme.accent)
                            MapCircle(center: coordinate, radius: radius).foregroundStyle(Theme.accent.opacity(0.18))
                        }
                        .frame(height: 170)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .listRowInsets(EdgeInsets())
                    }
                } header: {
                    Text("Emplacement")
                }

                Section {
                    Slider(value: $radius, in: 50...1000, step: 25)
                    LabeledContent("Taille de la zone", value: "\(Int(radius)) m")
                } footer: {
                    Text("Les départs et arrivées situés dans cette zone sont classés automatiquement.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(place == nil ? "Nouveau lieu" : "Modifier le lieu")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(!canSave) }
            }
            .onChange(of: coordinate?.latitude) { _, _ in recenter() }
            .onChange(of: radius) { _, _ in recenter() }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let place {
            name = place.name; icon = place.icon; radius = place.radius
            coordinate = CLLocationCoordinate2D(latitude: place.latitude, longitude: place.longitude)
        } else if let prefill {
            coordinate = prefill
        }
        recenter()
    }

    private func recenter() {
        guard let coordinate else { return }
        let span = max(0.004, radius / 111_000 * 3.2)
        camera = .region(MKCoordinateRegion(center: coordinate, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))
    }

    @MainActor
    private func search() async {
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        searching = true
        defer { searching = false }
        do {
            let marks = try await CLGeocoder().geocodeAddressString(address)
            if let location = marks.first?.location {
                coordinate = location.coordinate
                message = marks.first?.name ?? "Adresse trouvée."
            } else {
                message = "Aucun résultat pour cette adresse."
            }
        } catch {
            message = "Recherche impossible (connexion requise)."
        }
    }

    @MainActor
    private func useCurrentLocation() async {
        guard let location = await LocationFetcher().fetch() else {
            message = "Position introuvable : vérifiez l'autorisation de localisation."
            return
        }
        coordinate = location.coordinate
        message = "Position actuelle utilisée."
    }

    private func save() {
        guard let coordinate else { return }
        let cleanName = name.trimmingCharacters(in: .whitespaces)
        if let place {
            place.name = cleanName; place.icon = icon; place.radius = radius
            place.latitude = coordinate.latitude; place.longitude = coordinate.longitude
        } else {
            let created = SavedPlace(name: cleanName, icon: icon, latitude: coordinate.latitude, longitude: coordinate.longitude)
            created.radius = radius
            context.insert(created)
        }
        try? context.save()
        PlaceClassifier.reclassifyAll(context: context)
        dismiss()
    }
}
