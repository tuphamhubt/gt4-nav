import Foundation
import UserNotifications

/// Đưa chỉ dẫn ra ngoài app. Đồng hồ đang nối thẳng với app thì gửi thẳng; nếu không thì phát thông báo trên iPhone,
/// Huawei Health sẽ chuyển thông báo đó sang GT4.
@MainActor
final class Alerts: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Alerts()

    private let center = UNUserNotificationCenter.current()
    private var delivered: [String] = []

    override private init() {
        super.init()
        center.delegate = self
    }

    @discardableResult
    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func isAllowed() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        return status == .authorized || status == .provisional
    }

    func send(title: String, body: String) {
        if NavWatchFeature.shared.isWatchAppActive { return }
        if let link = WatchCenter.shared.link, link.isPaired {
            link.notify(title: title, text: body)
            return
        }
        post(title: title, body: body, after: nil)
    }

    /// Thông báo thử, để kịp khoá máy và nhìn đồng hồ.
    func sendTest(after seconds: TimeInterval = 5) async -> Bool {
        await requestPermission()
        guard await isAllowed() else { return false }
        let title = AppSettings.shared.usesSymbols ? "➡️ 200 m rẽ phải" : "200 m rẽ phải"
        post(title: title, body: "Vào Nguyễn Trãi, rồi rẽ trái", after: seconds)
        return true
    }

    func clear() {
        center.removeAllDeliveredNotifications()
        delivered.removeAll()
    }

    private func post(title: String, body: String, after seconds: TimeInterval?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = "nav"
        // Mỗi lần một mã mới thì đồng hồ mới rung; cái cũ được dọn đi để không dồn đống
        let id = "nav-\(UUID().uuidString)"
        let trigger = seconds.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        if delivered.count >= 2 { center.removeDeliveredNotifications(withIdentifiers: [delivered.removeFirst()]) }
        delivered.append(id)
    }

    // App đang mở thì trên màn hình đã có chỉ dẫn, chỉ cần đưa vào danh sách để đồng hồ nhận được
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.list, .sound])
    }
}
