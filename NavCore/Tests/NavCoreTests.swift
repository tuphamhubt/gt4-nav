import XCTest
@testable import NavCore

/// Tuyến giả quanh trung tâm TP.HCM: lên bắc 600 m, rẽ phải 400 m, rẽ trái 80 m, rẽ phải 500 m, đến nơi.
private func makeRoute() -> Route {
    let k = 1 / 111_195.0
    let origin = GeoPoint(lat: 10.7700, lon: 106.6900)
    func at(_ x: Double, _ y: Double) -> GeoPoint {
        GeoPoint(lat: origin.lat + y * k, lon: origin.lon + x * k / cos(origin.lat * .pi / 180))
    }
    let points = [at(0, 0), at(0, 300), at(0, 600), at(200, 600), at(400, 600), at(400, 680), at(900, 680)]
    return Route(points: points, maneuvers: [
        Maneuver(kind: .depart, street: "Pasteur", pointIndex: 0, exit: nil, duration: 72),
        Maneuver(kind: .right, street: "Lê Lợi", pointIndex: 2, exit: nil, duration: 48),
        Maneuver(kind: .left, street: "Đồng Khởi", pointIndex: 4, exit: nil, duration: 10),
        Maneuver(kind: .right, street: "Nguyễn Du", pointIndex: 5, exit: nil, duration: 60),
        Maneuver(kind: .arrive, street: "", pointIndex: 6, exit: nil, duration: 0),
    ], duration: 190, source: "test")!
}

private struct Noise {
    var seed: UInt64
    mutating func next() -> Double {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Double(seed >> 33) / Double(1 << 31) * 2 - 1
    }
}

final class RouteTests: XCTestCase {
    func testPolylineRoundTrip() {
        // Ví dụ trong tài liệu của Google
        let points = Polyline.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(points, [GeoPoint(lat: 38.5, lon: -120.2), GeoPoint(lat: 40.7, lon: -120.95), GeoPoint(lat: 43.252, lon: -126.453)])
        let route = makeRoute().points
        for (a, b) in zip(route, Polyline.decode(Polyline.encode(route, precision: 6), precision: 6)) {
            XCTAssertLessThan(Geo.distance(a, b), 0.2)
        }
        XCTAssertEqual(Polyline.decode("_p~iF"), [])
    }

    func testDistanceAndPosition() {
        let route = makeRoute()
        XCTAssertEqual(route.distance, 1580, accuracy: 3)
        let p = route.position(at: 700)
        XCTAssertEqual(p.bearing, 90, accuracy: 1)
        XCTAssertEqual(route.remainingPoints(from: 1500).count, 2)
    }

    func testFormat() {
        XCTAssertEqual(Format.distance(23), "25 m")
        XCTAssertEqual(Format.distance(287), "290 m")
        XCTAssertEqual(Format.distance(985), "1,0 km")
        XCTAssertEqual(Format.distance(1240), "1,2 km")
        XCTAssertEqual(Format.distance(23_400), "23 km")
        XCTAssertEqual(Format.duration(30), "1 phút")
        XCTAssertEqual(Format.duration(4500), "1 giờ 15 phút")
        XCTAssertEqual(Format.clock(Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: 7 * 3600)!), "07:00")
    }
}

final class EngineTests: XCTestCase {
    /// Chạy hết tuyến ở 9 m/s với nhiễu GPS, trả về mọi sự kiện kèm quãng đường lúc xảy ra.
    private func drive(_ route: Route, speed: Double = 9, noise amount: Double = 8, seed: UInt64 = 7) -> [(Double, NavEvent)] {
        let engine = NavigationEngine(route: route)
        var noise = Noise(seed: seed)
        var events: [(Double, NavEvent)] = []
        var d = 0.0, t = 0.0
        while d <= route.distance + 40 {
            let p = route.position(at: d)
            let k = 1 / 111_195.0
            let fix = Fix(point: GeoPoint(lat: p.point.lat + noise.next() * amount * k, lon: p.point.lon + noise.next() * amount * k),
                          accuracy: 10, speed: speed, course: Geo.normalize(p.bearing + noise.next() * 15), time: Date(timeIntervalSince1970: t))
            events += engine.update(fix).map { (d, $0) }
            d += speed
            t += 1
        }
        return events
    }

    func testAnnouncesEveryTurnInOrder() {
        for seed in 1...40 {
            let events = drive(makeRoute(), seed: UInt64(seed))
            XCTAssertFalse(events.contains { $0.1 == .offRoute }, "nhiễu GPS không được tính là lệch tuyến (seed \(seed))")
            XCTAssertEqual(events.last?.1, .arrived)
            var nowAt: [TurnKind: Double] = [:]
            var stages: [String: Int] = [:]
            for case let (d, .announce(a)) in events {
                stages["\(a.maneuver.pointIndex)-\(a.stage)", default: 0] += 1
                if a.stage == .now, nowAt[a.maneuver.kind] == nil { nowAt[a.maneuver.kind] = d }
            }
            XCTAssertTrue(stages.values.allSatisfy { $0 == 1 }, "mỗi mốc chỉ báo một lần")
            // Rẽ phải đầu tiên ở mét 600: phải báo "ngay" trước đó 20–60 m
            XCTAssertEqual(nowAt[.right] ?? 0, 565, accuracy: 25, "seed \(seed)")
            XCTAssertEqual(nowAt[.left] ?? 0, 965, accuracy: 25, "seed \(seed)")
        }
    }

    func testCloseTurnsAreChained() {
        let events = drive(makeRoute(), noise: 0)
        let left = events.compactMap { event -> Announcement? in
            if case .announce(let a) = event.1, a.maneuver.kind == .left { return a }
            return nil
        }
        XCTAssertEqual(left.first?.then?.kind, .right)
        XCTAssertEqual(left.last?.body, "Vào Đồng Khởi, rồi rẽ phải")
        XCTAssertEqual(left.last?.title(), "⬅️ Rẽ trái ngay")
        XCTAssertEqual(left.last?.title(symbols: false), "Rẽ trái ngay")
    }

    func testOffRouteAfterMissedTurn() {
        let route = makeRoute()
        let engine = NavigationEngine(route: route)
        var events: [(Double, NavEvent)] = []
        // Đi thẳng luôn ở chỗ rẽ phải mét 600
        for i in 0..<100 {
            let y = Double(i) * 9
            let p = GeoPoint(lat: route.points[0].lat + y / 111_195, lon: route.points[0].lon)
            events += engine.update(Fix(point: p, accuracy: 8, speed: 9, course: 0, time: Date(timeIntervalSince1970: Double(i)))).map { (y, $0) }
        }
        let off = events.filter { $0.1 == .offRoute }
        XCTAssertEqual(off.count, 1, "chỉ báo lệch tuyến một lần")
        XCTAssertGreaterThan(off[0].0, 635)
        XCTAssertLessThan(off[0].0, 700)
        XCTAssertTrue(engine.state.isOffRoute)
    }

    func testWrongWayIsOffRoute() {
        let route = makeRoute()
        let engine = NavigationEngine(route: route)
        var off = false
        for i in 0..<20 {
            let p = route.position(at: 300 - Double(i) * 8)
            let fix = Fix(point: p.point, accuracy: 8, speed: 8, course: 180, time: Date(timeIntervalSince1970: Double(i)))
            if engine.update(fix).contains(.offRoute) { off = true }
        }
        XCTAssertTrue(off)
    }

    func testStandingStillKeepsQuiet() {
        let route = makeRoute()
        let engine = NavigationEngine(route: route)
        var noise = Noise(seed: 3)
        var count = 0
        for i in 0..<300 {
            let p = route.position(at: 520).point
            let fix = Fix(point: GeoPoint(lat: p.lat + noise.next() * 15 / 111_195, lon: p.lon + noise.next() * 15 / 111_195),
                          accuracy: 15, speed: 0, course: nil, time: Date(timeIntervalSince1970: Double(i)))
            count += engine.update(fix).count
        }
        XCTAssertLessThanOrEqual(count, 2, "đứng đèn đỏ không được rung liên tục")
    }

    func testBadAccuracyIsIgnored() {
        let engine = NavigationEngine(route: makeRoute())
        let far = GeoPoint(lat: 10.9, lon: 106.9)
        XCTAssertEqual(engine.update(Fix(point: far, accuracy: 900, speed: nil, course: nil, time: Date())), [])
        XCTAssertEqual(engine.state.progress, 0)
    }

    func testResumesAfterSignalGap() {
        let route = makeRoute()
        let engine = NavigationEngine(route: route)
        for i in 0..<10 {
            engine.update(Fix(point: route.position(at: Double(i) * 9).point, accuracy: 8, speed: 9, course: 0, time: Date(timeIntervalSince1970: Double(i))))
        }
        engine.update(Fix(point: route.position(at: 1200).point, accuracy: 8, speed: 9, course: 90, time: Date(timeIntervalSince1970: 130)))
        XCTAssertEqual(engine.state.progress, 1200, accuracy: 15)
        XCTAssertFalse(engine.state.isOffRoute)
    }

    func testRemainingTimeDecreases() {
        let route = makeRoute()
        let engine = NavigationEngine(route: route)
        XCTAssertEqual(engine.state.remainingTime, 190, accuracy: 0.1)
        for i in 0...80 {
            engine.update(Fix(point: route.position(at: Double(i) * 10).point, accuracy: 8, speed: 10, course: nil, time: Date(timeIntervalSince1970: Double(i))))
        }
        XCTAssertEqual(engine.state.remainingTime, 24 + 10 + 60, accuracy: 3)
    }
}

final class ProviderTests: XCTestCase {
    func testVietmapURLs() throws {
        let url = try XCTUnwrap(Vietmap.autocompleteURL("197 Trần Phú + quận 5", near: GeoPoint(lat: 10.75, lon: 106.67), key: "K"))
        XCTAssertTrue(url.absoluteString.hasPrefix("https://maps.vietmap.vn/api/autocomplete/v4?apikey=K&text=197%20Tr%E1%BA%A7n%20Ph%C3%BA%20%2B%20"))
        XCTAssertTrue(url.absoluteString.contains("focus=10.75,106.67"))
        let route = try XCTUnwrap(Vietmap.routeURL(from: GeoPoint(lat: 1.5, lon: 2.5), to: GeoPoint(lat: 3.5, lon: 4.5), heading: -10, key: "K"))
        XCTAssertEqual(route.absoluteString, "https://maps.vietmap.vn/api/route/v4?apikey=K&point=1.5,2.5&point=3.5,4.5&vehicle=motorcycle&points_encoded=true&heading=350")
    }

    func testVietmapAutocompleteAndPlace() throws {
        let list = try Vietmap.parseAutocomplete(Data("""
        [{"ref_id":"auto:abc","distance":0.1,"address":"197 Đường Trần Phú","name":"","display":"197 Đường Trần Phú,Phường Chợ Quán,Thành Phố Hồ Chí Minh","boundaries":[]},
         {"ref_id":"auto:def","name":"Chợ Bến Thành","address":"Lê Lợi","display":"Chợ Bến Thành Lê Lợi"}]
        """.utf8))
        XCTAssertEqual(list.map(\.name), ["197 Đường Trần Phú", "Chợ Bến Thành"])
        XCTAssertEqual(list[0].refId, "auto:abc")
        let place = try Vietmap.parsePlace(Data(#"{"display":"197 Đường Trần Phú,Phường Chợ Quán","name":"","address":"197 Đường Trần Phú","lat":10.759222947000069,"lng":106.6759026}"#.utf8))
        XCTAssertEqual(place.name, "197 Đường Trần Phú")
        XCTAssertEqual(place.point.lon, 106.6759026)
    }

    func testVietmapRoute() throws {
        let points = makeRoute().points
        let json = """
        {"license":"vietmap","code":"OK","messages":null,"paths":[{"distance":1580.2,"weight":300.1,"time":190000,"transfers":0,"points_encoded":true,
        "bbox":[106.6,10.7,106.7,10.8],"points":"\(Polyline.encode(points).replacingOccurrences(of: "\\", with: "\\\\"))",
        "instructions":[
        {"distance":600,"heading":0,"sign":0,"interval":[0,2],"text":"Đi dọc theo Pasteur","time":72000,"street_name":"Pasteur","last_heading":null},
        {"distance":400,"heading":90,"sign":2,"interval":[2,4],"text":"Quẹo phải vào Lê Lợi","time":48000,"street_name":"Lê Lợi","last_heading":null},
        {"distance":80,"heading":0,"sign":-2,"interval":[4,5],"text":"","time":10000,"street_name":"","last_heading":null},
        {"distance":500,"heading":0,"sign":6,"exit_number":2,"interval":[5,6],"text":"","time":60000,"street_name":"Nguyễn Du","last_heading":null},
        {"distance":0,"heading":0,"sign":4,"interval":[6,6],"text":"Tới đích!","time":0,"street_name":"","last_heading":88.5}],
        "snapped_waypoints":""}]}
        """
        let route = try Vietmap.parseRoute(Data(json.utf8))
        XCTAssertEqual(route.maneuvers.map(\.kind), [.depart, .right, .left, .roundabout, .arrive])
        XCTAssertEqual(route.maneuvers[1].instruction, "Rẽ phải vào Lê Lợi")
        XCTAssertEqual(route.maneuvers[3].instruction, "Vào vòng xuyến, ra lối thứ 2 vào Nguyễn Du")
        XCTAssertEqual(route.duration, 190)
        XCTAssertEqual(route.distance, 1580, accuracy: 3)
    }

    func testVietmapErrors() {
        XCTAssertEqual(Vietmap.failure(Data(), status: 401).kind, .badKey)
        XCTAssertEqual(Vietmap.failure(Data(#"{"code":"OVER_DAILY_LIMIT"}"#.utf8)).kind, .quota)
        XCTAssertThrowsError(try Vietmap.parseRoute(Data(#"{"code":"ZERO_RESULTS","paths":[]}"#.utf8))) { XCTAssertEqual(($0 as? ServiceError)?.kind, .noRoute) }
        XCTAssertThrowsError(try Vietmap.parseRoute(Data("<html>".utf8)))
    }

    func testOpenMapRoute() throws {
        let points = makeRoute().points
        let json = """
        {"trip":{"locations":[],"legs":[{"maneuvers":[
        {"type":1,"instruction":"Drive north.","street_names":["Pasteur"],"time":72.1,"length":0.6,"begin_shape_index":0,"end_shape_index":2},
        {"type":26,"street_names":["Vòng xoay"],"roundabout_exit_count":2,"time":4,"length":0.02,"begin_shape_index":2,"end_shape_index":3},
        {"type":27,"street_names":["Lê Lợi"],"time":40,"length":0.3,"begin_shape_index":3,"end_shape_index":4},
        {"type":15,"street_names":["Đồng Khởi"],"time":10,"length":0.08,"begin_shape_index":4,"end_shape_index":5},
        {"type":5,"time":0,"length":0,"begin_shape_index":6,"end_shape_index":6}],
        "summary":{"time":190,"length":1.58},"shape":"\(Polyline.encode(points, precision: 6).replacingOccurrences(of: "\\", with: "\\\\"))"}],
        "summary":{"time":190.2,"length":1.58},"status":0,"units":"kilometers"}}
        """
        let route = try OpenMap.parseRoute(Data(json.utf8))
        XCTAssertEqual(route.maneuvers.map(\.kind), [.depart, .roundabout, .straight, .left, .arrive])
        XCTAssertEqual(route.maneuvers[1].street, "Lê Lợi")
        XCTAssertEqual(route.maneuvers[1].exit, 2)
        XCTAssertThrowsError(try OpenMap.parseRoute(Data(#"{"error_code":442,"error":"No path"}"#.utf8))) { XCTAssertEqual(($0 as? ServiceError)?.kind, .noRoute) }
    }

    func testOpenMapSearch() throws {
        let list = try OpenMap.parseSearch(Data("""
        {"type":"FeatureCollection","features":[
        {"geometry":{"coordinates":[106.6980,10.7725],"type":"Point"},"type":"Feature","properties":{"osm_id":1,"name":"Chợ Bến Thành","street":"Lê Lợi","city":"Thành phố Hồ Chí Minh","country":"Việt Nam"}},
        {"geometry":{"coordinates":[106.6981,10.7726],"type":"Point"},"type":"Feature","properties":{"osm_id":2,"name":"Chợ Bến Thành","street":"Lê Lợi","city":"Thành phố Hồ Chí Minh"}},
        {"geometry":{"coordinates":[106.7,10.78],"type":"Point"},"type":"Feature","properties":{"osm_id":3,"housenumber":"12","street":"Pasteur"}}]}
        """.utf8))
        XCTAssertEqual(list.map(\.name), ["Chợ Bến Thành", "12 Pasteur"])
        XCTAssertEqual(list[0].address, "Lê Lợi, Thành phố Hồ Chí Minh")
        XCTAssertEqual(list[0].point, GeoPoint(lat: 10.7725, lon: 106.6980))
    }
}

final class MapLinkTests: XCTestCase {
    func testLinks() {
        let point = GeoPoint(lat: 10.7725, lon: 106.698)
        XCTAssertEqual(MapLink.parse("10.7725, 106.698"), .point(point, name: nil))
        XCTAssertEqual(MapLink.parse("(10.7725,106.698)"), .point(point, name: nil))
        XCTAssertEqual(MapLink.parse("Chợ Bến Thành https://maps.app.goo.gl/AbC123"), .short(URL(string: "https://maps.app.goo.gl/AbC123")!))
        XCTAssertEqual(MapLink.parse("https://www.google.com/maps/place/Ch%E1%BB%A3+B%E1%BA%BFn+Th%C3%A0nh/@10.77,106.69,17z/data=!3m1!4b1!4m6!3m5!1s0x0:0x1!8m2!3d10.7725!4d106.698!16s"),
                       .point(point, name: "Chợ Bến Thành"))
        XCTAssertEqual(MapLink.parse("https://maps.google.com/?q=10.7725,106.698"), .point(point, name: nil))
        XCTAssertEqual(MapLink.parse("https://www.google.com/maps/dir/?api=1&destination=10.7725%2C106.698"), .point(point, name: nil))
        XCTAssertEqual(MapLink.parse("https://www.google.com/maps/search/10.7725,+106.698?entry=tts"), .point(point, name: nil))
        XCTAssertEqual(MapLink.parse("https://maps.google.com/?q=Ch%E1%BB%A3+B%E1%BA%BFn+Th%C3%A0nh,+Qu%E1%BA%ADn+1&ftid=0x0:0x1"), .query("Chợ Bến Thành, Quận 1"))
        XCTAssertEqual(MapLink.parse("https://maps.apple.com/?ll=10.7725,106.698&q=Ch%E1%BB%A3"), .point(point, name: nil))
        XCTAssertNil(MapLink.parse("Chợ Bến Thành"))
        XCTAssertNil(MapLink.parse("https://example.com/@10.77,106.69"))
        XCTAssertNil(MapLink.parse("12.5 km"))
    }

    func testPage() {
        XCTAssertEqual(MapLink.parsePage(#"<meta content="https://maps.google.com/maps/api/staticmap?center=10.7725%2C106.698&amp;zoom=16">"#), GeoPoint(lat: 10.7725, lon: 106.698))
        XCTAssertNil(MapLink.parsePage("<html></html>"))
    }
}

final class WatchFrameTests: XCTestCase {
    func testFramesFitInOneMessage() throws {
        let route = makeRoute()
        let engine = NavigationEngine(route: route)
        for i in 0..<60 {
            engine.update(Fix(point: route.position(at: Double(i) * 9).point, accuracy: 8, speed: 9, course: 0, time: Date(timeIntervalSince1970: Double(i))))
        }
        let nav = WatchFrame.nav(engine.state, buzz: 2, now: Date(timeIntervalSince1970: 0), timeZone: TimeZone(secondsFromGMT: 0)!)
        XCTAssertEqual(nav["k"] as? Int, TurnKind.right.watchCode)
        XCTAssertEqual(nav["s"] as? String, "Lê Lợi")
        let path = WatchFrame.path(route: route, state: engine.state)
        let p = try XCTUnwrap(path["p"] as? [Int])
        XCTAssertEqual(Array(p.prefix(2)), [0, 0])
        // Phía trước 69 m rồi rẽ phải
        XCTAssertEqual(p[2], 0, accuracy: 2)
        XCTAssertEqual(p[3], 69, accuracy: 3)
        XCTAssertGreaterThan(p[4], 200)
        for m in [nav, path] {
            XCTAssertLessThan(try JSONSerialization.data(withJSONObject: m).count, WatchFrame.maxBytes)
        }
    }

    func testCurvyPathIsReduced() throws {
        let k = 1 / 111_195.0
        let points = (0..<400).map { GeoPoint(lat: 10 + Double($0) * k, lon: 106 + sin(Double($0) / 9) * 25 * k) }
        let route = try XCTUnwrap(Route(points: points, maneuvers: [], duration: 60, source: "test"))
        let p = try XCTUnwrap(WatchFrame.path(route: route, state: NavigationEngine(route: route).state)["p"] as? [Int])
        XCTAssertLessThanOrEqual(p.count, 56)
        XCTAssertGreaterThan(p.count, 8)
    }
}
