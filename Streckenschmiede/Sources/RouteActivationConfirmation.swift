import Foundation

enum RouteActivationConfirmationError: Error, Equatable, LocalizedError {
    case noPendingRoute
    case noSelectedMapLayer
    case invalidMapLayer

    var errorDescription: String? {
        switch self {
        case .noPendingRoute:
            "Es ist keine Route zur Aktivierung vorgemerkt."
        case .noSelectedMapLayer:
            "Vor dem Start muss eine Kartenansicht gewählt werden."
        case .invalidMapLayer:
            "Die gewählte Kartenansicht ist ungültig."
        }
    }
}

struct ConfirmedRouteActivation: Equatable, Sendable {
    let plan: RideRoutePlan
    let mapLayerRawValue: String
}

/// Keeps map selection and final navigation confirmation separate. Merely
/// choosing a map must never activate or replace the current route.
struct RouteActivationConfirmation: Equatable, Sendable {
    private(set) var pendingPlan: RideRoutePlan?
    private(set) var pendingMapLayerRawValue: String?

    var needsMapChoice: Bool {
        pendingPlan != nil && pendingMapLayerRawValue == nil
    }

    var needsFinalConfirmation: Bool {
        pendingPlan != nil && pendingMapLayerRawValue != nil
    }

    mutating func begin(with plan: RideRoutePlan) {
        pendingPlan = plan
        pendingMapLayerRawValue = nil
    }

    mutating func selectMapLayer(rawValue: String) throws {
        guard pendingPlan != nil else {
            throw RouteActivationConfirmationError.noPendingRoute
        }
        let normalized = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, normalized.count <= 64 else {
            throw RouteActivationConfirmationError.invalidMapLayer
        }
        pendingMapLayerRawValue = normalized
    }

    mutating func confirm() throws -> ConfirmedRouteActivation {
        guard let pendingPlan else {
            throw RouteActivationConfirmationError.noPendingRoute
        }
        guard let pendingMapLayerRawValue else {
            throw RouteActivationConfirmationError.noSelectedMapLayer
        }
        let selection = ConfirmedRouteActivation(
            plan: pendingPlan,
            mapLayerRawValue: pendingMapLayerRawValue
        )
        cancel()
        return selection
    }

    mutating func cancel() {
        pendingPlan = nil
        pendingMapLayerRawValue = nil
    }
}
