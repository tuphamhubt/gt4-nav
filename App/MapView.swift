import MapLibre
import SwiftUI

/// Bản đồ cần hiện gì lúc này.
struct MapScene: Equatable {
    enum Mode: Equatable { case browse, preview, navigate }
    var mode: Mode = .browse
    var destination: GeoPoint?
    var routeID: UUID?
    var follows = true
    var styleURL: URL
}

struct MapView: UIViewRepresentable {
    var scene: MapScene
    var route: Route?
    var source: MapLocationSource
    var bottomInset: CGFloat
    var onLongPress: (GeoPoint) -> Void
    var onFollowChange: (Bool) -> Void
    var onStyleFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MLNMapView {
        let map = MLNMapView(frame: .zero, styleURL: scene.styleURL)
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.delegate = context.coordinator
        map.logoView.isHidden = true
        map.compassViewPosition = .topRight
        map.attributionButtonPosition = .bottomLeft
        map.maximumZoomLevel = 19
        // Việt Nam, cho tới khi có vị trí
        map.setCenter(CLLocationCoordinate2D(latitude: 16.0, longitude: 106.5), zoomLevel: 4.6, animated: false)
        map.locationManager = source
        map.showsUserLocation = true
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPressed(_:)))
        map.addGestureRecognizer(press)
        context.coordinator.map = map
        return map
    }

    func updateUIView(_ map: MLNMapView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.apply(scene, route: route, bottomInset: bottomInset)
    }

    final class Coordinator: NSObject, MLNMapViewDelegate {
        var parent: MapView
        weak var map: MLNMapView?
        private var applied: MapScene?
        private var appliedInset: CGFloat = 0
        private var pin: MLNPointAnnotation?
        private var route: Route?
        private var hasCentered = false
        private var changingCamera = false

        init(_ parent: MapView) { self.parent = parent }

        /// Lần đầu có vị trí thì đưa bản đồ về đó. Vị trí có thể đến trước khi bản đồ kịp hiện lên.
        private func centerIfNeeded() {
            guard !hasCentered, let map, map.bounds.width > 0, map.userLocation?.location != nil, let applied else { return }
            hasCentered = true
            if applied.mode == .browse && applied.follows { moveCamera(applied, from: nil) }
        }

        func apply(_ scene: MapScene, route: Route?, bottomInset: CGFloat) {
            guard let map else { return }
            let old = applied
            applied = scene
            self.route = route

            if old?.styleURL != scene.styleURL, map.styleURL != scene.styleURL { map.styleURL = scene.styleURL }
            if abs(appliedInset - bottomInset) > 1 {
                appliedInset = bottomInset
                map.attributionButtonMargins = CGPoint(x: 8, y: bottomInset + 4)
            }
            if old?.destination != scene.destination {
                if let pin { map.removeAnnotation(pin) }
                pin = nil
                if let destination = scene.destination {
                    let annotation = MLNPointAnnotation()
                    annotation.coordinate = destination.coordinate
                    map.addAnnotation(annotation)
                    pin = annotation
                }
            }
            if old?.routeID != scene.routeID, let style = map.style { drawRoute(style) }
            if old?.mode != scene.mode || old?.routeID != scene.routeID || (old?.follows != scene.follows && scene.follows)
                || (scene.mode == .preview && old?.destination != scene.destination) {
                moveCamera(scene, from: old?.mode)
            }
            centerIfNeeded()
        }

        private func moveCamera(_ scene: MapScene, from old: MapScene.Mode?) {
            guard let map, map.bounds.width > 0 else { return }
            changingCamera = true
            defer { changingCamera = false }
            switch scene.mode {
            case .browse:
                if scene.follows, let here = map.userLocation?.location {
                    flat(map, to: here.coordinate, zoom: 15.5) { map.setUserTrackingMode(.follow, animated: true, completionHandler: nil) }
                } else if scene.follows {
                    map.setUserTrackingMode(.follow, animated: true, completionHandler: nil)
                }
            case .preview:
                map.setUserTrackingMode(.none, animated: false, completionHandler: nil)
                if let route {
                    // Điểm đến có thể nằm lùi vào trong so với mặt đường, nên tính cả nó vào khung nhìn
                    let coordinates = route.points.map(\.coordinate) + [scene.destination?.coordinate].compactMap { $0 }
                    map.direction = 0
                    let insets = UIEdgeInsets(top: 120, left: 44, bottom: appliedInset + 36, right: 44)
                    coordinates.withUnsafeBufferPointer { buffer in
                        guard let base = buffer.baseAddress else { return }
                        map.setVisibleCoordinates(base, count: UInt(buffer.count), edgePadding: insets, animated: true)
                    }
                } else if let destination = scene.destination {
                    flat(map, to: destination.coordinate, zoom: 15.5, then: nil)
                }
            case .navigate:
                guard scene.follows else { return }
                let here = map.userLocation?.location
                let camera = map.camera
                if let here { camera.centerCoordinate = here.coordinate }
                camera.pitch = 45
                if let course = here?.course, course >= 0 { camera.heading = course }
                camera.altitude = MLNAltitudeForZoomLevel(17, 45, camera.centerCoordinate.latitude, map.bounds.size)
                // Nhảy thẳng tới, không chạy hiệu ứng: hiệu ứng bị vị trí GPS kế tiếp cắt ngang thì bản đồ kẹt ở mức phóng cũ
                map.setCamera(camera, animated: false)
                map.setUserTrackingMode(.followWithCourse, animated: false, completionHandler: nil)
            }
        }

        private func flat(_ map: MLNMapView, to center: CLLocationCoordinate2D, zoom: Double, then: (() -> Void)?) {
            let camera = map.camera
            camera.centerCoordinate = center
            camera.pitch = 0
            camera.heading = 0
            camera.altitude = MLNAltitudeForZoomLevel(zoom, 0, center.latitude, map.bounds.size)
            map.setCamera(camera, withDuration: 0.6, animationTimingFunction: CAMediaTimingFunction(name: .easeInEaseOut)) { then?() }
        }

        // MARK: Nét tuyến

        private func drawRoute(_ style: MLNStyle) {
            for id in ["gt4-route", "gt4-route-casing"] {
                if let layer = style.layer(withIdentifier: id) { style.removeLayer(layer) }
            }
            if let source = style.source(withIdentifier: "gt4-route") { style.removeSource(source) }
            guard let route else { return }
            var coordinates = route.points.map(\.coordinate)
            let line = MLNPolylineFeature(coordinates: &coordinates, count: UInt(coordinates.count))
            let source = MLNShapeSource(identifier: "gt4-route", shape: line, options: nil)
            style.addSource(source)

            func layer(_ id: String, _ color: UIColor, _ widths: [Double: Double]) -> MLNLineStyleLayer {
                let layer = MLNLineStyleLayer(identifier: id, source: source)
                layer.lineColor = NSExpression(forConstantValue: color)
                layer.lineCap = NSExpression(forConstantValue: "round")
                layer.lineJoin = NSExpression(forConstantValue: "round")
                let stops: [Any] = widths.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] }
                layer.lineWidth = NSExpression(mglJSONObject: (["interpolate", ["linear"], ["zoom"]] as [Any]) + stops)
                return layer
            }
            let casing = layer("gt4-route-casing", UIColor(red: 0.05, green: 0.28, blue: 0.63, alpha: 1), [10: 6, 14: 9, 18: 18])
            let fill = layer("gt4-route", UIColor(red: 0.18, green: 0.52, blue: 0.98, alpha: 1), [10: 4, 14: 6, 18: 13])
            // Nằm trên mọi con đường nhưng dưới tên đường, để vẫn đọc được chữ
            if let lastRoad = style.layers.last(where: { $0 is MLNLineStyleLayer }) {
                style.insertLayer(casing, above: lastRoad)
                style.insertLayer(fill, above: casing)
            } else {
                style.addLayer(casing)
                style.addLayer(fill)
            }
        }

        // MARK: MLNMapViewDelegate

        func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
            drawRoute(style)
            preferVietnameseLabels(style)
            hideBusStops(style)
            centerIfNeeded()
        }

        /// Trạm xe buýt dày đặc che hết tên đường, người đi xe máy không cần.
        private func hideBusStops(_ style: MLNStyle) {
            style.layer(withIdentifier: "poi_transit")?.isVisible = false
            let notBus = NSPredicate(mglJSONObject: ["!=", ["get", "class"], "bus"] as [Any])
            for case let layer as MLNSymbolStyleLayer in style.layers where layer.identifier.hasPrefix("poi_r") {
                layer.predicate = layer.predicate.map { NSCompoundPredicate(andPredicateWithSubpredicates: [$0, notBus]) } ?? notBus
            }
        }

        /// OpenStreetMap có cả tên tiếng Anh; ưu tiên tên gốc tiếng Việt.
        private func preferVietnameseLabels(_ style: MLNStyle) {
            guard applied?.styleURL.host?.contains("openfreemap") == true else { return }
            for case let layer as MLNSymbolStyleLayer in style.layers {
                guard let text = layer.text, text.description.contains("name") else { continue }
                layer.text = NSExpression(mglJSONObject: ["coalesce", ["get", "name:vi"], ["get", "name"]] as [Any])
            }
        }

        func mapViewDidFailLoadingMap(_ mapView: MLNMapView, withError error: Error) {
            Task { @MainActor in self.parent.onStyleFailure() }
        }

        func mapView(_ mapView: MLNMapView, didUpdate userLocation: MLNUserLocation?) {
            centerIfNeeded()
        }

        func mapView(_ mapView: MLNMapView, didChange mode: MLNUserTrackingMode, animated: Bool) {
            guard !changingCamera, let applied, applied.mode != .preview else { return }
            let follows = mode != .none
            Task { @MainActor in self.parent.onFollowChange(follows) }
        }

        // Khi dẫn đường, vị trí của mình nằm ở phần dưới màn hình để nhìn được xa hơn phía trước
        func mapViewUserLocationAnchorPoint(_ mapView: MLNMapView) -> CGPoint {
            let size = mapView.bounds.size
            return applied?.mode == .navigate ? CGPoint(x: size.width / 2, y: size.height * 0.68) : CGPoint(x: size.width / 2, y: size.height / 2)
        }

        func mapView(_ mapView: MLNMapView, annotationCanShowCallout annotation: MLNAnnotation) -> Bool { false }

        @objc func longPressed(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let map, applied?.mode != .navigate else { return }
            let c = map.convert(gesture.location(in: map), toCoordinateFrom: map)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onLongPress(GeoPoint(lat: c.latitude, lon: c.longitude))
        }
    }
}
