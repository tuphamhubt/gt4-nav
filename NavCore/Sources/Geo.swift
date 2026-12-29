import Foundation

struct GeoPoint: Codable, Equatable, Hashable {
    var lat: Double
    var lon: Double

    var isValid: Bool { (-90...90).contains(lat) && (-180...180).contains(lon) && !(lat == 0 && lon == 0) }
}

enum Geo {
    static let earthRadius = 6_371_008.8

    static func distance(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let dLat = (b.lat - a.lat) * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(a.lat * .pi / 180) * cos(b.lat * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadius * asin(min(1, h.squareRoot()))
    }

    /// Hướng từ a đến b, 0..<360, 0 là hướng bắc.
    static func bearing(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let la = a.lat * .pi / 180, lb = b.lat * .pi / 180, dLon = (b.lon - a.lon) * .pi / 180
        let y = sin(dLon) * cos(lb)
        let x = cos(la) * sin(lb) - sin(la) * cos(lb) * cos(dLon)
        return normalize(atan2(y, x) * 180 / .pi)
    }

    static func normalize(_ degrees: Double) -> Double {
        let d = degrees.truncatingRemainder(dividingBy: 360)
        return d < 0 ? d + 360 : d
    }

    /// Góc lệch nhỏ nhất giữa hai hướng, 0...180.
    static func angleBetween(_ a: Double, _ b: Double) -> Double {
        let d = abs(normalize(a) - normalize(b))
        return min(d, 360 - d)
    }

    /// Toạ độ mét quanh `origin` (x sang đông, y lên bắc). Đủ chính xác cho vài chục km.
    static func local(_ p: GeoPoint, origin: GeoPoint) -> (x: Double, y: Double) {
        let k = Double.pi / 180 * earthRadius
        return ((p.lon - origin.lon) * k * cos(origin.lat * .pi / 180), (p.lat - origin.lat) * k)
    }

    static func interpolate(_ a: GeoPoint, _ b: GeoPoint, _ t: Double) -> GeoPoint {
        GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }
}

enum Polyline {
    /// Giải mã chuỗi polyline của Google. VIETMAP dùng 5 chữ số thập phân, Valhalla dùng 6.
    static func decode(_ text: String, precision: Int = 5) -> [GeoPoint] {
        let factor = pow(10.0, Double(precision))
        var points: [GeoPoint] = []
        var lat = 0, lon = 0
        let bytes = Array(text.utf8)
        var i = 0

        func next() -> Int? {
            var result = 0, shift = 0
            while i < bytes.count {
                let b = Int(bytes[i]) - 63
                i += 1
                guard b >= 0, shift < 60 else { return nil }
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20 { return result & 1 != 0 ? ~(result >> 1) : result >> 1 }
            }
            return nil
        }

        while i < bytes.count {
            guard let dLat = next(), let dLon = next() else { break }
            lat += dLat
            lon += dLon
            points.append(GeoPoint(lat: Double(lat) / factor, lon: Double(lon) / factor))
        }
        return points
    }

    static func encode(_ points: [GeoPoint], precision: Int = 5) -> String {
        let factor = pow(10.0, Double(precision))
        var out: [UInt8] = []
        func put(_ value: Int) {
            var v = value < 0 ? ~(value << 1) : value << 1
            while v >= 0x20 {
                out.append(UInt8((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            }
            out.append(UInt8(v + 63))
        }
        var lastLat = 0, lastLon = 0
        for p in points {
            let lat = Int((p.lat * factor).rounded()), lon = Int((p.lon * factor).rounded())
            put(lat - lastLat)
            put(lon - lastLon)
            lastLat = lat
            lastLon = lon
        }
        return String(decoding: out, as: UTF8.self)
    }
}
