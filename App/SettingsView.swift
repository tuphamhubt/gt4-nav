import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss
    @State private var keyStatus: String?
    @State private var isChecking = false
    @State private var testStatus: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Tìm đường bằng", selection: $settings.routeService) {
                        ForEach(RouteService.allCases) { Text($0.title).tag($0) }
                    }
                    if settings.routeService == .vietmap {
                        SecureField("Services key (Key API)", text: $settings.servicesKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: settings.servicesKey) { _, _ in keyStatus = nil }
                        Button {
                            isChecking = true
                            Task {
                                keyStatus = await MapServices.shared.checkVietmapKey()
                                isChecking = false
                            }
                        } label: {
                            HStack { Text("Kiểm tra key"); Spacer(); if isChecking { ProgressView() } }
                        }
                        .disabled(settings.servicesKeyTrimmed.isEmpty || isChecking)
                        if let keyStatus { Text(keyStatus).font(.callout).foregroundStyle(keyStatus.hasPrefix("✓") ? .green : .red) }
                    }
                } header: {
                    Text("Tìm kiếm và tìm đường")
                } footer: {
                    Text(settings.usesVietmap
                         ? "Hết lượt hoặc lỗi thì app tự chuyển sang OpenStreetMap."
                         : "Chưa có key VIETMAP thì app dùng OpenStreetMap, miễn phí và không cần key. Lấy key ở maps.vietmap.vn, nút Key API.")
                }

                Section {
                    Picker("Kiểu bản đồ", selection: $settings.mapLook) {
                        ForEach(MapLook.allCases) { Text($0.title).tag($0) }
                    }
                    if settings.mapLook == .vietmap {
                        SecureField("Key Tilemap", text: $settings.tilemapKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                } header: {
                    Text("Bản đồ nền")
                } footer: {
                    Text("OpenStreetMap nét hơn khi xoay theo hướng đi, có bản tối ban đêm và không tốn lượt VIETMAP.")
                }

                Section {
                    Toggle("Báo chặng kế tiếp sau khi rẽ", isOn: $settings.announcesUpcoming)
                    Toggle("Mũi tên trong thông báo", isOn: $settings.usesSymbols)
                    Button("Gửi thử thông báo sau 5 giây") {
                        Task {
                            let ok = await Alerts.shared.sendTest()
                            testStatus = ok ? "Khoá máy ngay và nhìn đồng hồ" : "Chưa cho phép thông báo. Mở Cài đặt iPhone → GT4 Nav → Thông báo"
                        }
                    }
                    if let testStatus { Text(testStatus).font(.callout).foregroundStyle(.secondary) }
                } header: {
                    Text("Báo rẽ trên đồng hồ")
                } footer: {
                    Text("Để GT4 rung: mở Huawei Health → Thiết bị → Thông báo, bật cho GT4 Nav. Nếu mũi tên hiện thành ô vuông thì tắt mục Mũi tên trong thông báo.")
                }

                Section { Toggle("Giữ sáng màn hình khi dẫn đường", isOn: $settings.keepsScreenOn) } footer: {
                    Text("Tắt màn hình hoặc bỏ máy vào túi thì app vẫn dẫn đường và báo ra đồng hồ.")
                }

                Section("Giới thiệu") {
                    LabeledContent("Phiên bản", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Link("Mã nguồn (AGPL-3.0)", destination: URL(string: "https://github.com/tuphamhubt/gt4-nav")!)
                    Text("Bản đồ © OpenStreetMap contributors, OpenFreeMap. Tìm đường: VIETMAP, Valhalla (FOSSGIS). Tìm địa điểm: VIETMAP, Photon. Kết nối đồng hồ: HuaSideload, Gadgetbridge. App cá nhân, không liên quan tới Huawei.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } }
        }
    }
}
