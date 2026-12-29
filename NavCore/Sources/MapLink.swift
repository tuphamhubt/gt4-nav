import Foundation

/// Đọc toạ độ hoặc tên địa điểm từ link Google Maps / Apple Maps hay cặp số "10.77, 106.69".
enum MapLink {
    enum Result: Equatable {
        case point(GeoPoint, name: String?)
        /// Link rút gọn, phải mở ra mới biết
        case short(URL)
        /// Link chỉ có địa chỉ dạng chữ
        case query(String)
    }

    static func parse(_ text: String) -> Result? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = coordinates(trimmed) { return .point(p, name: nil) }
        guard let url = firstURL(trimmed), let host = url.host?.lowercased() else { return nil }
        if host == "maps.app.goo.gl" || host == "goo.gl" || host == "g.co" { return .short(url) }
        guard host.contains("google.") || host.contains("maps.apple.com") else { return nil }
        return parseLong(url.absoluteString)
    }

    /// Link đầy đủ sau khi đã mở link rút gọn.
    static func parseLong(_ link: String) -> Result? {
        let decoded = link.removingPercentEncoding ?? link
        let name = placeName(decoded)
        // !3d..!4d.. là vị trí của chính địa điểm; @lat,lon chỉ là tâm bản đồ đang xem nên xếp sau
        if let p = match(#"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#, decoded) { return .point(p, name: name) }
        var queryText: String?
        if let items = URLComponents(string: link)?.queryItems {
            for key in ["q", "query", "daddr", "destination", "ll", "center"] {
                guard let value = items.first(where: { $0.name == key })?.value?.replacingOccurrences(of: "+", with: " "), !value.isEmpty else { continue }
                let bare = value.hasPrefix("loc:") ? String(value.dropFirst(4)) : value
                if let p = coordinates(bare) { return .point(p, name: name) }
                if queryText == nil, key != "ll", key != "center" { queryText = value }
            }
        }
        if let p = match(#"/(?:search|dir/[^/]*|place)/(-?\d+\.\d+),[+ ]*(-?\d+\.\d+)"#, decoded) { return .point(p, name: nil) }
        if let queryText { return .query(queryText) }
        if let p = match(#"@(-?\d+\.\d+),(-?\d+\.\d+)"#, decoded) { return .point(p, name: name) }
        if let name { return .query(name) }
        return nil
    }

    /// Trang Google Maps không để toạ độ trong link thì tìm trong nội dung trang.
    static func parsePage(_ html: String) -> GeoPoint? {
        let text = html.replacingOccurrences(of: "%2C", with: ",").replacingOccurrences(of: "\\u003d", with: "=")
        return match(#"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)"#, text)
            ?? match(#"[?&;]center=(-?\d+\.\d+),(-?\d+\.\d+)"#, text)
            ?? match(#"/@(-?\d+\.\d+),(-?\d+\.\d+)"#, text)
    }

    static func coordinates(_ text: String) -> GeoPoint? {
        match(#"^\(?\s*(-?\d{1,2}\.\d+)\s*[,; ]\s*(-?\d{1,3}\.\d+)\s*\)?$"#, text)
    }

    static func firstURL(_ text: String) -> URL? {
        guard let range = text.range(of: #"https?://\S+"#, options: .regularExpression) else { return nil }
        let link = String(text[range])
        return URL(string: link) ?? link.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed).flatMap(URL.init(string:))
    }

    private static func placeName(_ decoded: String) -> String? {
        guard let range = decoded.range(of: #"/place/[^/@?]+"#, options: .regularExpression) else { return nil }
        let name = decoded[range].dropFirst("/place/".count).replacingOccurrences(of: "+", with: " ")
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty || coordinates(name) != nil || name.contains("°") ? nil : name
    }

    private static func match(_ pattern: String, _ text: String) -> GeoPoint? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), m.numberOfRanges >= 3,
              let a = Range(m.range(at: 1), in: text), let b = Range(m.range(at: 2), in: text),
              let lat = Double(text[a]), let lon = Double(text[b]) else { return nil }
        let p = GeoPoint(lat: lat, lon: lon)
        return p.isValid ? p : nil
    }
}
