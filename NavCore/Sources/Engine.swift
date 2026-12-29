import Foundation

/// Một lần định vị đưa vào bộ dẫn đường.
struct Fix {
    var point: GeoPoint
    /// Sai số, mét
    var accuracy: Double
    /// m/s, nil nếu chưa biết
    var speed: Double?
    /// Hướng đi 0..<360, nil nếu chưa biết (đứng yên)
    var course: Double?
    var time: Date
}

enum Stage: Int, Comparable {
    /// Vừa qua một chỗ rẽ, chỗ rẽ sau còn xa
    case upcoming, far, near, now
    static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
}

struct Announcement: Equatable {
    var stage: Stage
    var maneuver: Maneuver
    var distance: Double
    /// Chỗ rẽ liền sau đó, nếu sát nhau
    var then: Maneuver?

    func title(symbols: Bool = true) -> String {
        let mark = symbols ? maneuver.kind.emoji + " " : ""
        if maneuver.kind == .arrive {
            return mark + (stage == .now ? "Sắp đến nơi" : "Còn \(Format.distance(distance)) đến nơi")
        }
        switch stage {
        case .now: return mark + maneuver.kind.phrase + " ngay"
        default: return mark + Format.distance(distance) + " " + maneuver.kind.phrase.lowercasedFirst
        }
    }

    var body: String {
        var parts: [String] = []
        if maneuver.kind == .roundabout, let exit = maneuver.exit { parts.append("Ra lối thứ \(exit)") }
        if !maneuver.street.isEmpty, maneuver.kind != .arrive { parts.append("Vào \(maneuver.street)") }
        if let then { parts.append(parts.isEmpty ? "Rồi \(then.kind.phrase.lowercasedFirst)" : "rồi \(then.kind.phrase.lowercasedFirst)") }
        return parts.isEmpty ? "Đi theo tuyến" : parts.joined(separator: ", ")
    }
}

enum NavEvent: Equatable {
    case announce(Announcement)
    case offRoute
    case arrived
}

struct NavState: Equatable {
    /// Vị trí đã kéo về tuyến
    var snapped: GeoPoint
    var bearing: Double
    /// Đã đi, mét tính từ đầu tuyến
    var progress: Double
    var remaining: Double
    var remainingTime: Double
    var next: Maneuver
    var distanceToNext: Double
    var then: Maneuver?
    var currentStreet: String
    /// Cách tuyến bao nhiêu mét
    var deviation: Double
    var isOffRoute: Bool
}

/// Theo dõi vị trí trên tuyến và quyết định lúc nào cần báo rẽ. Không phụ thuộc iOS nên chạy test được.
final class NavigationEngine {
    let route: Route
    private(set) var state: NavState
    private(set) var hasArrived = false

    private var progress = 0.0
    private var hasFix = false
    private var lastTime: Date?
    private var speed = 8.0
    private var announced: [Int: Stage] = [:]
    private var offSince: Date?
    private var offCount = 0
    private var reportedOff = false
    private var firstAnnouncementDone = false

    /// Hai chỗ rẽ gần hơn mức này thì báo chung một lần
    static let chainDistance = 120.0

    init(route: Route) {
        self.route = route
        let start = route.position(at: 0)
        let next = Self.nextManeuver(route, after: 0)
        state = NavState(snapped: start.point, bearing: start.bearing, progress: 0, remaining: route.distance,
                         remainingTime: route.duration, next: route.maneuvers[next],
                         distanceToNext: route.offset(of: next), then: nil,
                         currentStreet: route.maneuvers.first?.street ?? "", deviation: 0, isOffRoute: false)
    }

    @discardableResult
    func update(_ fix: Fix) -> [NavEvent] {
        guard !hasArrived, fix.accuracy >= 0, fix.accuracy <= 150 else { return [] }
        let dt = lastTime.map { max(0, fix.time.timeIntervalSince($0)) } ?? 1
        lastTime = fix.time
        if let s = fix.speed, s >= 0 { speed += (s - speed) * 0.4 }

        let match = locate(fix, dt: dt)
        var events: [NavEvent] = []

        let isOff = checkOffRoute(fix, match: match)
        if !isOff && match.deviation <= max(60, fix.accuracy * 1.5) {
            progress = match.offset
            hasFix = true
        }

        let index = Self.nextManeuver(route, after: progress)
        let toNext = max(0, route.offset(of: index) - progress)
        let position = route.position(at: progress)
        let remaining = max(0, route.distance - progress)
        state = NavState(snapped: position.point, bearing: position.bearing, progress: progress, remaining: remaining,
                         remainingTime: remainingTime(), next: route.maneuvers[index], distanceToNext: toNext,
                         then: chained(after: index), currentStreet: currentStreet(), deviation: match.deviation, isOffRoute: isOff)

        if isOff {
            if !reportedOff {
                reportedOff = true
                events.append(.offRoute)
            }
            return events
        }
        reportedOff = false
        guard hasFix else { return events }

        let straightToEnd = Geo.distance(fix.point, route.points[route.points.count - 1])
        if remaining < 20 || (remaining < 60 && straightToEnd < max(20, min(35, fix.accuracy))) {
            hasArrived = true
            events.append(.arrived)
            return events
        }

        if let a = announcement(index: index, distance: toNext) { events.append(.announce(a)) }
        return events
    }

    // MARK: - Bám tuyến

    private struct Match {
        var offset: Double
        var deviation: Double
        var bearing: Double
    }

    private func locate(_ fix: Fix, dt: Double) -> Match {
        // Chỉ tìm quanh chỗ đang đi, để không nhảy sang đoạn khác của tuyến khi đường vòng lại hoặc song song
        let ahead = max(150, speed * min(dt, 60) * 2.5 + 100)
        let window = hasFix ? (progress - 60)...(progress + ahead) : 0...max(300, ahead)
        let near = project(fix, in: window)
        if near.deviation <= max(40, fix.accuracy) { return near }
        // Mất sóng lâu (hầm, app bị tạm dừng) thì tìm trên cả tuyến, nhưng chỉ nhận khi khớp hẳn và nằm phía trước
        if dt > 15 || !hasFix {
            let whole = project(fix, in: (hasFix ? progress - 60 : 0)...route.distance)
            if whole.deviation <= max(25, fix.accuracy) { return whole }
        }
        return near
    }

    private func project(_ fix: Fix, in window: ClosedRange<Double>) -> Match {
        var best = Match(offset: progress, deviation: .infinity, bearing: 0)
        var bestCost = Double.infinity
        let moving = (fix.speed ?? 0) > 2
        for i in 1..<route.points.count {
            let start = route.cumulative[i - 1], end = route.cumulative[i]
            if end < window.lowerBound { continue }
            if start > window.upperBound { break }
            let length = end - start
            guard length > 0 else { continue }
            let a = Geo.local(route.points[i - 1], origin: fix.point), b = Geo.local(route.points[i], origin: fix.point)
            let dx = b.x - a.x, dy = b.y - a.y
            let t = min(1, max(0, -(a.x * dx + a.y * dy) / max(1e-9, dx * dx + dy * dy)))
            let x = a.x + dx * t, y = a.y + dy * t
            let distance = (x * x + y * y).squareRoot()
            let bearing = Geo.bearing(route.points[i - 1], route.points[i])
            var cost = distance
            // Đang chạy mà ngược chiều đoạn này thì nhiều khả năng là đoạn khác nằm sát bên
            if moving, let course = fix.course, Geo.angleBetween(course, bearing) > 100 { cost += 25 }
            if cost < bestCost {
                bestCost = cost
                best = Match(offset: start + length * t, deviation: distance, bearing: bearing)
            }
        }
        return best
    }

    private func checkOffRoute(_ fix: Fix, match: Match) -> Bool {
        // GPS trong phố hay lệch 10–30 m, nên phải lệch rõ và liên tục mới tính là đi sai
        let limit = max(35, min(80, fix.accuracy * 1.5))
        let tooFar = match.deviation > limit
        let wrongWay: Bool = {
            guard let course = fix.course, (fix.speed ?? 0) > 3, match.deviation <= limit else { return false }
            return Geo.angleBetween(course, match.bearing) > 135
        }()
        guard tooFar || wrongWay else {
            offSince = nil
            offCount = 0
            return false
        }
        offCount += 1
        if offSince == nil { offSince = fix.time }
        let lasted = fix.time.timeIntervalSince(offSince ?? fix.time)
        if wrongWay && !tooFar { return offCount >= 6 && lasted >= 8 }
        return (offCount >= 3 && lasted >= 4) || (offCount >= 2 && match.deviation > limit * 3)
    }

    // MARK: - Chỗ rẽ

    static func nextManeuver(_ route: Route, after progress: Double) -> Int {
        let last = route.maneuvers.count - 1
        for i in route.maneuvers.indices where i < last {
            // Giữ chỗ rẽ trên màn hình thêm vài mét sau khi qua, vì GPS thường báo trễ
            if route.maneuvers[i].kind.isActionable && route.offset(of: i) > progress - 8 { return i }
        }
        return last
    }

    private func chained(after index: Int) -> Maneuver? {
        guard index < route.maneuvers.count - 1 else { return nil }
        for i in (index + 1)..<route.maneuvers.count where route.maneuvers[i].kind.isActionable {
            return route.offset(of: i) - route.offset(of: index) <= Self.chainDistance ? route.maneuvers[i] : nil
        }
        return nil
    }

    private func currentStreet() -> String {
        var name = ""
        for i in route.maneuvers.indices where route.maneuvers[i].kind != .arrive {
            if route.offset(of: i) > progress + 1 { break }
            name = route.maneuvers[i].street
        }
        return name
    }

    private func remainingTime() -> Double {
        let total = route.maneuvers.reduce(0) { $0 + $1.duration }
        guard total > 0 else { return route.duration * (1 - progress / route.distance) }
        var seconds = 0.0
        for i in route.maneuvers.indices {
            let start = route.offset(of: i)
            let end = i + 1 < route.maneuvers.count ? route.offset(of: i + 1) : route.distance
            if start >= progress {
                seconds += route.maneuvers[i].duration
            } else if end > progress, end > start {
                seconds += route.maneuvers[i].duration * (end - progress) / (end - start)
            }
        }
        return route.duration > 0 ? seconds * route.duration / total : seconds
    }

    /// Khoảng cách báo theo tốc độ: chạy nhanh thì báo sớm hơn.
    var thresholds: (far: Double, near: Double, now: Double) {
        let fast = speed > 14
        return (fast ? 500 : 300, fast ? 200 : 100, min(60, max(25, speed * 3.5)))
    }

    private func announcement(index: Int, distance: Double) -> Announcement? {
        let limits = thresholds
        var stage: Stage
        if distance <= limits.now { stage = .now }
        else if distance <= limits.near { stage = .near }
        else if distance <= limits.far { stage = .far }
        else { stage = .upcoming }
        // Sắp tới mốc sau thì gộp luôn, khỏi rung hai lần liền nhau
        if stage == .near && distance < limits.now * 1.5 { stage = .now }
        if stage == .far && distance < limits.near * 1.4 { stage = .near }
        if let done = announced[index], done >= stage { return nil }
        announced[index] = stage
        return Announcement(stage: stage, maneuver: route.maneuvers[index], distance: distance, then: chained(after: index))
    }
}

extension String {
    var lowercasedFirst: String { isEmpty ? self : prefix(1).lowercased() + dropFirst() }
}
