import CoreLocation
import MapKit
import SwiftUI

private struct RoutePlannerCandidate {
    let plan: RideRoutePlan
    let title: String
    let notices: [String]
}

struct RoutePlannerView: View {
    let origin: CLLocationCoordinate2D?
    var initialDestinationCoordinate: CLLocationCoordinate2D? = nil
    var bikeKind: BikeKind? = nil
    let onSelectRoute: (RideRoutePlan) -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage("rideRoutingProvider") private var routingProviderRaw = RoutingProviderKind.osmValhalla.rawValue
    @AppStorage("rideRoutingProfile") private var routingProfileRaw = BicycleRoutingProfile.preferCycleways.rawValue
    @AppStorage("rideMapLayer") private var rideMapLayerRaw = RideMapLayer.appleStandard.rawValue
    @AppStorage("valhallaEndpoint") private var valhallaEndpoint = ValhallaEndpointPolicy.publicTestEndpoint
    @StateObject private var positionPicker = CurrentPositionPicker()
    @State private var pickedOrigin: CLLocationCoordinate2D?
    private var effectiveOrigin: CLLocationCoordinate2D? { pickedOrigin ?? origin }
    @State private var query = ""
    @State private var queryFocused = false
    @State private var searchResults: [MKMapItem] = []
    @State private var routes: [RoutePlannerCandidate] = []
    @State private var selectedRouteIndex = 0
    @State private var destination: MKMapItem?
    @State private var isSearching = false
    @State private var isRouting = false
    @State private var errorMessage: String?
    @State private var didLoadInitialDestination = false
    @State private var routeActivation = RouteActivationConfirmation()
    @State private var showingMapChoice = false
    @State private var showingStartConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                Section("Routing & Karte") {
                    Picker("Routenberechnung", selection: $routingProviderRaw) {
                        ForEach(RoutingProviderKind.allCases) { provider in
                            Label(provider.title, systemImage: provider.systemImage)
                                .tag(provider.rawValue)
                        }
                    }
                    if routingProvider == .osmValhalla {
                        Picker("Fahrradprofil", selection: $routingProfileRaw) {
                            ForEach(BicycleRoutingProfile.allCases) { profile in
                                Text(profile.title).tag(profile.rawValue)
                            }
                        }
                        Text(routingProfile.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Label(
                            "Start, Ziel und Zwischenziele werden zur Berechnung an den gewählten Valhalla-Server übertragen.",
                            systemImage: "network"
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Picker("Karten-Grundeinstellung", selection: $rideMapLayerRaw) {
                        ForEach(RideMapLayer.availableLayers) { layer in
                            Label(layer.title, systemImage: layer.systemImage).tag(layer.rawValue)
                        }
                    }
                    Text("Beim Übernehmen fragt BikeXercise die sichtbare Karte ab und verlangt danach eine letzte Startbestätigung. Kartenansicht und Routingmotor bleiben getrennt.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Ziel") {
                    HStack(spacing: 10) {
                        SelectAllAddressField(
                            text: $query,
                            placeholder: "Adresse oder Ort suchen",
                            focused: $queryFocused,
                            onSubmit: {
                                queryFocused = false
                                startSearch()
                            }
                        )
                        .frame(minHeight: 34)
                        Button { queryFocused = false; startSearch() } label: {
                            if isSearching {
                                ProgressView()
                            } else {
                                Image(systemName: "magnifyingglass")
                            }
                        }
                        .buttonStyle(RideGlassButtonStyle())
                        .tint(.orange)
                        .disabled(searchText.isEmpty || isSearching || isRouting || positionPicker.isLocating)
                        .accessibilityLabel("Ziel suchen")
                        Button {
                            pickCurrentPosition(asStart: false)
                        } label: {
                            Image(systemName: "scope")
                                .font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.blue)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(RideHapticPlainButtonStyle())
                        .disabled(isSearching || isRouting || positionPicker.isLocating)
                        .accessibilityLabel("Aktuelle GPS-Position als Ziel übernehmen")
                    }

                    Button {
                        pickCurrentPosition(asStart: true)
                    } label: {
                        HStack {
                            Label(effectiveOrigin == nil ? "GPS-Startposition wird gesucht" : "Start: aktuelle GPS-Position",
                                  systemImage: effectiveOrigin == nil ? "location.slash" : "location.fill")
                                .foregroundStyle(effectiveOrigin == nil ? Color.orange : Color.secondary)
                            Spacer()
                            if positionPicker.isLocating { ProgressView() }
                            else { Image(systemName: "scope").font(.system(size: 21, weight: .semibold)).foregroundStyle(.blue) }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(RideHapticPlainButtonStyle())
                    .disabled(isSearching || isRouting || positionPicker.isLocating)
                    .accessibilityLabel("Aktuelle GPS-Position als Start übernehmen")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }

                if !searchResults.isEmpty {
                    Section("Suchergebnisse") {
                        ForEach(Array(searchResults.enumerated()), id: \.offset) { _, item in
                            Button {
                                calculateRoutes(to: item)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name ?? "Ziel")
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    if let address = item.placemark.title, address != item.name {
                                        Text(address)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .disabled(effectiveOrigin == nil || isRouting || positionPicker.isLocating)
                        }
                    }
                }

                if isRouting {
                    Section {
                        HStack {
                            ProgressView()
                            Text(routingProvider == .osmValhalla
                                 ? "OSM-Fahrradrouten werden berechnet …"
                                 : "Apple-Fahrradrouten werden berechnet …")
                        }
                    }
                }

                if !routes.isEmpty, let destination {
                    Section("Routen auf der Karte auswählen") {
                        RoutePlannerPreview(
                            origin: effectiveOrigin,
                            destination: destination.placemark.coordinate,
                            routes: routes.indices.map { index in
                                RoutePreviewLine(
                                    id: index,
                                    coordinates: routes[index].plan.points.map {
                                        CLLocationCoordinate2D(
                                            latitude: $0.latitude,
                                            longitude: $0.longitude
                                        )
                                    }
                                )
                            },
                            selectedIndex: $selectedRouteIndex
                        )
                        if routes.indices.contains(selectedRouteIndex) {
                            let route = routes[selectedRouteIndex]
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(route.title)
                                        .font(.headline)
                                    Text("\(formatDistance(route.plan.distanceMeters)) · \(formatDuration(route.plan.expectedTravelTime))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Übernehmen") {
                                    use(route: route)
                                }
                                .buttonStyle(RideGlassButtonStyle())
                                .tint(.orange)
                            }
                        }
                    }
                }

                if !routes.isEmpty {
                    Section("Routendetails") {
                        ForEach(routes.indices, id: \.self) { index in
                            let route = routes[index]
                            Button {
                                selectedRouteIndex = index
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text("\(index + 1)")
                                            .font(.caption.weight(.black))
                                            .frame(width: 26, height: 26)
                                            .background(
                                                selectedRouteIndex == index ? Color.orange : Color.secondary.opacity(0.25),
                                                in: Circle()
                                            )
                                            .foregroundStyle(selectedRouteIndex == index ? Color.black : Color.primary)
                                        Text(route.title)
                                            .font(.headline)
                                        Spacer()
                                        Image(systemName: selectedRouteIndex == index
                                              ? "checkmark.circle.fill"
                                              : "circle")
                                            .foregroundStyle(selectedRouteIndex == index ? Color.orange : Color.secondary)
                                    }
                                    Text("\(formatDistance(route.plan.distanceMeters)) · \(formatDuration(route.plan.expectedTravelTime))")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    if !route.notices.isEmpty {
                                        Text(route.notices.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                            .lineLimit(3)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }

                Section {
                    Text(routingProvider == .osmValhalla
                         ? "Valhalla berechnet mit OpenStreetMap-Daten. Das Profil steuert Radweg-, Hauptstraßen-, Hügel- und Oberflächengewichtung. Die Datenqualität hängt von den OSM-Einträgen vor Ort ab."
                         : "Apple MapKit liefert ein Fahrradprofil, aber keine Regler für Radweg-, Untergrund-, Gravel- oder Straßenanteil.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Ziel planen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { loadInitialDestinationIfNeeded() }
        .onDisappear { positionPicker.cancel() }
        .onChange(of: routingProviderRaw) { _, _ in recalculateCurrentDestination() }
        .onChange(of: routingProfileRaw) { _, _ in
            if routingProvider == .osmValhalla { recalculateCurrentDestination() }
        }
        .confirmationDialog(
            "Welche Karte während der Navigation?",
            isPresented: $showingMapChoice,
            titleVisibility: .visible
        ) {
            ForEach(RideMapLayer.availableLayers) { layer in
                Button(layer.title) { reviewPendingRoute(on: layer) }
            }
            Button("Abbrechen", role: .cancel) { cancelPendingRoute() }
        } message: {
            Text("Das ändert nur die sichtbare Karte. Die Route wurde mit \(routingProvider.title) berechnet.")
        }
        .alert(
            "Navigation wirklich starten?",
            isPresented: $showingStartConfirmation
        ) {
            Button("Navigation starten") { confirmPendingRoute() }
            Button("Abbrechen", role: .cancel) { cancelPendingRoute() }
        } message: {
            Text(routeActivationSummary)
        }
    }

    private var routingProvider: RoutingProviderKind {
        RoutingProviderKind(rawValue: routingProviderRaw) ?? .osmValhalla
    }

    private var routingProfile: BicycleRoutingProfile {
        BicycleRoutingProfile(rawValue: routingProfileRaw) ?? .preferCycleways
    }

    private var searchText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func pickCurrentPosition(asStart: Bool) {
        queryFocused = false
        positionPicker.request { result in
            switch result {
            case .success(let coordinate):
                errorMessage = nil
                if asStart {
                    pickedOrigin = coordinate
                    if let destination { calculateRoutes(to: destination) }
                } else {
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
                    item.name = "Aktuelle Position"
                    query = "Aktuelle Position"
                    searchResults = []
                    if effectiveOrigin == nil { pickedOrigin = coordinate }
                    calculateRoutes(to: item)
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
    }

    private func startSearch() {
        guard !searchText.isEmpty, !isSearching, !isRouting, !positionPicker.isLocating else { return }
        Task { await search() }
    }

    private func loadInitialDestinationIfNeeded() {
        guard !didLoadInitialDestination,
              let initialDestinationCoordinate else { return }
        didLoadInitialDestination = true
        let item = MKMapItem(placemark: MKPlacemark(
            coordinate: initialDestinationCoordinate
        ))
        item.name = "Kartenpunkt"
        query = "Kartenpunkt"
        calculateRoutes(to: item)
    }

    @MainActor
    private func search() async {
        isSearching = true
        errorMessage = nil
        searchResults = []
        routes = []
        destination = nil
        defer { isSearching = false }
        do {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = searchText
            request.resultTypes = [.address, .pointOfInterest]
            if let origin = effectiveOrigin {
                request.region = MKCoordinateRegion(
                    center: origin,
                    latitudinalMeters: 100_000,
                    longitudinalMeters: 100_000
                )
            }
            let response = try await MKLocalSearch(request: request).start()
            searchResults = Array(response.mapItems.prefix(8))
            if searchResults.isEmpty { errorMessage = "Kein passendes Ziel gefunden" }
        } catch {
            errorMessage = "Zielsuche fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    private func calculateRoutes(to item: MKMapItem) {
        Task { await calculateRoutesAsync(to: item) }
    }

    @MainActor
    private func calculateRoutesAsync(to item: MKMapItem) async {
        guard let origin = effectiveOrigin else {
            errorMessage = "GPS-Startposition fehlt"
            return
        }
        isRouting = true
        errorMessage = nil
        routes = []
        selectedRouteIndex = 0
        destination = item
        defer { isRouting = false }
        let target = item.placemark.coordinate
        if CLLocation(latitude: origin.latitude, longitude: origin.longitude).distance(
            from: CLLocation(latitude: target.latitude, longitude: target.longitude)) < 5 {
            errorMessage = "Start und Ziel liegen am selben Ort. Bitte wähle ein anderes Ziel."
            return
        }
        do {
            switch routingProvider {
            case .appleCycling:
                let request = MKDirections.Request()
                request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
                request.destination = item
                // Apple added the Swift `.cycling` spelling to the Xcode 26 SDK,
                // while the option itself is available from iOS 14. Keep the
                // release pipeline on its proven Xcode 16 signing image and use
                // the documented option bit so the same request works there.
                request.transportType = MKDirectionsTransportType(rawValue: 1 << 3)
                request.requestsAlternateRoutes = true
                request.departureDate = Date()
                let response = try await MKDirections(request: request).calculate()
                routes = response.routes.enumerated().compactMap { index, route in
                    makeAppleCandidate(route, index: index, destinationName: item.name ?? "Ziel")
                }
            case .osmValhalla:
                let provider = try ValhallaRouteProvider(endpointString: valhallaEndpoint)
                let start = RoutePoint(latitude: origin.latitude, longitude: origin.longitude)
                let end = RoutePoint(
                    latitude: item.placemark.coordinate.latitude,
                    longitude: item.placemark.coordinate.longitude
                )
                let plans = try await provider.routes(
                    stops: [start, end],
                    destinationName: item.name ?? "Ziel",
                    profile: routingProfile,
                    bikeKind: bikeKind,
                    alternateCount: 2
                )
                routes = plans.enumerated().map { index, plan in
                    RoutePlannerCandidate(
                        plan: plan,
                        title: index == 0
                            ? routingProfile.title
                            : "Alternative \(index + 1) · \(routingProfile.title)",
                        notices: index == 0
                            ? ["OSM/Valhalla · Testdienst ohne Verfügbarkeitsgarantie"]
                            : []
                    )
                }
            }
            selectedRouteIndex = 0
            if routes.isEmpty {
                errorMessage = "Der gewählte Dienst hat für dieses Ziel keine Fahrradroute geliefert"
            }
        } catch {
            errorMessage = "Fahrradroute fehlgeschlagen: \(error.localizedDescription)"
        }
    }

    private func makeAppleCandidate(
        _ route: MKRoute,
        index: Int,
        destinationName: String
    ) -> RoutePlannerCandidate? {
        let routeCoordinates = coordinates(of: route)
        guard routeCoordinates.count > 1 else { return nil }
        let summary = "\(destinationName) · Apple Fahrrad · \(formatDistance(route.distance)) · \(formatDuration(route.expectedTravelTime))"
        let points = routeCoordinates.map {
            RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
        }
        var fallbackDistance = 0.0
        let maneuvers = route.steps.compactMap { step -> RouteManeuver? in
            defer { fallbackDistance += step.distance }
            let instruction = step.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty else { return nil }
            let stepStart = coordinates(of: step.polyline).first.map {
                RoutePoint(latitude: $0.latitude, longitude: $0.longitude)
            }
            let distanceAlong = stepStart.flatMap {
                NavigationProgressEngine.distanceAlongRoute(to: $0, route: points)
            } ?? fallbackDistance
            return RouteManeuver(
                instruction: instruction,
                distanceAlongRouteMeters: distanceAlong
            )
        }
        let plan = RideRoutePlan(
            destinationName: destinationName,
            providerName: "Apple Fahrrad",
            summary: summary,
            distanceMeters: route.distance,
            expectedTravelTime: route.expectedTravelTime,
            points: points,
            maneuvers: maneuvers,
            routingProviderID: RoutingProviderKind.appleCycling.rawValue
        )
        let name = route.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return RoutePlannerCandidate(
            plan: plan,
            title: name.isEmpty ? "Route \(index + 1)" : name,
            notices: route.advisoryNotices
        )
    }

    private func use(route: RoutePlannerCandidate) {
        routeActivation.begin(with: route.plan)
        showingMapChoice = true
    }

    private func reviewPendingRoute(on layer: RideMapLayer) {
        do {
            try routeActivation.selectMapLayer(rawValue: layer.rawValue)
            Task { @MainActor in
                await Task.yield()
                showingStartConfirmation = true
            }
        } catch {
            errorMessage = error.localizedDescription
            routeActivation.cancel()
        }
    }

    private func confirmPendingRoute() {
        do {
            let confirmed = try routeActivation.confirm()
            guard let layer = RideMapLayer(rawValue: confirmed.mapLayerRawValue) else {
                throw RouteActivationConfirmationError.invalidMapLayer
            }
            rideMapLayerRaw = layer.rawValue
            onSelectRoute(confirmed.plan)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
            routeActivation.cancel()
        }
    }

    private func cancelPendingRoute() {
        routeActivation.cancel()
    }

    private var routeActivationSummary: String {
        guard let plan = routeActivation.pendingPlan,
              let mapLayerRawValue = routeActivation.pendingMapLayerRawValue,
              let mapLayer = RideMapLayer(rawValue: mapLayerRawValue) else {
            return "Die Route wird erst nach deiner Bestätigung aktiviert."
        }
        return "\(plan.destinationName) · \(formatDistance(plan.distanceMeters)) · \(formatDuration(plan.expectedTravelTime))\n\(plan.providerName) · \(mapLayer.title)"
    }

    private func recalculateCurrentDestination() {
        guard let destination, !isRouting else { return }
        calculateRoutes(to: destination)
    }

    private func coordinates(of route: MKRoute) -> [CLLocationCoordinate2D] {
        coordinates(of: route.polyline)
    }

    private func coordinates(of polyline: MKPolyline) -> [CLLocationCoordinate2D] {
        guard polyline.pointCount > 0 else { return [] }
        var values = Array(
            repeating: CLLocationCoordinate2D(),
            count: polyline.pointCount
        )
        polyline.getCoordinates(
            &values,
            range: NSRange(location: 0, length: polyline.pointCount)
        )
        return values
    }

    private func formatDistance(_ meters: CLLocationDistance) -> String {
        meters >= 1_000
            ? String(format: "%.1f km", meters / 1_000)
            : String(format: "%.0f m", meters)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes >= 60 { return "\(minutes / 60) Std \(minutes % 60) Min" }
        return "\(minutes) Min"
    }
}

private struct RoutePreviewLine: Identifiable {
    let id: Int
    let coordinates: [CLLocationCoordinate2D]
}

private struct RoutePlannerPreview: View {
    let origin: CLLocationCoordinate2D?
    let destination: CLLocationCoordinate2D
    let routes: [RoutePreviewLine]
    @Binding var selectedIndex: Int

    private var initialPosition: MapCameraPosition {
        let coordinates = routes.flatMap(\.coordinates)
        guard coordinates.count > 1 else {
            return .region(MKCoordinateRegion(
                center: destination,
                latitudinalMeters: 2_000,
                longitudinalMeters: 2_000
            ))
        }
        let line = MKPolyline(coordinates: coordinates, count: coordinates.count)
        return .rect(line.boundingMapRect)
    }

    var body: some View {
        Map(initialPosition: initialPosition, interactionModes: [.pan, .zoom]) {
            ForEach(routes.filter { $0.id != selectedIndex }) { route in
                if route.coordinates.count > 1 {
                    MapPolyline(coordinates: route.coordinates)
                        .stroke(
                            .white.opacity(0.58),
                            style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
                        )
                }
            }
            ForEach(routes.filter { $0.id == selectedIndex }) { route in
                if route.coordinates.count > 1 {
                    MapPolyline(coordinates: route.coordinates)
                        .stroke(
                            .orange,
                            style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
                        )
                }
            }
            ForEach(routes) { route in
                if let coordinate = route.coordinates.dropFirst(route.coordinates.count / 2).first {
                    Annotation("Route \(route.id + 1)", coordinate: coordinate) {
                        Button {
                            selectedIndex = route.id
                        } label: {
                            Text("\(route.id + 1)")
                                .font(.headline.weight(.black))
                                .frame(width: 42, height: 42)
                                .foregroundStyle(selectedIndex == route.id ? Color.black : Color.white)
                                .background(
                                    selectedIndex == route.id ? Color.orange : Color.black.opacity(0.82),
                                    in: Circle()
                                )
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                                .shadow(color: .black.opacity(0.6), radius: 5, y: 2)
                        }
                        .buttonStyle(RideHapticPlainButtonStyle())
                        .accessibilityLabel("Route \(route.id + 1) auswählen")
                    }
                }
            }
            if let origin {
                Marker("Start", systemImage: "location.fill", coordinate: origin)
                    .tint(.orange)
            }
            Marker("Ziel", systemImage: "flag.checkered", coordinate: destination)
                .tint(.green)
        }
        .mapStyle(.standard(elevation: .realistic))
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .accessibilityLabel("Karte mit allen berechneten Fahrradrouten")
    }
}
