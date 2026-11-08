import Foundation
import CoreLocation
import SwiftUI

/// 位置标签：获取当前坐标，给录音打地点标签。
@MainActor
final class LocationTagger: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationTagger()
    @Published var lastLocation: CLLocation?
    @Published var authorized = false
    private let mgr = CLLocationManager()

    override init() {
        super.init()
        mgr.delegate = self
        mgr.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func request() {
        mgr.requestWhenInUseAuthorization()
        mgr.startUpdatingLocation()
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in
            self.lastLocation = locations.last
            manager.stopUpdatingLocation()
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            #if os(macOS)
            self.authorized = manager.authorizationStatus == .authorized
            #else
            self.authorized = manager.authorizationStatus == .authorizedWhenInUse
                || manager.authorizationStatus == .authorizedAlways
            #endif
        }
    }
}
