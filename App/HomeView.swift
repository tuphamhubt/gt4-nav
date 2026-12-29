import SwiftUI

@MainActor
final class HomeModel: ObservableObject {
    @Published var query = ""
    @Published private(set) var suggestions: [Suggestion] = []
    @Published private(set) var isSearching = false
    @Published private(set) var searchMessage: String?
    @Published private(set) var destination: Place?
    @Published private(set) var route: Route?
    @Published private(set) var routeID: UUID?
    @Published private(set) var isRouting = false
    @Published private(set) var routeError: String?
    @Published var toast: String?

    private var searchTask: Task<Void, Never>?
    private var routeTask: Task<Void, Never>?
    private let services = MapServices.shared

    private var here: GeoPoint? { LocationService.shared.last?.geoPoint }

    func queryChanged() {
        searchTask?.cancel()
        searchMessage = nil
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if MapLink.parse(text) != nil {
            searchTask = Task { await openLink(text) }
            return
        }
        guard text.count >= 2 else {
            suggestions = []
            isSearching = false
            return
        }
        isSearching = true
        searchTask = Task {
            // Chờ gõ xong một nhịp để khỏi tốn lượt gọi cho từng chữ
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            do {
                let result = try await services.search(text, near: here)
                guard !Task.isCancelled else { return }
                suggestions = result.list
                searchMessage = result.list.isEmpty ? "Không tìm thấy \"\(text)\". Thử thêm tên quận, tỉnh hoặc dán link Google Maps" : result.notice
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                suggestions = []
                searchMessage = error.localizedDescription
            }
            isSearching = false
        }
    }

    private func openLink(_ text: String) async {
        isSearching = true
        defer { isSearching = false }
        do {
            guard let place = try await services.place(fromLink: text, near: here), !Task.isCancelled else { return }
            query = ""
            choose(place)
        } catch is CancellationError {
        } catch {
            searchMessage = error.localizedDescription
        }
    }

    func pick(_ suggestion: Suggestion) {
        searchTask?.cancel()
        searchTask = Task {
            isSearching = true
            defer { isSearching = false }
            do {
                let place = try await services.resolve(suggestion)
                guard !Task.isCancelled else { return }
                query = ""
                suggestions = []
                choose(place)
            } catch is CancellationError {
            } catch {
                searchMessage = error.localizedDescription
            }
        }
    }

    func pickPoint(_ point: GeoPoint) {
        choose(Place(name: "Điểm đã chọn", address: MapServices.coordinateText(point), point: point), remember: false)
        Task {
            let named = await services.name(of: point)
            if destination?.point == point { destination = named }
        }
    }

    func choose(_ place: Place, remember: Bool = true) {
        destination = place
        if remember { RecentPlaces.shared.add(place) }
        findRoute()
    }

    func findRoute() {
        routeTask?.cancel()
        setRoute(nil)
        routeError = nil
        guard let destination else { return }
        isRouting = true
        routeTask = Task {
            // Vừa mở app có thể chưa có GPS, chờ một chút
            for _ in 0..<20 where here == nil {
                if LocationService.shared.isDenied { break }
                try? await Task.sleep(for: .milliseconds(500))
                if Task.isCancelled { return }
            }
            guard let from = here else {
                routeError = LocationService.shared.isDenied ? "Chưa cho phép dùng vị trí. Mở Cài đặt iPhone → GT4 Nav → Vị trí" : "Chưa bắt được GPS. Ra chỗ thoáng rồi thử lại"
                isRouting = false
                return
            }
            do {
                let result = try await services.route(from: from, to: destination.point, heading: nil)
                guard !Task.isCancelled else { return }
                setRoute(result.route)
                if let notice = result.notice { toast = notice }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                routeError = error.localizedDescription
            }
            isRouting = false
        }
    }

    private func setRoute(_ route: Route?) {
        self.route = route
        routeID = route == nil ? nil : UUID()
    }

    func close() {
        routeTask?.cancel()
        isRouting = false
        routeError = nil
        destination = nil
        setRoute(nil)
    }
}

struct HomeView: View {
    @StateObject private var model = HomeModel()
    @ObservedObject private var navigator = Navigator.shared
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var location = LocationService.shared
    @ObservedObject private var watch = WatchCenter.shared
    @Environment(\.colorScheme) private var colorScheme

    @State private var isSearchOpen = false
    @State private var follows = true
    @State private var showsSettings = false
    @State private var showsWatch = false
    @State private var bottomHeight: CGFloat = 0
    @State private var navRouteID = UUID()
    @State private var mapFailed = false

    private var mode: MapScene.Mode { navigator.isActive ? .navigate : (model.destination != nil ? .preview : .browse) }

    private var styleURL: URL {
        if settings.mapLook == .vietmap, !settings.tilemapKeyTrimmed.isEmpty, !mapFailed,
           let url = URL(string: "https://maps.vietmap.vn/api/maps/raster/styles.json?apikey=\(settings.tilemapKeyTrimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")") {
            return url
        }
        return URL(string: "https://tiles.openfreemap.org/styles/\(colorScheme == .dark ? "fiord" : "liberty")")!
    }

    var body: some View {
        ZStack {
            MapView(scene: MapScene(mode: mode, destination: navigator.destination?.point ?? model.destination?.point,
                                    routeID: navigator.isActive ? navRouteID : model.routeID, follows: follows, styleURL: styleURL),
                    route: navigator.isActive ? navigator.route : model.route,
                    source: navigator.mapSource, bottomInset: bottomHeight,
                    onLongPress: { model.pickPoint($0) },
                    onFollowChange: { if follows != $0 { follows = $0 } },
                    onStyleFailure: mapDidFail)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                if navigator.isActive {
                    NavBanner(navigator: navigator)
                } else {
                    searchPill
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    Spacer()
                    sideButtons
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                bottomPanel
                    .background(GeometryReader { g in
                        Color.clear.onAppear { bottomHeight = g.size.height }
                            .onChange(of: g.size.height) { _, h in bottomHeight = h }
                    })
            }

            if let text = navigator.notice ?? model.toast { toast(text) }
        }
        .fullScreenCover(isPresented: $isSearchOpen) { SearchView(model: model, isOpen: $isSearchOpen) }
        .sheet(isPresented: $showsSettings) { SettingsView() }
        .sheet(isPresented: $showsWatch) { WatchView() }
        .onAppear { location.start() }
        .onChange(of: model.destination) { _, new in if new != nil { isSearchOpen = false } }
        .onChange(of: navigator.route) { _, _ in navRouteID = UUID() }
        .onChange(of: mode) { _, _ in follows = true }
        .onChange(of: settings.mapLook) { _, _ in mapFailed = false }
        .onChange(of: settings.tilemapKey) { _, _ in mapFailed = false }
        .task {
            switch Demo.mode {
            case "settings": showsSettings = true
            case "watch": showsWatch = true
            case "watchlink":
                WatchCenter.shared.activate()
                showsWatch = true
            case "search":
                isSearchOpen = true
                try? await Task.sleep(for: .seconds(1))
                model.query = "Chợ Bến Thành"
            default: await Demo.run(model: model)
            }
        }
    }

    private func mapDidFail() {
        guard !mapFailed, settings.mapLook == .vietmap else {
            model.toast = "Không tải được bản đồ. Kiểm tra mạng"
            return
        }
        mapFailed = true
        model.toast = "Không tải được bản đồ VIETMAP. Đang dùng OpenStreetMap"
    }

    // MARK: - Các phần trên màn hình

    private var searchPill: some View {
        HStack(spacing: 10) {
            Button { isSearchOpen = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text("Bạn muốn đi đâu?").foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { showsSettings = true } label: {
                Image(systemName: "gearshape.fill").font(.title3).foregroundStyle(.secondary).frame(width: 50, height: 50)
            }
            .accessibilityLabel("Cài đặt")
        }
        .background(.background, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var sideButtons: some View {
        VStack(spacing: 10) {
            if !navigator.isActive {
                Button { showsWatch = true } label: { WatchBadge(link: watch.link) }
                    .buttonStyle(RoundButton())
                    .accessibilityLabel("Đồng hồ")
            }
            if !follows || mode == .preview {
                Button {
                    if mode == .preview { model.close() }
                    follows = false
                    DispatchQueue.main.async { follows = true }
                } label: { Image(systemName: navigator.isActive ? "location.north.fill" : "location.fill") }
                    .buttonStyle(RoundButton())
                    .accessibilityLabel("Về vị trí của tôi")
            }
        }
    }

    @ViewBuilder private var bottomPanel: some View {
        if navigator.isActive {
            NavFooter(navigator: navigator) {
                navigator.stop()
                model.close()
            }
        } else if let destination = model.destination {
            PreviewCard(model: model, destination: destination) { simulate in
                guard let route = model.route else { return }
                Task {
                    // Hỏi quyền thông báo trước khi lăn bánh, đừng để hộp thoại che bản đồ lúc đang đi
                    if Demo.mode == nil { await Alerts.shared.requestPermission() }
                    navigator.start(route: route, to: destination, simulate: simulate)
                }
            }
        } else if location.isDenied {
            Text("App chưa được phép dùng vị trí. Mở Cài đặt iPhone → GT4 Nav → Vị trí → Khi dùng ứng dụng.")
                .font(.callout)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background)
        }
    }

    private func toast(_ text: String) -> some View {
        VStack {
            Spacer()
            Text(text)
                .font(.callout)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.bottom, bottomHeight + 24)
        }
        .allowsHitTesting(false)
        .task(id: text) {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            navigator.notice = nil
            model.toast = nil
        }
    }
}

/// Nền bo góc trên, phủ xuống tận mép dưới màn hình.
private struct BottomCard: View {
    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22)
            .fill(.background)
            .shadow(color: .black.opacity(0.14), radius: 10, y: -2)
            .ignoresSafeArea(edges: .bottom)
    }
}

struct RoundButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3)
            .foregroundStyle(Color.accentColor)
            .frame(width: 50, height: 50)
            .background(.background, in: Circle())
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

private struct WatchBadge: View {
    var link: WatchLink?
    var body: some View {
        if let link { Live(link: link) } else { Image(systemName: "applewatch") }
    }

    private struct Live: View {
        @ObservedObject var link: WatchLink
        var body: some View {
            Image(systemName: "applewatch")
                .overlay(alignment: .topTrailing) {
                    Circle().fill(link.isPaired ? .green : .orange).frame(width: 9, height: 9).offset(x: 4, y: -3)
                }
        }
    }
}

// MARK: - Chuẩn bị đi

private struct PreviewCard: View {
    @ObservedObject var model: HomeModel
    var destination: Place
    var start: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(destination.name).font(.title3.bold()).lineLimit(2)
                    if !destination.address.isEmpty { Text(destination.address).font(.subheadline).foregroundStyle(.secondary).lineLimit(2) }
                }
                Spacer()
                Button { model.close() } label: {
                    Image(systemName: "xmark").font(.footnote.bold()).foregroundStyle(.secondary).frame(width: 32, height: 32)
                        .background(Color(.secondarySystemBackground), in: Circle())
                }
                .accessibilityLabel("Đóng")
            }
            if let route = model.route {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(Format.duration(route.duration)).font(.title2.bold()).foregroundStyle(.green)
                    Text(Format.distance(route.distance)).font(.title3)
                    Spacer()
                    Text(route.source).font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Button { start(false) } label: {
                        Label("Bắt đầu", systemImage: "location.north.fill").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { start(true) } label: {
                        Label("Chạy thử", systemImage: "play.fill").frame(minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                }
            } else if model.isRouting {
                HStack(spacing: 10) { ProgressView(); Text("Đang tìm đường cho xe máy…").foregroundStyle(.secondary) }
            } else if let error = model.routeError {
                Text(error).foregroundStyle(.red)
                Button("Thử lại") { model.findRoute() }.buttonStyle(.bordered)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { BottomCard() }
    }
}

// MARK: - Đang dẫn đường

private struct NavBanner: View {
    @ObservedObject var navigator: Navigator
    private let green = Color(red: 0.04, green: 0.36, blue: 0.25)

    var body: some View {
        if navigator.hasArrived {
            panel(green) {
                HStack(spacing: 16) {
                    Image(systemName: "flag.checkered").font(.system(size: 40, weight: .bold))
                    VStack(alignment: .leading) {
                        Text("Đã đến nơi").font(.title.bold())
                        Text(navigator.destination?.name ?? "").font(.title3).lineLimit(2)
                    }
                    Spacer()
                }
            }
        } else if let state = navigator.state {
            if state.isOffRoute || navigator.isRerouting {
                panel(Color(red: 0.62, green: 0.28, blue: 0.02)) {
                    HStack(spacing: 14) {
                        ProgressView().tint(.white)
                        Text("Đi lệch tuyến, đang tìm lại đường…").font(.title3.bold())
                        Spacer()
                    }
                }
            } else {
                panel(green) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 16) {
                            TurnArrow(kind: state.next.kind, size: 48)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(state.distanceToNext < 12 ? state.next.kind.phrase : Format.distance(state.distanceToNext))
                                    .font(.system(size: 40, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                                Text(title(state.next)).font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.8)
                            }
                            Spacer(minLength: 0)
                        }
                        if let then = state.then {
                            HStack(spacing: 8) {
                                Text("Rồi").font(.headline)
                                Image(systemName: then.kind.symbol).font(.headline)
                                Text(then.kind.phrase.lowercasedFirst).font(.headline)
                            }
                            .opacity(0.9)
                        }
                    }
                }
            }
        }
    }

    private func title(_ m: Maneuver) -> String {
        if m.kind == .arrive { return "Đến nơi" }
        if m.kind == .roundabout { return m.instruction }
        return m.street.isEmpty ? m.kind.phrase : m.street
    }

    private func panel<Content: View>(_ color: Color, @ViewBuilder content: () -> Content) -> some View {
        content()
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: 20))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            .padding(.horizontal, 10)
            .padding(.top, 4)
    }
}

private struct NavFooter: View {
    @ObservedObject var navigator: Navigator
    var end: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if navigator.isSimulating && !navigator.hasArrived {
                Label("Đang chạy thử, không phải vị trí thật", systemImage: "play.circle").font(.footnote).foregroundStyle(.orange)
            }
            HStack(spacing: 14) {
                if let state = navigator.state, !navigator.hasArrived {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Format.duration(state.remainingTime)).font(.title2.bold()).foregroundStyle(.green)
                        Text("\(Format.distance(state.remaining)) · đến lúc \(Format.clock(Date().addingTimeInterval(state.remainingTime)))")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                Spacer()
                Button(action: end) {
                    Text(navigator.hasArrived ? "Xong" : "Kết thúc").fontWeight(.semibold).frame(minWidth: 84, minHeight: 34)
                }
                .buttonStyle(.borderedProminent)
                .tint(navigator.hasArrived ? .accentColor : .red)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { BottomCard() }
    }
}

// MARK: - Tìm kiếm

struct SearchView: View {
    @ObservedObject var model: HomeModel
    @Binding var isOpen: Bool
    @ObservedObject private var recents = RecentPlaces.shared
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                if let message = model.searchMessage { Text(message).font(.callout).foregroundStyle(.secondary) }
                if model.query.isEmpty {
                    Section {
                        PasteButton(payloadType: String.self) { strings in
                            guard let text = strings.first else { return }
                            Task { @MainActor in model.query = text }
                        }
                        .labelStyle(.titleAndIcon)
                    } footer: {
                        Text("Trong Google Maps: chọn địa điểm → Chia sẻ → Sao chép liên kết, rồi bấm Dán ở đây. Dán toạ độ cũng được.")
                    }
                    if !recents.places.isEmpty {
                        Section("Vừa đi") {
                            ForEach(recents.places) { place in
                                row(place.name, place.address, icon: "clock") { model.choose(place) }
                            }
                            .onDelete { indexes in indexes.map { recents.places[$0] }.forEach(recents.remove) }
                        }
                    }
                } else {
                    ForEach(model.suggestions) { suggestion in
                        row(suggestion.name, suggestion.address, icon: "mappin.circle") { model.pick(suggestion) }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .safeAreaInset(edge: .top) {
                HStack(spacing: 10) {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Địa chỉ, địa điểm hoặc link Google Maps", text: $model.query)
                            .focused($focused)
                            .submitLabel(.search)
                            .autocorrectionDisabled()
                        if model.isSearching { ProgressView() } else if !model.query.isEmpty {
                            Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .accessibilityLabel("Xoá")
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 46)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    Button("Đóng") { isOpen = false }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .onAppear { focused = true }
        .onChange(of: model.query) { _, _ in model.queryChanged() }
    }

    private func row(_ title: String, _ subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary).lineLimit(2)
                    if !subtitle.isEmpty { Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                }
            }
        }
        .tint(.primary)
    }
}
