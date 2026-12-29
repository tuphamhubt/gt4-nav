import Foundation
import SwiftUI

enum RouteService: String, CaseIterable, Identifiable {
    case vietmap, openMap
    var id: String { rawValue }
    var title: String { self == .vietmap ? "VIETMAP" : "OpenStreetMap" }
}

enum MapLook: String, CaseIterable, Identifiable {
    case openMap, vietmap
    var id: String { rawValue }
    var title: String { self == .vietmap ? "VIETMAP" : "OpenStreetMap" }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private static let servicesKeyName = "vietmapServicesKey"
    private static let tilemapKeyName = "vietmapTilemapKey"
    private let defaults = UserDefaults.standard

    // Hai key nằm trong Keychain của máy, không lưu trong mã nguồn
    @Published var servicesKey: String { didSet { store(servicesKey, Self.servicesKeyName) } }
    @Published var tilemapKey: String { didSet { store(tilemapKey, Self.tilemapKeyName) } }
    @Published var routeService: RouteService { didSet { defaults.set(routeService.rawValue, forKey: "routeService") } }
    @Published var mapLook: MapLook { didSet { defaults.set(mapLook.rawValue, forKey: "mapLook") } }
    @Published var announcesUpcoming: Bool { didSet { defaults.set(announcesUpcoming, forKey: "announcesUpcoming") } }
    @Published var usesSymbols: Bool { didSet { defaults.set(usesSymbols, forKey: "usesSymbols") } }
    @Published var keepsScreenOn: Bool { didSet { defaults.set(keepsScreenOn, forKey: "keepsScreenOn") } }

    private init() {
        servicesKey = CredentialStore.shared.string(Self.servicesKeyName) ?? ""
        tilemapKey = CredentialStore.shared.string(Self.tilemapKeyName) ?? ""
        routeService = defaults.string(forKey: "routeService").flatMap(RouteService.init) ?? .vietmap
        mapLook = defaults.string(forKey: "mapLook").flatMap(MapLook.init) ?? .openMap
        announcesUpcoming = defaults.object(forKey: "announcesUpcoming") as? Bool ?? true
        usesSymbols = defaults.object(forKey: "usesSymbols") as? Bool ?? true
        keepsScreenOn = defaults.object(forKey: "keepsScreenOn") as? Bool ?? true
    }

    private func store(_ value: String, _ name: String) {
        CredentialStore.shared.set(value.trimmingCharacters(in: .whitespacesAndNewlines), for: name)
    }

    var usesVietmap: Bool { routeService == .vietmap && !trimmed(servicesKey).isEmpty }
    var servicesKeyTrimmed: String { trimmed(servicesKey) }
    var tilemapKeyTrimmed: String { trimmed(tilemapKey) }

    private func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// Những nơi vừa đi, để chọn lại nhanh.
@MainActor
final class RecentPlaces: ObservableObject {
    static let shared = RecentPlaces()
    @Published private(set) var places: [Place]

    private init() {
        places = UserDefaults.standard.data(forKey: "recentPlaces").flatMap { try? JSONDecoder().decode([Place].self, from: $0) } ?? []
    }

    func add(_ place: Place) {
        places.removeAll { $0.id == place.id }
        places.insert(place, at: 0)
        places = Array(places.prefix(12))
        save()
    }

    func remove(_ place: Place) {
        places.removeAll { $0.id == place.id }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(places), forKey: "recentPlaces")
    }
}
