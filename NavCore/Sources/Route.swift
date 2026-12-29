import Foundation

enum TurnKind: String, Codable, CaseIterable {
    case depart, straight
    case slightLeft, left, sharpLeft, keepLeft
    case slightRight, right, sharpRight, keepRight
    case uTurn, roundabout, ferry, arrive

    /// Lời chỉ dẫn, viết hoa chữ đầu.
    var phrase: String {
        switch self {
        case .depart: return "Bắt đầu đi"
        case .straight: return "Đi thẳng"
        case .slightLeft: return "Chếch trái"
        case .left: return "Rẽ trái"
        case .sharpLeft: return "Rẽ gắt trái"
        case .keepLeft: return "Đi bên trái"
        case .slightRight: return "Chếch phải"
        case .right: return "Rẽ phải"
        case .sharpRight: return "Rẽ gắt phải"
        case .keepRight: return "Đi bên phải"
        case .uTurn: return "Quay đầu"
        case .roundabout: return "Vào vòng xuyến"
        case .ferry: return "Đi phà"
        case .arrive: return "Đến nơi"
        }
    }

    /// Ký hiệu trong thông báo gửi sang đồng hồ.
    var emoji: String {
        switch self {
        case .depart, .straight: return "⬆️"
        case .slightLeft, .keepLeft: return "↖️"
        case .left: return "⬅️"
        case .sharpLeft: return "↙️"
        case .slightRight, .keepRight: return "↗️"
        case .right: return "➡️"
        case .sharpRight: return "↘️"
        case .uTurn: return "↩️"
        case .roundabout: return "🔄"
        case .ferry: return "⛴"
        case .arrive: return "🏁"
        }
    }

    /// Số gửi cho app trên đồng hồ (giữ nguyên thứ tự, đồng hồ dựa vào đây để chọn hình mũi tên).
    var watchCode: Int {
        switch self {
        case .depart, .straight: return 0
        case .slightLeft: return 1
        case .left: return 2
        case .sharpLeft: return 3
        case .slightRight: return 4
        case .right: return 5
        case .sharpRight: return 6
        case .uTurn: return 7
        case .roundabout: return 8
        case .keepLeft: return 9
        case .keepRight: return 10
        case .ferry: return 11
        case .arrive: return 12
        }
    }

    /// Có đáng báo trước không. "Đi thẳng" qua ngã tư thì không.
    var isActionable: Bool { self != .depart && self != .straight }
}

struct Maneuver: Equatable {
    var kind: TurnKind
    /// Đường sẽ đi vào sau khi rẽ. Có thể rỗng.
    var street: String
    /// Vị trí trong `Route.points`.
    var pointIndex: Int
    /// Lối ra thứ mấy của vòng xuyến.
    var exit: Int?
    /// Giây đi từ đây đến chỗ rẽ kế tiếp.
    var duration: Double

    /// "Rẽ phải vào Nguyễn Trãi"
    var instruction: String {
        var text = kind.phrase
        if kind == .roundabout, let exit { text += ", ra lối thứ \(exit)" }
        if !street.isEmpty {
            switch kind {
            case .arrive: break
            case .depart, .straight, .keepLeft, .keepRight: text += " theo \(street)"
            case .roundabout: text += " vào \(street)"
            default: text += " vào \(street)"
            }
        }
        return text
    }
}

struct Route: Equatable {
    var points: [GeoPoint]
    var maneuvers: [Maneuver]
    /// Mét
    var distance: Double
    /// Giây
    var duration: Double
    var source: String

    /// Quãng đường từ đầu tuyến đến từng điểm.
    private(set) var cumulative: [Double]

    init?(points: [GeoPoint], maneuvers: [Maneuver], distance: Double? = nil, duration: Double, source: String) {
        guard points.count >= 2 else { return nil }
        self.points = points
        self.source = source
        self.duration = max(0, duration)
        var sum = 0.0
        var all = [0.0]
        all.reserveCapacity(points.count)
        for i in 1..<points.count {
            sum += Geo.distance(points[i - 1], points[i])
            all.append(sum)
        }
        guard sum > 0 else { return nil }
        cumulative = all
        // Quãng đường tính theo hình tuyến để khớp với phần đếm ngược; số của máy chủ chỉ lệch vài mét
        self.distance = sum
        var list = maneuvers
            .map { m in var m = m; m.pointIndex = min(max(0, m.pointIndex), points.count - 1); return m }
            .sorted { $0.pointIndex < $1.pointIndex }
        if list.last?.kind != .arrive {
            list.append(Maneuver(kind: .arrive, street: "", pointIndex: points.count - 1, exit: nil, duration: 0))
        }
        self.maneuvers = list
    }

    func offset(of maneuver: Int) -> Double { cumulative[maneuvers[maneuver].pointIndex] }

    /// Điểm và hướng đi tại một quãng đường tính từ đầu tuyến.
    func position(at offset: Double) -> (point: GeoPoint, bearing: Double) {
        let d = min(max(0, offset), distance)
        var low = 0, high = cumulative.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if cumulative[mid] <= d { low = mid } else { high = mid }
        }
        let length = cumulative[high] - cumulative[low]
        let t = length > 0 ? (d - cumulative[low]) / length : 0
        return (Geo.interpolate(points[low], points[high], t), Geo.bearing(points[low], points[high]))
    }

    /// Phần tuyến còn lại tính từ `offset`.
    func remainingPoints(from offset: Double) -> [GeoPoint] {
        let start = position(at: offset).point
        let rest = zip(points, cumulative).filter { $0.1 > offset + 0.5 }.map(\.0)
        return [start] + (rest.isEmpty ? [points[points.count - 1]] : rest)
    }
}
