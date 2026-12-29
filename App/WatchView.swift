import SwiftUI
import UniformTypeIdentifiers

struct WatchView: View {
    @ObservedObject private var center = WatchCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let link = center.link { WatchLinkView(link: link) } else { intro }
            }
            .navigationTitle("Đồng hồ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } } }
        }
    }

    private var intro: some View {
        List {
            Section {
                Label("GT4 đang nối với Huawei Health thì không cần làm gì ở đây. App báo rẽ qua thông báo, đồng hồ rung và hiện chữ.", systemImage: "bell.badge")
            } header: { Text("Cách 1: qua thông báo") }
            Section {
                Text("Nối thẳng iPhone với GT4 để cài app riêng lên đồng hồ. Trong lúc nối thẳng, Huawei Health không dùng được đồng hồ.")
                Label("Đây là cách không chính thức. Có thể phải reset và ghép lại đồng hồ, nên hãy mở Huawei Health đồng bộ dữ liệu trước.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Button("Tôi đã đồng bộ, bắt đầu nối thẳng") { center.activate() }.fontWeight(.semibold)
            } header: { Text("Cách 2: nối thẳng") }
        }
    }
}

private struct WatchLinkView: View {
    @ObservedObject var link: WatchLink
    @State private var confirmsPairing = false
    @State private var confirmsForget = false
    @State private var picksFile = false
    @State private var copied = false

    var body: some View {
        List {
            Section("Trạng thái") {
                LabeledContent("Bluetooth", value: bluetooth)
                LabeledContent("Đồng hồ", value: link.connectedName ?? (link.isConnecting ? "Đang nối…" : "Chưa nối"))
                LabeledContent("Ghép nối", value: stage)
                if let battery = link.battery { LabeledContent("Pin", value: "\(battery)%") }
                if let busy = link.busy { HStack(spacing: 10) { ProgressView(); Text(busy).font(.callout).foregroundStyle(.secondary) } }
            }

            if link.connectedName == nil && !link.isConnecting { find } else { connected }
            if link.isPaired { paired }

            Section {
                NavigationLink("Công cụ nâng cao (tiếng Anh)") { AdvancedWatchView(link: link).toolbar(.hidden, for: .navigationBar) }
            } footer: {
                Text("Nhật ký kết nối và các tuỳ chọn khác. Đừng bật \"Send setup after pairing\" nếu tôi chưa hướng dẫn: nhập sai mã tài khoản có thể khiến đồng hồ tự reset.")
            }
        }
    }

    private var find: some View {
        Section {
            Button(link.isScanning ? "Đang tìm…" : "Tìm đồng hồ") { link.startScan() }.disabled(link.isScanning).fontWeight(.semibold)
            ForEach(link.devices.filter(\.looksHuawei)) { device in
                Button { link.connect(device) } label: {
                    HStack {
                        Text(device.name)
                        Spacer()
                        Text(device.systemConnected ? "Đang nối với iPhone" : "Ở gần").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        } header: { Text("Bước 1") } footer: {
            Text("Vuốt tắt hẳn Huawei Health trước, rồi bấm Tìm đồng hồ và chọn GT4.")
        }
    }

    private var connected: some View {
        Section {
            if !link.isPaired {
                Button(link.hasSavedPairing ? "Ghép lại (đã có khoá)" : "Ghép nối") {
                    if link.hasSavedPairing { link.pair() } else { confirmsPairing = true }
                }
                .fontWeight(.semibold)
                .disabled(!link.huaweiChannelReady || link.busy != nil)
                .confirmationDialog("Ghép nối với đồng hồ này?", isPresented: $confirmsPairing, titleVisibility: .visible) {
                    Button("Ghép nối") { link.pair() }
                    Button("Để sau", role: .cancel) {}
                } message: { Text("Đồng hồ có thể hỏi xác nhận, bấm đồng ý trên đồng hồ. Nếu đồng hồ đòi khôi phục cài đặt gốc thì từ chối và chụp màn hình lại.") }
            }
            Button("Trả đồng hồ về Huawei Health") { link.disconnect() }
        } header: { Text(link.isPaired ? "Kết nối" : "Bước 2") } footer: {
            Text("Bấm Trả đồng hồ về Huawei Health, rồi mở Huawei Health để dùng như cũ. Không mất dữ liệu trên đồng hồ.")
        }
    }

    @ViewBuilder private var paired: some View {
        Section {
            Button("Rung thử đồng hồ") { link.sendMessage("Vào Nguyễn Trãi, rồi rẽ trái", title: "➡️ 200 m rẽ phải") }
                .disabled(link.busy != nil)
            if let error = link.messageError { Text(error).font(.footnote).foregroundStyle(.red) }
        } header: { Text("Kiểm tra") }

        Section {
            if let udid = installerUDID {
                Button(copied ? "Đã sao chép ✓" : "Sao chép mã UDID của đồng hồ") {
                    UIPasteboard.general.string = udid
                    copied = true
                }
            } else {
                Text("Chưa đọc được mã UDID").foregroundStyle(.secondary)
            }
            Button("Cài app lên đồng hồ từ file .bin") { picksFile = true }
                .disabled(link.busy != nil)
                .fileImporter(isPresented: $picksFile, allowedContentTypes: [UTType(filenameExtension: "bin") ?? .data, .data]) { result in
                    if case .success(let url) = result { link.importWatchApp(url) }
                }
            if let progress = link.watchAppProgress { ProgressView(value: progress) }
            if let status = link.appInstallStatus {
                Text(status.text).font(.callout).foregroundStyle(status.ok == false ? .red : (status.ok == true ? .green : .secondary))
                if let hint = status.hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
            }
        } header: { Text("App trên đồng hồ (lượt 2)") } footer: {
            Text("Mã UDID dùng khi tạo chứng chỉ Huawei. Mã này gắn với đồng hồ của bạn, đừng đăng công khai.")
        }

        Section {
            Button("Quên ghép nối", role: .destructive) { confirmsForget = true }
                .confirmationDialog("Quên ghép nối?", isPresented: $confirmsForget, titleVisibility: .visible) {
                    Button("Quên ghép nối", role: .destructive) { link.forgetPairing() }
                }
        } footer: { Text("Chỉ dùng khi đồng hồ đã bị reset hoặc ghép nối bị hỏng.") }
    }

    /// Đồng hồ mới kiểm tra "developer UDID" khi cài app; đồng hồ cũ thì hai mã giống nhau.
    private var installerUDID: String? { link.developerUDID ?? link.watchUDID }

    private var bluetooth: String {
        switch link.bluetoothManagerState {
        case .poweredOn: return "Bật"
        case .poweredOff: return "Tắt"
        case .unauthorized: return "Chưa cho phép"
        case .unsupported: return "Không hỗ trợ"
        default: return "Đang mở…"
        }
    }

    private var stage: String {
        switch link.pairingStage {
        case .none: return "Chưa ghép"
        case .channelReady: return "Sẵn sàng ghép"
        case .negotiating: return "Đang trao đổi khoá…"
        case .pinProcessed: return "Xác nhận trên đồng hồ…"
        case .hiChain: return "Đang xác thực…"
        case .authenticated: return "Đã xác thực"
        case .finishingSetup: return "Đang hoàn tất…"
        case .paired: return "Đã ghép ✓"
        case .setupIncomplete(let why): return "Chưa hoàn tất: \(why)"
        case .failed(let why): return "Lỗi: \(why)"
        case .connectionLost: return "Mất kết nối"
        }
    }
}
