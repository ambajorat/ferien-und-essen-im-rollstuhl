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

    /// Aktuellen Standort holen – robust über kurze Live-Updates mit Timeout.
    /// `erzwingeNeu`: auch bei vorhandenem Cache neu messen (für den „Standort“-Button,
    /// damit er nicht nur den alten Fix wiederverwendet).
    func aktuellePosition(erzwingeNeu: Bool = false) async -> CLLocation? {
        if status == .denied || status == .restricted { return nil }
        if !erzwingeNeu, let standort { return standort }
        if status == .notDetermined { manager.requestWhenInUseAuthorization() }

        // Kontinuierliche Updates sind zuverlässiger als der Einmal-Fix requestLocation()
        // (der bei „kaltem“ GPS gern fehlschlägt – Ursache der „mal geht’s, mal nicht“-Klicks).
        manager.startUpdatingLocation()
        let fix = await withCheckedContinuation { (c: CheckedContinuation<CLLocation?, Never>) in
            warteAufFix.append(c)
            // Timeout auf dem Main-Thread (serialisiert mit den Delegate-Callbacks),
            // damit der Button nie endlos hängt.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self else { return }
                self.fixMelden(self.standort)
            }
        }
        manager.stopUpdatingLocation()
        return fix ?? standort
    }

    private func fixMelden(_ ort: CLLocation?) {
        guard !warteAufFix.isEmpty else { return }   // nur ein einziges Mal auflösen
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
        guard let neu = locs.last else { return }
        standort = neu
        fixMelden(neu)
    }

    // Ein einzelner Fehler beendet die Suche NICHT sofort – Live-Updates oder der
    // Timeout entscheiden. Sonst würde ein kurzer GPS-Aussetzer den Button „scheitern“ lassen.
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) { }
}
