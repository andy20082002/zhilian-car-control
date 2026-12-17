import Foundation

/// Result of reading the account vehicle list. A successful read does not mean
/// that BLE metadata is complete or that a key is authorized for the vehicle.
enum VehicleListRefreshOutcome: Equatable, Sendable {
    case success
    case busy
    case notLoggedIn
    case demo
    case unavailable
    case failure(message: String)
}
