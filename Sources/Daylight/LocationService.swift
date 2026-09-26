import CoreLocation
import Foundation

final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    var onPlace: ((String, CLLocation) -> Void)?
    var onFailure: ((String) -> Void)?
    private var waitingForAuthorization = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestCurrent() {
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForAuthorization = true
            manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways:
            manager.requestLocation()
        default:
            onFailure?("Location access is off. Turn it on for Daylight in System Settings.")
        }
    }

    func search(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onFailure?("Type a city name first.")
            return
        }
        geocoder.cancelGeocode()
        geocoder.geocodeAddressString(trimmed) { [weak self] marks, _ in
            DispatchQueue.main.async {
                guard let mark = marks?.first, let location = mark.location else {
                    self?.onFailure?("No matching place.")
                    return
                }
                let name = mark.locality ?? mark.name ?? trimmed
                self?.onPlace?(name, location)
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waitingForAuthorization else { return }
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            waitingForAuthorization = false
            manager.requestLocation()
        case .denied, .restricted:
            waitingForAuthorization = false
            onFailure?("Location access is off. Turn it on for Daylight in System Settings.")
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(location) { [weak self] marks, _ in
            DispatchQueue.main.async {
                let name = marks?.first?.locality ?? marks?.first?.name ?? "Current location"
                self?.onPlace?(name, location)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onFailure?(error.localizedDescription)
    }
}
