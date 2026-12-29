import Foundation

/// Gói tin gửi sang app trên GT4. Mỗi gói phải dưới 1 KB và mỗi lần gửi mất khoảng 0,3 giây,
/// nên chỉ gửi khi có gì thay đổi trên màn hình đồng hồ.
enum WatchFrame {
    static let maxBytes = 900

    /// Chỉ dẫn hiện tại.
    static func nav(_ state: NavState, buzz: Int, now: Date = Date(), timeZone: TimeZone = .current) -> [String: Any] {
        var m: [String: Any] = [
            "t": "nav",
            "k": state.next.kind.watchCode,
            "d": state.distanceToNext < 12 ? "Ngay" : Format.distance(state.distanceToNext),
            "p": state.next.kind.phrase,
            "s": short(state.next.street, 32),
            "r": Format.distance(state.remaining),
            "e": Format.clock(now.addingTimeInterval(state.remainingTime), timeZone: timeZone),
            "b": buzz,
        ]
        if let then = state.then { m["n"] = then.kind.watchCode }
        if state.isOffRoute { m["o"] = 1 }
        return m
    }

    /// Nét tuyến phía trước, xoay theo hướng đi: [x0, y0, x1, y1, …] tính bằng mét, y dương là phía trước.
    static func path(route: Route, state: NavState, ahead: Double = 350, maxPoints: Int = 28) -> [String: Any] {
        let origin = state.snapped
        let angle = state.bearing * .pi / 180
        var points: [(Double, Double)] = []
        var travelled = 0.0
        var previous = origin
        for p in route.remainingPoints(from: state.progress) {
            travelled += Geo.distance(previous, p)
            let clipped: GeoPoint
            if travelled > ahead {
                let over = travelled - ahead, length = Geo.distance(previous, p)
                clipped = Geo.interpolate(p, previous, length > 0 ? over / length : 0)
            } else {
                clipped = p
            }
            let l = Geo.local(clipped, origin: origin)
            points.append((l.x * cos(angle) - l.y * sin(angle), l.x * sin(angle) + l.y * cos(angle)))
            previous = p
            if travelled > ahead { break }
        }
        let flat = simplify(points, limit: maxPoints).flatMap { [Int($0.0.rounded()), Int($0.1.rounded())] }
        return ["t": "path", "p": flat]
    }

    static func short(_ text: String, _ limit: Int) -> String {
        text.count <= limit ? text : text.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// Douglas–Peucker, tăng dần sai số cho tới khi đủ ít điểm.
    static func simplify(_ points: [(Double, Double)], limit: Int) -> [(Double, Double)] {
        var tolerance = 2.0
        var result = reduce(points, tolerance)
        while result.count > limit {
            tolerance *= 1.6
            result = reduce(points, tolerance)
        }
        return result
    }

    private static func reduce(_ points: [(Double, Double)], _ tolerance: Double) -> [(Double, Double)] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var worst = 0.0, index = 0
        let dx = last.0 - first.0, dy = last.1 - first.1
        let length = (dx * dx + dy * dy).squareRoot()
        for i in 1..<(points.count - 1) {
            let px = points[i].0 - first.0, py = points[i].1 - first.1
            let d = length > 0 ? abs(px * dy - py * dx) / length : (px * px + py * py).squareRoot()
            if d > worst { worst = d; index = i }
        }
        if worst <= tolerance { return [first, last] }
        return reduce(Array(points[...index]), tolerance).dropLast() + reduce(Array(points[index...]), tolerance)
    }
}
