import CoreLocation
import Foundation
import MapLibre

/// GPS của iPhone. Khi dẫn đường thì chạy cả lúc tắt màn hình.
@MainActor
final class LocationService: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = LocationService()

    @Published private(set) var last: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus
    var onUpdate: ((CLLocation) -> Void)?

    private let manager = CLLocationManager()

    override private init() {
        authorization = .notDetermined
        super.init()
        authorization = manager.authorizationStatus
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.distanceFilter = kCLDistanceFilterNone
    }

    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    func start() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.startUpdatingLocation()
    }

    func setNavigating(_ on: Bool) {
        manager.allowsBackgroundLocationUpdates = on
        manager.showsBackgroundLocationIndicator = on
        if on { manager.startUpdatingLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Bỏ vị trí cũ còn lưu trong máy
        guard let location = locations.last, location.horizontalAccuracy >= 0, abs(location.timestamp.timeIntervalSinceNow) < 20 else { return }
        last = location
        onUpdate?(location)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways { manager.startUpdatingLocation() }
    }
}

extension CLLocation {
    var geoPoint: GeoPoint { GeoPoint(lat: coordinate.latitude, lon: coordinate.longitude) }

    var fix: Fix {
        Fix(point: geoPoint, accuracy: horizontalAccuracy, speed: speed >= 0 ? speed : nil,
            course: course >= 0 && speed > 1 ? course : nil, time: timestamp)
    }
}

extension GeoPoint {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
}

/// Nguồn vị trí cho bản đồ: vị trí thật, vị trí đã kéo về tuyến, hoặc vị trí giả khi chạy thử.
final class MapLocationSource: NSObject, MLNLocationManager {
    weak var delegate: MLNLocationManagerDelegate?
    var authorizationStatus: CLAuthorizationStatus = .authorizedWhenInUse
    var headingOrientation: CLDeviceOrientation = .portrait

    private var lastLocation: CLLocation?

    func push(_ location: CLLocation) {
        lastLocation = location
        delegate?.locationManager(self, didUpdate: [location])
    }

    func requestAlwaysAuthorization() {}
    func requestWhenInUseAuthorization() {}
    func startUpdatingLocation() { if let lastLocation { delegate?.locationManager(self, didUpdate: [lastLocation]) } }
    func stopUpdatingLocation() {}
    func startUpdatingHeading() {}
    func stopUpdatingHeading() {}
    func dismissHeadingCalibrationDisplay() {}
}
