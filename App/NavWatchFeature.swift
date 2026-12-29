import Foundation

/// Gửi chỉ dẫn sang app trên GT4 (làm ở lượt 2). Chưa có app đó thì phần này nằm yên.
@MainActor
final class NavWatchFeature: WatchFeature {
    static let shared = NavWatchFeature()
    static let watchPackage = "com.tuphamhubt.gt4nav.watch"

    private weak var host: WatchFeatureHost?
    private var lastHeard: Date?
    private var lastNav: [String: Any]?
    private var lastNavAt = Date.distantPast
    private var lastPathAt = Date.distantPast
    private var pendingBuzz = 0

    var onStopRequested: (() -> Void)?
    var watchPackages: [String] { [Self.watchPackage] }

    /// App trên đồng hồ nhắn về mỗi 10 giây khi đang mở.
    var isWatchAppActive: Bool {
        guard let lastHeard, host?.isPaired == true else { return false }
        return Date().timeIntervalSince(lastHeard) < 30
    }

    func attach(to host: WatchFeatureHost) { self.host = host }
    func connectionLost() { lastHeard = nil }

    func handle(_ message: [String: Any], from package: String) async -> Bool {
        lastHeard = Date()
        switch message["t"] as? String {
        case "hello":
            lastNav = nil
            lastPathAt = .distantPast
            Navigator.shared.refreshWatch()
        case "stop": onStopRequested?()
        default: break
        }
        return true
    }

    func update(route: Route, state: NavState, buzz: Int) {
        pendingBuzz = max(pendingBuzz, buzz)
        guard isWatchAppActive, let bridge = host?.bridge(for: Self.watchPackage) else { return }
        let now = Date()
        let frame = WatchFrame.nav(state, buzz: pendingBuzz)
        // Đồng hồ nhận khoảng 3 tin/giây; chỉ gửi khi chữ trên màn hình đổi
        let changed = lastNav.map { !NSDictionary(dictionary: $0).isEqual(to: frame) } ?? true
        if changed && (pendingBuzz > 0 || now.timeIntervalSince(lastNavAt) >= 1) {
            bridge.send(frame)
            lastNav = frame
            lastNavAt = now
            pendingBuzz = 0
        }
        if now.timeIntervalSince(lastPathAt) >= 2 {
            bridge.send(WatchFrame.path(route: route, state: state))
            lastPathAt = now
        }
    }

    func end(arrived: Bool) {
        lastNav = nil
        pendingBuzz = 0
        guard isWatchAppActive else { return }
        host?.bridge(for: Self.watchPackage)?.send(["t": "end", "a": arrived ? 1 : 0])
    }
}

/// Giữ kết nối thẳng tới đồng hồ. Chỉ bật khi người dùng mở mục Đồng hồ, để lần đầu mở app không hỏi quyền Bluetooth.
@MainActor
final class WatchCenter: ObservableObject {
    static let shared = WatchCenter()
    @Published private(set) var link: WatchLink?

    private init() {
        // Đã từng nối: mở lại ngay, kể cả khi iOS đánh thức app vì đồng hồ
        if UserDefaults.standard.string(forKey: "lastWatch") != nil { activate() }
    }

    func activate() {
        if link == nil { link = WatchLink() }
    }
}
