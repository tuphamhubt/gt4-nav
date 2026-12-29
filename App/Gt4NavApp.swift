import SwiftUI

@main
struct Gt4NavApp: App {
    init() {
        // Tạo ngay lúc mở app: nhận thông báo và nối lại đồng hồ đã dùng lần trước
        _ = Alerts.shared
        _ = WatchCenter.shared
        _ = Navigator.shared
    }

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(\.locale, Locale(identifier: "vi_VN"))
        }
    }
}

/// Dùng khi chụp màn hình kiểm tra trên máy ảo: GT4NAV_DEMO = preview, nav, search, settings.
enum Demo {
    static var mode: String? { ProcessInfo.processInfo.environment["GT4NAV_DEMO"] }

    @MainActor
    static func run(model: HomeModel) async {
        guard let mode, ["preview", "nav", "arrive", "long"].contains(mode) else { return }
        try? await Task.sleep(for: .seconds(2))
        if mode == "long" {
            model.choose(Place(name: "Sân bay Tân Sơn Nhất", address: "Trường Sơn, TP. Hồ Chí Minh", point: GeoPoint(lat: 10.81580, lon: 106.66400)), remember: false)
        } else {
            model.choose(mode == "arrive" ? Place(name: "Nhà hát Thành phố", address: "Lam Sơn, TP. Hồ Chí Minh", point: GeoPoint(lat: 10.77660, lon: 106.70310))
                         : Place(name: "Dinh Độc Lập", address: "135 Nam Kỳ Khởi Nghĩa, TP. Hồ Chí Minh", point: GeoPoint(lat: 10.77735, lon: 106.69555)),
                         remember: false)
        }
        guard mode != "preview" else { return }
        for _ in 0..<60 where model.route == nil { try? await Task.sleep(for: .milliseconds(500)) }
        try? await Task.sleep(for: .seconds(2))
        if let route = model.route, let destination = model.destination { Navigator.shared.start(route: route, to: destination, simulate: true) }
    }
}
