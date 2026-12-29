import Foundation

/// Lỗi để hiện thẳng cho người dùng.
struct ServiceError: LocalizedError, Equatable {
    enum Kind { case badKey, quota, noRoute, network, badReply }
    var kind: Kind
    var message: String
    var errorDescription: String? { message }
}

struct Place: Codable, Equatable, Hashable, Identifiable {
    var name: String
    var address: String
    var point: GeoPoint
    var id: String { "\(name)|\(point.lat)|\(point.lon)" }
}

struct Suggestion: Equatable, Identifiable {
    var id: String
    var name: String
    var address: String
    /// VIETMAP trả gợi ý không kèm toạ độ, phải hỏi thêm bằng `refId`
    var refId: String?
    var point: GeoPoint?
}

// MARK: - VIETMAP

enum Vietmap {
    static let base = "https://maps.vietmap.vn/api"

    static func autocompleteURL(_ text: String, near: GeoPoint?, key: String) -> URL? {
        var items = [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "text", value: text)]
        if let near { items.append(URLQueryItem(name: "focus", value: "\(near.lat),\(near.lon)")) }
        return url("autocomplete/v4", items)
    }

    static func placeURL(_ refId: String, key: String) -> URL? {
        url("place/v4", [URLQueryItem(name: "apikey", value: key), URLQueryItem(name: "refid", value: refId)])
    }

    static func routeURL(from: GeoPoint, to: GeoPoint, heading: Double?, key: String) -> URL? {
        var items = [URLQueryItem(name: "apikey", value: key),
                     URLQueryItem(name: "point", value: "\(from.lat),\(from.lon)"),
                     URLQueryItem(name: "point", value: "\(to.lat),\(to.lon)"),
                     URLQueryItem(name: "vehicle", value: "motorcycle"),
                     URLQueryItem(name: "points_encoded", value: "true")]
        if let heading { items.append(URLQueryItem(name: "heading", value: "\(Int(Geo.normalize(heading)))")) }
        return url("route/v4", items)
    }

    private static func url(_ path: String, _ items: [URLQueryItem]) -> URL? {
        var parts = URLComponents(string: "\(base)/\(path)")
        parts?.queryItems = items
        return parts?.urlEscapingPlus
    }

    private struct AutocompleteItem: Decodable {
        var ref_id: String?
        var name: String?
        var address: String?
        var display: String?
    }

    static func parseAutocomplete(_ data: Data) throws -> [Suggestion] {
        guard let items = try? JSONDecoder().decode([AutocompleteItem].self, from: data) else { throw failure(data) }
        return items.compactMap { item in
            guard let ref = item.ref_id, !ref.isEmpty else { return nil }
            let display = item.display ?? ""
            let name = [item.name, item.address, display].compactMap { $0 }.first { !$0.isEmpty } ?? ""
            guard !name.isEmpty else { return nil }
            return Suggestion(id: ref, name: name, address: display == name ? "" : display, refId: ref, point: nil)
        }
    }

    private struct PlaceReply: Decodable {
        var display: String?
        var name: String?
        var address: String?
        var lat: Double?
        var lng: Double?
    }

    static func parsePlace(_ data: Data) throws -> Place {
        guard let reply = try? JSONDecoder().decode(PlaceReply.self, from: data), let lat = reply.lat, let lng = reply.lng else {
            throw failure(data)
        }
        let display = reply.display ?? ""
        let name = [reply.name, reply.address, display].compactMap { $0 }.first { !$0.isEmpty } ?? "Điểm đến"
        return Place(name: name, address: display == name ? "" : display, point: GeoPoint(lat: lat, lon: lng))
    }

    private struct RouteReply: Decodable {
        struct Path: Decodable {
            var distance: Double?
            var time: Double?
            var points: String?
            var instructions: [Instruction]?
        }
        struct Instruction: Decodable {
            var sign: Int?
            var interval: [Int]?
            var street_name: String?
            var time: Double?
            var exit_number: Int?
        }
        var code: String?
        var paths: [Path]?
    }

    static func parseRoute(_ data: Data) throws -> Route {
        guard let reply = try? JSONDecoder().decode(RouteReply.self, from: data) else { throw failure(data) }
        if let code = reply.code, code != "OK" { throw failure(data) }
        guard let path = reply.paths?.first, let encoded = path.points else {
            throw ServiceError(kind: .noRoute, message: "VIETMAP không tìm được đường đi cho xe máy")
        }
        let maneuvers = (path.instructions ?? []).enumerated().compactMap { index, item -> Maneuver? in
            guard let start = item.interval?.first else { return nil }
            return Maneuver(kind: kind(sign: item.sign ?? 0, first: index == 0), street: item.street_name ?? "",
                            pointIndex: start, exit: item.exit_number, duration: (item.time ?? 0) / 1000)
        }
        guard let route = Route(points: Polyline.decode(encoded), maneuvers: maneuvers,
                                duration: (path.time ?? 0) / 1000, source: "VIETMAP") else {
            throw ServiceError(kind: .noRoute, message: "Điểm đến quá gần hoặc không có đường đi")
        }
        return route
    }

    /// Mã rẽ theo quy ước GraphHopper mà VIETMAP dùng.
    static func kind(sign: Int, first: Bool) -> TurnKind {
        switch sign {
        case -98, -8, 8: return .uTurn
        case -7: return .keepLeft
        case -3: return .sharpLeft
        case -2: return .left
        case -1: return .slightLeft
        case 1: return .slightRight
        case 2: return .right
        case 3: return .sharpRight
        case 4: return .arrive
        case 6: return .roundabout
        case 7: return .keepRight
        default: return first ? .depart : .straight
        }
    }

    /// Đổi mã HTTP và nội dung lỗi thành lời dễ hiểu.
    static func failure(_ data: Data, status: Int? = nil) -> ServiceError {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = object?["code"] as? String ?? ""
        if status == 401 || status == 403 || status == 423 {
            return ServiceError(kind: .badKey, message: "VIETMAP không nhận Services key. Kiểm tra lại trong Cài đặt")
        }
        if status == 429 || status == 402 || code == "OVER_DAILY_LIMIT" {
            return ServiceError(kind: .quota, message: "Đã hết lượt VIETMAP")
        }
        if code == "ZERO_RESULTS" { return ServiceError(kind: .noRoute, message: "VIETMAP không tìm được đường đi cho xe máy") }
        let detail = (object?["messages"] as? String) ?? (object?["messages"] as? [String])?.first ?? (object?["message"] as? String) ?? (code.isEmpty ? nil : code)
        return ServiceError(kind: .badReply, message: "VIETMAP báo lỗi" + (status.map { " \($0)" } ?? "") + (detail.map { ": \($0)" } ?? ""))
    }
}

// MARK: - OpenStreetMap (Photon tìm địa điểm, Valhalla tìm đường)

enum OpenMap {
    static func searchURL(_ text: String, near: GeoPoint?) -> URL? {
        var parts = URLComponents(string: "https://photon.komoot.io/api/")
        // Khung tìm kiếm phần đất liền và ven bờ, để không ra kết quả ở xa
        var items = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "limit", value: "10"),
                     // Tên gốc tiếng Việt, không theo ngôn ngữ của máy
                     URLQueryItem(name: "lang", value: "default"),
                     URLQueryItem(name: "bbox", value: "102.0,8.0,110.0,23.5")]
        if let near {
            items.append(URLQueryItem(name: "lat", value: "\(near.lat)"))
            items.append(URLQueryItem(name: "lon", value: "\(near.lon)"))
        }
        parts?.queryItems = items
        return parts?.urlEscapingPlus
    }

    private struct SearchReply: Decodable {
        struct Feature: Decodable {
            struct Geometry: Decodable { var coordinates: [Double] }
            struct Properties: Decodable {
                var osm_id: Int?
                var name: String?
                var housenumber: String?
                var street: String?
                var locality: String?
                var district: String?
                var city: String?
                var county: String?
                var state: String?
            }
            var geometry: Geometry
            var properties: Properties
        }
        var features: [Feature]
    }

    static func parseSearch(_ data: Data) throws -> [Suggestion] {
        guard let reply = try? JSONDecoder().decode(SearchReply.self, from: data) else {
            throw ServiceError(kind: .badReply, message: "Máy chủ tìm kiếm OpenStreetMap đang lỗi")
        }
        var seen = Set<String>()
        return reply.features.compactMap { feature in
            guard feature.geometry.coordinates.count >= 2 else { return nil }
            let p = feature.properties
            let street = [p.housenumber, p.street].compactMap { $0 }.joined(separator: " ")
            let name = p.name ?? street
            guard !name.isEmpty else { return nil }
            var parts: [String] = []
            for part in [street, p.locality, p.district, p.city, p.county, p.state] {
                if let part, !part.isEmpty, part != name, !parts.contains(part) { parts.append(part) }
            }
            let address = parts.joined(separator: ", ")
            // Một con đường dài thường bị trả về thành nhiều khúc trùng tên
            guard seen.insert(name + "|" + address).inserted else { return nil }
            let point = GeoPoint(lat: feature.geometry.coordinates[1], lon: feature.geometry.coordinates[0])
            return Suggestion(id: "osm\(p.osm_id ?? seen.count)-\(point.lat)", name: name, address: address, refId: nil, point: point)
        }
    }

    static let routeEndpoint = "https://valhalla1.openstreetmap.de/route"

    static func routeBody(from: GeoPoint, to: GeoPoint, heading: Double?, costing: String = "motor_scooter") -> Data {
        var start: [String: Any] = ["lat": from.lat, "lon": from.lon]
        if let heading {
            start["heading"] = Int(Geo.normalize(heading))
            start["heading_tolerance"] = 60
        }
        // motor_scooter: tránh cao tốc cấm xe máy
        let body: [String: Any] = [
            "locations": [start, ["lat": to.lat, "lon": to.lon]],
            "costing": costing,
            "costing_options": [costing: ["top_speed": 60]],
            "units": "kilometers",
            "directions_type": "maneuvers",
        ]
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    private struct RouteReply: Decodable {
        struct Trip: Decodable {
            struct Leg: Decodable {
                var shape: String
                var maneuvers: [Step]
            }
            struct Summary: Decodable { var time: Double? }
            var legs: [Leg]
            var summary: Summary?
        }
        struct Step: Decodable {
            var type: Int
            var street_names: [String]?
            var begin_street_names: [String]?
            var begin_shape_index: Int
            var time: Double?
            var roundabout_exit_count: Int?
        }
        var trip: Trip?
        var error_code: Int?
        var error: String?
    }

    static func parseRoute(_ data: Data) throws -> Route {
        guard let reply = try? JSONDecoder().decode(RouteReply.self, from: data) else {
            throw ServiceError(kind: .badReply, message: "Máy chủ tìm đường OpenStreetMap đang lỗi")
        }
        guard let trip = reply.trip, let leg = trip.legs.first else {
            // 170, 171, 442: không nối được hai điểm
            if let code = reply.error_code, [154, 170, 171, 442].contains(code) {
                throw ServiceError(kind: .noRoute, message: "OpenStreetMap không tìm được đường đi cho xe máy")
            }
            throw ServiceError(kind: .badReply, message: "Tìm đường lỗi: \(reply.error ?? "không rõ")")
        }
        var maneuvers: [Maneuver] = []
        for step in leg.maneuvers {
            let street = (step.begin_street_names ?? step.street_names)?.first ?? ""
            // 27: ra khỏi vòng xuyến. Gộp vào lúc vào vòng xuyến, chỉ lấy tên đường sẽ ra
            if step.type == 27, let last = maneuvers.indices.last, maneuvers[last].kind == .roundabout {
                maneuvers[last].street = street
                maneuvers.append(Maneuver(kind: .straight, street: street, pointIndex: step.begin_shape_index, exit: nil, duration: step.time ?? 0))
                continue
            }
            maneuvers.append(Maneuver(kind: kind(step.type), street: street, pointIndex: step.begin_shape_index,
                                      exit: step.roundabout_exit_count, duration: step.time ?? 0))
        }
        guard let route = Route(points: Polyline.decode(leg.shape, precision: 6), maneuvers: maneuvers,
                                duration: trip.summary?.time ?? 0, source: "OpenStreetMap") else {
            throw ServiceError(kind: .noRoute, message: "Điểm đến quá gần hoặc không có đường đi")
        }
        return route
    }

    static func kind(_ type: Int) -> TurnKind {
        switch type {
        case 1, 2, 3: return .depart
        case 4, 5, 6: return .arrive
        case 9: return .slightRight
        case 10: return .right
        case 11: return .sharpRight
        case 12, 13: return .uTurn
        case 14: return .sharpLeft
        case 15: return .left
        case 16: return .slightLeft
        case 18, 20, 23, 37: return .keepRight
        case 19, 21, 24, 38: return .keepLeft
        case 26: return .roundabout
        case 28: return .ferry
        default: return .straight
        }
    }
}

extension URLComponents {
    /// URLComponents để nguyên dấu "+", còn máy chủ hiểu "+" là dấu cách.
    var urlEscapingPlus: URL? {
        var copy = self
        copy.percentEncodedQuery = percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return copy.url
    }
}
