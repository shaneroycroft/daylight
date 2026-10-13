import CoreLocation
import Foundation

final class LocationService: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    var onPlace: ((String, CLLocation, Bool) -> Void)?
    var onFailure: ((String) -> Void)?
    private var waitingForAuthorization = false
    private var requestID = 0
    private var pendingFollowsDevice = false
    private var reportFailure = true

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestCurrent() {
        pendingFollowsDevice = true
        reportFailure = true
        switch manager.authorizationStatus {
        case .notDetermined:
            waitingForAuthorization = true
            manager.requestWhenInUseAuthorization()
        case .authorized, .authorizedAlways:
            requestID += 1
            manager.requestLocation()
        default:
            onFailure?("Location access is off. Turn it on for Daylight in System Settings.")
        }
    }

    /// One fix after wake. Does nothing until the user has already allowed location.
    func refreshIfAuthorized() {
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            pendingFollowsDevice = true
            reportFailure = false
            requestID += 1
            manager.requestLocation()
        default:
            break
        }
    }

    func search(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onFailure?("Type a city name first.")
            return
        }
        requestID += 1
        let request = requestID
        pendingFollowsDevice = false
        reportFailure = true
        geocoder.cancelGeocode()
        geocoder.geocodeAddressString(trimmed) { [weak self] marks, _ in
            DispatchQueue.main.async {
                guard self?.requestID == request else { return }
                guard let mark = marks?.first, let location = mark.location else {
                    self?.onFailure?("No matching place.")
                    return
                }
                let name = mark.locality ?? mark.name ?? trimmed
                self?.onPlace?(name, location, false)
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waitingForAuthorization else { return }
        switch manager.authorizationStatus {
        case .authorized, .authorizedAlways:
            waitingForAuthorization = false
            requestID += 1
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
        let request = requestID
        let follows = pendingFollowsDevice
        geocoder.cancelGeocode()
        geocoder.reverseGeocodeLocation(location) { [weak self] marks, _ in
            DispatchQueue.main.async {
                guard self?.requestID == request else { return }
                let name = marks?.first?.locality ?? marks?.first?.name ?? "Current location"
                self?.onPlace?(name, location, follows)
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard reportFailure else { return }
        onFailure?(error.localizedDescription)
    }
}
