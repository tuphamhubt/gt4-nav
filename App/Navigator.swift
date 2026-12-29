import CoreLocation
import Foundation
import UIKit

/// Điều khiển một chuyến đi: nhận GPS, đưa vào bộ tính đường, báo rẽ, tìm lại đường khi đi lệch.
@MainActor
final class Navigator: ObservableObject {
    static let shared = Navigator()

    @Published private(set) var isActive = false
    @Published private(set) var isSimulating = false
    @Published private(set) var route: Route?
    @Published private(set) var destination: Place?
    @Published private(set) var state: NavState?
    @Published private(set) var isRerouting = false
    @Published private(set) var hasArrived = false
    @Published var notice: String?

    let mapSource = MapLocationSource()

    private var engine: NavigationEngine?
    private var simulation: Task<Void, Never>?
    private var rerouting: Task<Void, Never>?
    private var nextReroute = Date.distantPast
    private var lastFix: Fix?
    private let location = LocationService.shared

    private init() {
        location.onUpdate = { [weak self] in self?.receive($0) }
        NavWatchFeature.shared.onStopRequested = { [weak self] in self?.stop() }
    }

    func start(route: Route, to destination: Place, simulate: Bool = false) {
        stop()
        self.route = route
        self.destination = destination
        engine = NavigationEngine(route: route)
        state = engine?.state
        hasArrived = false
        isActive = true
        isSimulating = simulate
        nextReroute = .distantPast
        // Chạy thử cũng giữ GPS chạy nền, nhờ vậy khoá máy vẫn thấy được thông báo trên đồng hồ
        location.setNavigating(true)
        UIApplication.shared.isIdleTimerDisabled = AppSettings.shared.keepsScreenOn
        Task { await Alerts.shared.requestPermission() }
        if simulate { runSimulation(route) } else if let last = location.last { receive(last) }
    }

    func stop(arrived: Bool = false) {
        simulation?.cancel()
        simulation = nil
        rerouting?.cancel()
        rerouting = nil
        if isActive { NavWatchFeature.shared.end(arrived: arrived) }
        isActive = false
        isSimulating = false
        isRerouting = false
        hasArrived = false
        engine = nil
        state = nil
        route = nil
        destination = nil
        lastFix = nil
        location.setNavigating(false)
        UIApplication.shared.isIdleTimerDisabled = false
        Alerts.shared.clear()
        if let last = location.last { mapSource.push(last) }
    }

    /// App trên đồng hồ vừa mở: gửi lại ngay màn hình hiện tại.
    func refreshWatch() {
        guard let route, let state, isActive else { return }
        NavWatchFeature.shared.update(route: route, state: state, buzz: 0)
    }

    // MARK: - Vị trí

    private func receive(_ location: CLLocation) {
        if isSimulating { return }
        guard isActive, !hasArrived else {
            mapSource.push(location)
            return
        }
        advance(location)
    }

    private func advance(_ location: CLLocation) {
        guard let engine, !hasArrived else { return }
        let fix = location.fix
        lastFix = fix
        let events = engine.update(fix)
        let state = engine.state
        self.state = state
        mapSource.push(displayed(location, state))

        var buzz = 0
        for event in events {
            switch event {
            case .announce(let a):
                buzz = max(buzz, a.stage == .now ? 3 : (a.stage == .near ? 2 : 1))
                if a.stage != .upcoming || AppSettings.shared.announcesUpcoming {
                    Alerts.shared.send(title: a.title(symbols: AppSettings.shared.usesSymbols), body: a.body)
                }
            case .offRoute:
                buzz = 2
                Alerts.shared.send(title: "Đi lệch tuyến", body: "Đang tìm lại đường")
            case .arrived:
                arrive()
                return
            }
        }
        if state.isOffRoute { rerouteIfNeeded(fix) }
        NavWatchFeature.shared.update(route: engine.route, state: state, buzz: buzz)
    }

    /// Đang bám tuyến thì vẽ mũi tên ngay trên đường; đi lệch thì vẽ đúng vị trí GPS.
    private func displayed(_ location: CLLocation, _ state: NavState) -> CLLocation {
        guard !state.isOffRoute, state.deviation < 30 else { return location }
        return CLLocation(coordinate: state.snapped.coordinate, altitude: location.altitude, horizontalAccuracy: 5, verticalAccuracy: 5,
                          course: state.bearing, speed: max(1, location.speed), timestamp: Date())
    }

    private func arrive() {
        hasArrived = true
        simulation?.cancel()
        let name = destination?.name ?? ""
        Alerts.shared.send(title: AppSettings.shared.usesSymbols ? "🏁 Đã đến nơi" : "Đã đến nơi", body: name.isEmpty ? "Kết thúc dẫn đường" : name)
        NavWatchFeature.shared.end(arrived: true)
        location.setNavigating(false)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Tìm lại đường

    private func rerouteIfNeeded(_ fix: Fix) {
        guard rerouting == nil, Date() >= nextReroute, let destination, !isSimulating else { return }
        isRerouting = true
        rerouting = Task {
            defer {
                isRerouting = false
                rerouting = nil
            }
            do {
                let result = try await MapServices.shared.route(from: fix.point, to: destination.point,
                                                                heading: (fix.speed ?? 0) > 2 ? fix.course : nil)
                guard !Task.isCancelled, isActive else { return }
                route = result.route
                engine = NavigationEngine(route: result.route)
                state = engine?.state
                notice = result.notice
                nextReroute = Date().addingTimeInterval(8)
            } catch {
                guard !Task.isCancelled else { return }
                notice = "Chưa tìm lại được đường: \(error.localizedDescription). Đang thử lại"
                nextReroute = Date().addingTimeInterval(10)
            }
        }
    }

    // MARK: - Chạy thử

    private func runSimulation(_ route: Route) {
        simulation = Task { [weak self] in
            var offset = 0.0
            // 32 km/h, chậm lại gần chỗ rẽ
            while !Task.isCancelled, offset <= route.distance + 20 {
                guard let self, self.isActive else { return }
                let speed = (self.state?.distanceToNext ?? 100) < 35 ? 6.0 : 9.0
                let p = route.position(at: offset)
                self.advance(CLLocation(coordinate: p.point.coordinate, altitude: 5, horizontalAccuracy: 5, verticalAccuracy: 5,
                                        course: p.bearing, speed: speed, timestamp: Date()))
                offset += speed
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}
