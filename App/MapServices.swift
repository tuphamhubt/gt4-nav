import CoreLocation
import Foundation

/// Tìm địa điểm và tìm đường. VIETMAP là chính; hết lượt, sai key hay lỗi thì tự chuyển sang OpenStreetMap.
@MainActor
final class MapServices {
    static let shared = MapServices()

    private let settings = AppSettings.shared
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["User-Agent": "gt4-nav/1.0 (personal use; github.com/tuphamhubt/gt4-nav)", "X-Client-Id": "gt4-nav"]
        return URLSession(configuration: config)
    }()

    // MARK: - Tìm địa điểm

    func search(_ text: String, near: GeoPoint?) async throws -> (list: [Suggestion], notice: String?) {
        var notice: String?
        if settings.usesVietmap, let url = Vietmap.autocompleteURL(text, near: near, key: settings.servicesKeyTrimmed) {
            do {
                return (try Vietmap.parseAutocomplete(try await vietmapData(url)), nil)
            } catch let error as ServiceError where error.kind != .network {
                notice = error.message + ". Đang dùng OpenStreetMap"
            }
        }
        guard let url = OpenMap.searchURL(text, near: near) else { return ([], notice) }
        let (data, _) = try await load(URLRequest(url: url))
        return (try OpenMap.parseSearch(data), notice)
    }

    func resolve(_ suggestion: Suggestion) async throws -> Place {
        if let point = suggestion.point { return Place(name: suggestion.name, address: suggestion.address, point: point) }
        guard let ref = suggestion.refId, let url = Vietmap.placeURL(ref, key: settings.servicesKeyTrimmed) else {
            throw ServiceError(kind: .badReply, message: "Không lấy được vị trí của địa điểm này")
        }
        var place = try Vietmap.parsePlace(try await vietmapData(url))
        place.name = suggestion.name
        return place
    }

    func checkVietmapKey() async -> String {
        guard !settings.servicesKeyTrimmed.isEmpty else { return "Chưa nhập Services key" }
        guard let url = Vietmap.autocompleteURL("Hồ Gươm", near: nil, key: settings.servicesKeyTrimmed) else { return "Key có ký tự lạ" }
        do {
            let list = try Vietmap.parseAutocomplete(try await vietmapData(url))
            return list.isEmpty ? "Key dùng được, nhưng chưa có kết quả thử" : "✓ Key dùng được"
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Tìm đường

    func route(from: GeoPoint, to: GeoPoint, heading: Double?) async throws -> (route: Route, notice: String?) {
        var notice: String?
        if settings.usesVietmap, let url = Vietmap.routeURL(from: from, to: to, heading: heading, key: settings.servicesKeyTrimmed) {
            do {
                return (try Vietmap.parseRoute(try await vietmapData(url)), nil)
            } catch let error as ServiceError where error.kind != .network {
                notice = error.message + ". Đang dùng OpenStreetMap"
            }
        }
        do {
            return (try await openRoute(from: from, to: to, heading: heading, costing: "motor_scooter"), notice)
        } catch let error as ServiceError where error.kind == .noRoute {
            // Hẻm chỉ cho xe máy đôi khi không mở cho xe tay ga trong dữ liệu OSM
            return (try await openRoute(from: from, to: to, heading: nil, costing: "motorcycle"), notice)
        }
    }

    private func openRoute(from: GeoPoint, to: GeoPoint, heading: Double?, costing: String) async throws -> Route {
        var request = URLRequest(url: URL(string: OpenMap.routeEndpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = OpenMap.routeBody(from: from, to: to, heading: heading, costing: costing)
        let (data, status) = try await load(request)
        if status == 429 { throw ServiceError(kind: .quota, message: "Máy chủ OpenStreetMap đang bận, thử lại sau vài giây") }
        return try OpenMap.parseRoute(data)
    }

    // MARK: - Link Google Maps

    /// Trả về nil nếu đoạn chữ không phải link bản đồ hay toạ độ.
    func place(fromLink text: String, near: GeoPoint?) async throws -> Place? {
        guard let parsed = MapLink.parse(text) else { return nil }
        var result: MapLink.Result? = parsed
        var page: GeoPoint?
        if case .short(let url) = parsed {
            var request = URLRequest(url: url)
            // Giả làm trình duyệt máy tính, nếu không Google trả về trang mở app thay vì link đầy đủ
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                             forHTTPHeaderField: "User-Agent")
            let (data, response) = try await raw(request)
            result = response.url.flatMap { MapLink.parseLong($0.absoluteString) }
            page = MapLink.parsePage(String(decoding: data, as: UTF8.self))
        }
        switch result {
        case .point(let point, let name):
            return Place(name: name ?? "Địa điểm từ link", address: Self.coordinateText(point), point: point)
        case .query(let query):
            if let page { return Place(name: query, address: Self.coordinateText(page), point: page) }
            guard let first = try await search(query, near: near).list.first else {
                throw ServiceError(kind: .badReply, message: "Link này không có toạ độ và không tìm thấy \"\(query)\"")
            }
            return try await resolve(first)
        default:
            if let page { return Place(name: "Địa điểm từ link", address: Self.coordinateText(page), point: page) }
            throw ServiceError(kind: .badReply, message: "Không đọc được vị trí từ link này. Thử sao chép toạ độ trong Google Maps")
        }
    }

    nonisolated static func coordinateText(_ p: GeoPoint) -> String { String(format: "%.5f, %.5f", p.lat, p.lon) }

    /// Tên gần đúng của một điểm bấm trên bản đồ (dịch vụ có sẵn của iPhone, miễn phí).
    func name(of point: GeoPoint) async -> Place {
        let mark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: point.lat, longitude: point.lon),
                                                                  preferredLocale: Locale(identifier: "vi_VN")).first
        let address = [mark?.subLocality, mark?.locality, mark?.administrativeArea].compactMap { $0 }.joined(separator: ", ")
        return Place(name: mark?.name ?? "Điểm đã chọn", address: address.isEmpty ? Self.coordinateText(point) : address, point: point)
    }

    // MARK: - Mạng

    private func vietmapData(_ url: URL) async throws -> Data {
        let (data, status) = try await load(URLRequest(url: url))
        guard (200..<300).contains(status) else { throw Vietmap.failure(data, status: status) }
        return data
    }

    private func load(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await raw(request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func raw(_ request: URLRequest) async throws -> (Data, URLResponse) {
        do {
            return try await session.data(for: request)
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ServiceError(kind: .network, message: "Không có mạng hoặc máy chủ không trả lời")
        }
    }
}
