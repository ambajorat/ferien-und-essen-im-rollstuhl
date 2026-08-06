import Foundation
import CoreLocation
import Observation

/// „In meiner Nähe“ – der Gewinn gegenüber der Website.
/// Info.plist: NSLocationWhenInUseUsageDescription setzen, z.B.
/// „Dein Standort wird nur genutzt, um barrierefreie Orte in deiner Nähe zu zeigen.“
@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    var standort: CLLocation?
    var status: CLAuthorizationStatus = .notDetermined

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func anfordern() {
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    /// Wartet auf einen aktuellen Standort-Fix (für „In meiner Nähe“).
    /// Liefert nil, wenn der Zugriff verweigert wird oder fehlschlägt.
    private var warteAufFix: [CheckedContinuation<CLLocation?, Never>] = []

    func aktuellePosition() async -> CLLocation? {
        if let standort { return standort }
        if status == .denied || status == .restricted { return nil }
        anfordern()
        return await withCheckedContinuation { warteAufFix.append($0) }
    }

    private func fixMelden(_ ort: CLLocation?) {
        let wartende = warteAufFix
        warteAufFix.removeAll()
        wartende.forEach { $0.resume(returning: ort) }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        status = m.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways { m.requestLocation() }
        else if status == .denied || status == .restricted { fixMelden(nil) }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        standort = locs.last
        fixMelden(locs.last)
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        fixMelden(nil)
    }
}
