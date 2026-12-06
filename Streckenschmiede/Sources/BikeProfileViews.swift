import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import AVFoundation

@MainActor
final class BikeProfileManager: ObservableObject {
    @Published private(set) var library: BikeProfileLibrary
    @Published private(set) var lastError: String?

    private let storeURL: URL

    init(storeURL: URL? = nil) {
        self.storeURL = storeURL ?? BikeProfileStore.defaultURL()
        do {
            library = try BikeProfileStore.load(from: self.storeURL)
        } catch {
            library = BikeProfileLibrary()
            lastError = "Fahrradprofile konnten nicht geladen werden: \(error.localizedDescription)"
        }
    }

    var activeProfile: BikeProfile? { library.activeProfile }

    func initializeSensorConfigurations(legacy: BikeSensorConfiguration) {
        var candidate = library
        candidate.initializeSensorConfigurations(legacy: legacy)
        guard candidate != library else { return }
        do {
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
        } catch { lastError = "Sensorzuordnung konnte nicht gespeichert werden: \(error.localizedDescription)" }
    }

    func updateSensorConfiguration(for id: UUID, configuration: BikeSensorConfiguration) {
        guard var profile = library.profiles.first(where: { $0.id == id }),
              profile.sensorConfiguration != configuration else { return }
        profile.sensorConfiguration = configuration
        upsert(profile)
    }

    @discardableResult
    func upsert(_ profile: BikeProfile, makeActive: Bool = false) -> Bool {
        var candidate = library
        do {
            try candidate.upsert(profile, makeActive: makeActive)
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
            return true
        } catch {
            lastError = "Fahrradprofil konnte nicht gespeichert werden: \(error.localizedDescription)"
            return false
        }
    }

    func activate(_ id: UUID) {
        var candidate = library
        do {
            try candidate.activate(id)
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
        } catch {
            lastError = "Fahrrad konnte nicht aktiviert werden: \(error.localizedDescription)"
        }
    }

    func delete(_ id: UUID) {
        var candidate = library
        candidate.delete(id)
        do {
            try BikeProfileStore.save(candidate, to: storeURL)
            library = candidate
            lastError = nil
        } catch {
            lastError = "Fahrradprofil konnte nicht gelöscht werden: \(error.localizedDescription)"
        }
    }
}

struct BikeProfilesView: View {
    @ObservedObject var manager: BikeProfileManager
    @ObservedObject var sensors: SensorHub
    @State private var pendingDeletion: BikeProfile?
    @State private var selectionError: String?

    var body: some View {
        List {
            if manager.library.profiles.isEmpty {
                Section {
                    ContentUnavailableView(
                        "Noch kein Fahrrad",
                        systemImage: "bicycle",
                        description: Text("Lege dein erstes Fahrrad an.")
                    )
                }
            }

            Section {
                ForEach(manager.library.profiles) { profile in
                    let active = manager.library.activeProfileID == profile.id
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            activate(profile.id)
                        } label: {
                            BikeProfileCard(profile: profile)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(RideHapticPlainButtonStyle())
                        .accessibilityValue(active ? "Aktives Fahrrad" : "Nicht aktiv")

                        HStack(spacing: 10) {
                            NavigationLink {
                                BikeProfileEditorView(manager: manager, profile: profile)
                            } label: {
                                Label("Bearbeiten", systemImage: "slider.horizontal.3")
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            Spacer(minLength: 0)
                            NavigationLink {
                                BikeProfileSensorsView(manager: manager, sensors: sensors, profileID: profile.id)
                            } label: {
                                Label("Sensoren", systemImage: "dot.radiowaves.left.and.right")
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            Spacer(minLength: 0)
                            Button(role: .destructive) {
                                pendingDeletion = profile
                            } label: {
                                Image(systemName: "trash")
                                    .frame(width: 34, height: 34)
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            .accessibilityLabel("\(profile.name) löschen")
                        }
                        .font(.subheadline)
                    }
                    .padding(12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 16))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(active ? Color.green : Color.white.opacity(0.10),
                                          lineWidth: active ? 2 : 1)
                            .allowsHitTesting(false)
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 5, leading: 0, bottom: 5, trailing: 0))
                }

                NavigationLink {
                    BikeProfileEditorView(manager: manager, profile: nil)
                } label: {
                    Label("Fahrrad hinzufügen", systemImage: "plus.circle.fill")
                        .foregroundStyle(.orange)
                }
            }

            if let error = manager.lastError {
                Section("Speicherstatus") {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("Fahrradprofile")
        .confirmationDialog(
            "Fahrradprofil löschen?",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            presenting: pendingDeletion
        ) { profile in
            Button("\(profile.name) löschen", role: .destructive) {
                if manager.activeProfile?.id == profile.id && !sensors.canSwitchBikeProfile {
                    selectionError = "Bitte den Trainer zuerst anhalten."
                } else {
                    manager.delete(profile.id)
                }
                pendingDeletion = nil
            }
            Button("Abbrechen", role: .cancel) { pendingDeletion = nil }
        } message: { profile in
            Text("Das Profil \(profile.name) wird lokal gelöscht. Bereits gespeicherte Fahrten bleiben erhalten.")
        }
        .alert("Fahrradwechsel", isPresented: Binding(
            get: { selectionError != nil },
            set: { if !$0 { selectionError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(selectionError ?? "") }
    }

    private func activate(_ id: UUID) {
        guard manager.activeProfile?.id != id else { return }
        guard sensors.canSwitchBikeProfile else {
            selectionError = "Bitte den Trainer zuerst anhalten."
            return
        }
        manager.activate(id)
        sensors.applyBikeProfile(manager.activeProfile)
    }
}

private struct BikeProfileCard: View {
    let profile: BikeProfile

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            BikeProfilePhoto(data: profile.photoJPEG, maxHeight: 160)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.headline)
                    Text(profile.kind.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 12) {
                Label(
                    String(format: "%.0f mm · %.1f″", profile.wheelDiameterMillimeters, profile.wheelDiameterInches),
                    systemImage: "circle.dashed"
                )
                Label(
                    String(format: "%.0f mm Umfang", profile.wheelCircumferenceMillimeters),
                    systemImage: "arrow.triangle.2.circlepath"
                )
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            if let configuration = profile.sensorConfiguration, !configuration.devices.isEmpty {
                Text(configuration.devices.map(\.name).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct BikeProfileSensorsView: View {
    @ObservedObject var manager: BikeProfileManager
    @ObservedObject var sensors: SensorHub
    let profileID: UUID

    private var profile: BikeProfile? { manager.library.profiles.first { $0.id == profileID } }
    private var assigned: [BikeSensorBinding] { profile?.sensorConfiguration?.devices ?? [] }
    private var active: Bool { manager.activeProfile?.id == profileID }

    var body: some View {
        List {
            if !active {
                Section {
                    Button("Fahrrad aktivieren") {
                        guard sensors.canSwitchBikeProfile else { return }
                        manager.activate(profileID)
                        sensors.applyBikeProfile(manager.activeProfile)
                    }
                    .disabled(!sensors.canSwitchBikeProfile)
                }
            }
            Section("Zugeordnete Sensoren") {
                if assigned.isEmpty { Text("Keine Sensoren zugeordnet").foregroundStyle(.secondary) }
                ForEach(assigned) { binding in
                    if active, let device = sensors.devices.first(where: { $0.id == binding.id }) {
                        deviceRow(device)
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(binding.name)
                                Text(active ? "Wartet auf Verbindung" : binding.services.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(role: .destructive) { remove(binding.id) } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(RideHapticPlainButtonStyle())
                            .accessibilityLabel("\(binding.name) entfernen")
                        }
                    }
                }
            }
            if active {
                Section("Verfügbare Sensoren") {
                    Button {
                        sensors.scan()
                    } label: {
                        Label("Sensoren suchen", systemImage: "dot.radiowaves.left.and.right")
                    }
                    Text(sensors.status).font(.caption).foregroundStyle(.secondary)
                    ForEach(sensors.devices.filter { device in
                        !assigned.contains(where: { $0.id == device.id })
                    }) { device in
                        deviceRow(device)
                    }
                }
                Section {
                    NavigationLink {
                        SensorSourceSelectionView(sensors: sensors)
                    } label: { Label("Messquellen", systemImage: "switch.2") }
                }
            }
        }
        .navigationTitle(profile?.name ?? "Sensoren")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func deviceRow(_ device: SensorDeviceSnapshot) -> some View {
        SensorDeviceRow(device: device, isSelectedTrainer: sensors.trainerDeviceID == device.id,
            toggleConnection: { sensors.toggleConnection(device.id) },
            selectTrainer: { sensors.selectTrainer(device.id) },
            assignClick: { sensors.assignClick(device.id, to: $0) },
            isConnectionRequested: sensors.isConnectionRequested(device.id))
    }

    private func remove(_ id: UUID) {
        if active {
            sensors.removeSensorAssignment(id)
        } else if var config = profile?.sensorConfiguration {
            config.remove(id)
            manager.updateSensorConfiguration(for: profileID, configuration: config)
        }
    }
}

private struct BikeProfileEditorView: View {
    @ObservedObject var manager: BikeProfileManager
    let existingProfile: BikeProfile?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var kind: BikeKind
    @State private var wheelDiameterMillimeters: Double
    @State private var photoJPEG: Data?
    @State private var photoSelection: PhotosPickerItem?
    @State private var showingCamera = false
    @State private var isLoadingPhoto = false
    @State private var photoMessage: String?
    @State private var validationMessage: String?

    init(manager: BikeProfileManager, profile: BikeProfile?) {
        self.manager = manager
        existingProfile = profile
        let initialKind = profile?.kind ?? .gravel
        _name = State(initialValue: profile?.name ?? "")
        _kind = State(initialValue: initialKind)
        _photoJPEG = State(initialValue: profile?.photoJPEG)
        _wheelDiameterMillimeters = State(
            initialValue: profile?.wheelDiameterMillimeters
                ?? initialKind.suggestedWheelDiameterMillimeters
        )
    }

    var body: some View {
        Form {
            Section("Fahrrad") {
                TextField("Name, zum Beispiel Mein Gravelbike", text: $name)
                    .textInputAutocapitalization(.words)
                Picker("Fahrradtyp", selection: $kind) {
                    ForEach(BikeKind.allCases) { bikeKind in
                        Text(bikeKind.title).tag(bikeKind)
                    }
                }
                Button("Empfohlenen Durchmesser für \(kind.title) übernehmen") {
                    wheelDiameterMillimeters = kind.suggestedWheelDiameterMillimeters
                }
                .font(.caption)
            }

            Section("Foto") {
                if photoJPEG != nil {
                    BikeProfilePhoto(data: photoJPEG, maxHeight: 220)
                        .accessibilityLabel("Foto des Fahrrads")
                }
                HStack(spacing: 12) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button {
                            openCamera()
                        } label: {
                            Label("Aufnehmen", systemImage: "camera")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(RideGlassButtonStyle())
                    }
                    PhotosPicker(selection: $photoSelection, matching: .images) {
                        Label("Mediathek", systemImage: "photo.on.rectangle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RideGlassButtonStyle())
                }
                .font(.subheadline)
                if isLoadingPhoto {
                    ProgressView("Foto wird geladen")
                }
                if photoJPEG != nil {
                    Button(role: .destructive) {
                        photoSelection = nil
                        photoJPEG = nil
                        photoMessage = nil
                    } label: {
                        Label("Foto entfernen", systemImage: "trash")
                    }
                    .buttonStyle(RideGlassButtonStyle())
                }
                if let photoMessage {
                    Text(photoMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Radgröße") {
                HStack {
                    Text("Abroll-Durchmesser")
                    Spacer()
                    TextField(
                        "mm",
                        value: $wheelDiameterMillimeters,
                        format: .number.precision(.fractionLength(0))
                    )
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 86)
                    Text("mm")
                        .foregroundStyle(.secondary)
                }
                RideGlassSlider(
                    value: $wheelDiameterMillimeters,
                    in: BikeProfile.minimumWheelDiameterMillimeters...BikeProfile.maximumWheelDiameterMillimeters,
                    step: 1
                )
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        diameterPreset("20″", 508)
                        diameterPreset("24″", 610)
                        diameterPreset("26″", 660)
                        diameterPreset("27,5″", 699)
                        diameterPreset("28″ / 700C", 700)
                        diameterPreset("29″", 737)
                    }
                }
                LabeledContent(
                    "Berechneter Radumfang",
                    value: String(format: "%.0f mm", wheelDiameterMillimeters * .pi)
                )
                LabeledContent(
                    "Durchmesser in Zoll",
                    value: String(format: "%.1f″", wheelDiameterMillimeters / 25.4)
                )
                Text("Für einen Rad-Geschwindigkeitssensor zählt der echte Abroll-Durchmesser inklusive Reifen. Nachmessen verbessert Tempo und Distanz; Streckenschmiede berechnet daraus automatisch den Umfang.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let validationMessage {
                Section {
                    Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Button(existingProfile == nil ? "Fahrrad anlegen" : "Änderungen speichern") {
                    save()
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(RideGlassButtonStyle())
                .tint(.orange)
                .disabled(isLoadingPhoto)
            }
        }
        .navigationTitle(existingProfile == nil ? "Neues Fahrrad" : "Fahrrad bearbeiten")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: photoSelection) {
            guard let item = photoSelection else {
                isLoadingPhoto = false
                return
            }
            isLoadingPhoto = true
            photoMessage = nil
            defer {
                if photoSelection == item {
                    isLoadingPhoto = false
                    photoSelection = nil
                }
            }
            do {
                let data = try await item.loadTransferable(type: Data.self)
                guard !Task.isCancelled, photoSelection == item else { return }
                if let data, let jpeg = BikePhotoEncoder.jpeg(from: data) {
                    photoJPEG = jpeg
                } else {
                    photoMessage = "Das Foto konnte nicht gelesen werden."
                }
            } catch {
                if !Task.isCancelled, photoSelection == item {
                    photoMessage = "Das Foto konnte nicht geladen werden."
                }
            }
        }
        .fullScreenCover(isPresented: $showingCamera) {
            BikeCameraCapture { image in
                showingCamera = false
                guard let image else { return }
                if let jpeg = BikePhotoEncoder.jpeg(from: image) {
                    photoJPEG = jpeg
                    photoMessage = nil
                } else {
                    photoMessage = "Das Foto konnte nicht gespeichert werden."
                }
            }
            .ignoresSafeArea()
        }
    }

    private func openCamera() {
        guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
            photoMessage = "Auf diesem Gerät ist keine Kamera verfügbar."
            return
        }
        photoSelection = nil
        photoMessage = nil
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            showingCamera = true
        case .notDetermined:
            Task { @MainActor in
                if await AVCaptureDevice.requestAccess(for: .video) {
                    showingCamera = true
                } else {
                    photoMessage = "Bitte erlaube den Kamerazugriff in den iPhone-Einstellungen."
                }
            }
        case .denied, .restricted:
            photoMessage = "Bitte erlaube den Kamerazugriff in den iPhone-Einstellungen."
        @unknown default:
            photoMessage = "Kamerazugriff nicht verfügbar."
        }
    }

    private func diameterPreset(_ title: String, _ value: Double) -> some View {
        Button(title) { wheelDiameterMillimeters = value }
            .buttonStyle(RideGlassButtonStyle())
            .tint(abs(wheelDiameterMillimeters - value) < 0.5 ? .orange : .secondary)
    }

    private func save() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let profile = BikeProfile(
            id: existingProfile?.id ?? UUID(),
            name: cleanName,
            kind: kind,
            wheelDiameterMillimeters: wheelDiameterMillimeters,
            photoJPEG: photoJPEG,
            sensorConfiguration: manager.library.profiles.first(where: { $0.id == existingProfile?.id })?.sensorConfiguration
                ?? (manager.library.profiles.isEmpty ? nil : BikeSensorConfiguration()),
            createdAt: existingProfile?.createdAt ?? now,
            updatedAt: now
        )
        guard profile.isValid else {
            validationMessage = "Bitte einen Namen und einen Abroll-Durchmesser zwischen 250 und 900 mm eingeben."
            return
        }
        let shouldActivate = existingProfile == nil && manager.library.profiles.isEmpty
        if manager.upsert(profile, makeActive: shouldActivate) {
            dismiss()
        } else {
            validationMessage = manager.lastError ?? "Fahrradprofil konnte nicht gespeichert werden."
        }
    }
}


/// No decorative substitute when a profile has no photograph.
struct BikeProfilePhoto: View {
    let data: Data?
    let maxHeight: CGFloat

    var body: some View {
        if let data, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: maxHeight)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

/// Generate a small upright JPEG with a fresh pixel buffer. This also strips
/// EXIF location and other metadata from the stored copy. No network upload.
private enum BikePhotoEncoder {
    static func jpeg(from data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1280,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { return nil }
        return jpeg(from: UIImage(cgImage: image))
    }

    static func jpeg(from image: UIImage) -> Data? {
        guard image.size.width.isFinite, image.size.height.isFinite,
              image.size.width > 0, image.size.height > 0 else { return nil }
        let longest = max(image.size.width, image.size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        for maximum in [1280.0, 960.0, 720.0, 480.0, 320.0] {
            let ratio = min(1, CGFloat(maximum) / longest)
            let size = CGSize(width: max(1, floor(image.size.width * ratio)),
                              height: max(1, floor(image.size.height * ratio)))
            let rendered = UIGraphicsImageRenderer(size: size, format: format).image { context in
                let rect = CGRect(origin: .zero, size: size)
                context.cgContext.setFillColor(UIColor.white.cgColor)
                context.cgContext.fill(rect)
                image.draw(in: rect)
            }
            for quality in [0.85, 0.72, 0.58, 0.45, 0.30] {
                if let jpeg = rendered.jpegData(compressionQuality: CGFloat(quality)),
                   !jpeg.isEmpty, jpeg.count <= BikeProfile.maximumPhotoBytes {
                    return jpeg
                }
            }
        }
        return nil
    }
}

private struct BikeCameraCapture: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {
        context.coordinator.onFinish = onFinish
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onFinish(nil)
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }
    }
}
