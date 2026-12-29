import Foundation

enum Format {
    /// Làm tròn để số trên màn hình không nhảy liên tục: 5 m khi gần, 10 m, 50 m khi xa.
    static func roundedMeters(_ meters: Double) -> Int {
        let m = max(0, meters)
        if m < 50 { return Int((m / 5).rounded()) * 5 }
        if m < 300 { return Int((m / 10).rounded()) * 10 }
        return Int((m / 50).rounded()) * 50
    }

    static func distance(_ meters: Double) -> String {
        let m = roundedMeters(meters)
        if m < 1000 { return "\(m) m" }
        let km = meters / 1000
        if km < 10 { return String(format: "%.1f", km).replacingOccurrences(of: ".", with: ",") + " km" }
        return "\(Int(km.rounded())) km"
    }

    static func duration(_ seconds: Double) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        if minutes < 60 { return "\(minutes) phút" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) giờ" : "\(h) giờ \(m) phút"
    }

    static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}
