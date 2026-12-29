# GT4 Nav

App iPhone chỉ đường cho xe máy và báo rẽ trên Huawei Watch GT 4. App cá nhân, không thương mại.

- Tìm địa điểm bằng chữ, dán link Google Maps, dán toạ độ, hoặc nhấn giữ trên bản đồ.
- Tìm đường cho xe máy bằng VIETMAP (cần Services key miễn phí) hoặc OpenStreetMap (không cần key).
- Dẫn đường cả khi tắt màn hình, tự tìm lại đường khi đi lệch.
- Báo rẽ ra đồng hồ bằng thông báo, hoặc nối thẳng với GT 4.

## Cài lên iPhone từ Windows

1. Vào tab **Actions** → lần chạy **Build** mới nhất → tải **GT4Nav-ipa**, giải nén được `GT4Nav.ipa`.
2. Cắm cáp iPhone, mở **Sideloadly**, kéo file `.ipa` vào, nhập Apple ID, bấm **Start**.
3. Trên iPhone: Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị → tin cậy Apple ID.
4. Cài đặt → Quyền riêng tư & Bảo mật → bật Chế độ nhà phát triển.

Apple ID miễn phí phải cài lại sau mỗi 7 ngày. Cài đè lên bản cũ thì cài đặt và key vẫn còn.

API key nhập trong app và nằm trong Keychain của máy. Đừng đưa key lên đây.

## Mã nguồn

| Thư mục | Nội dung |
|---|---|
| `NavCore/` | Tính đường, chỗ rẽ, lệch tuyến, đọc dữ liệu bản đồ. Có test: `swift test` |
| `App/` | Giao diện SwiftUI, GPS, thông báo |
| `WatchCore/` | Kết nối Bluetooth với đồng hồ, lấy từ [HuaSideload](https://github.com/burak4arslan/huawei-watch-sideload-ios) |
| `ci/` | Script chạy trên GitHub Actions |

Tạo dự án Xcode: `xcodegen generate`.

## Bản quyền

AGPL-3.0, theo giấy phép của HuaSideload và [Gadgetbridge](https://codeberg.org/Freeyourgadget/Gadgetbridge). `WatchCore/` lấy từ HuaSideload commit `5c85523`; chỗ đã sửa có ghi chú `gt4-nav`. Đã bỏ các màn hình sức khoẻ, nhạc và thông báo.

Bản đồ © OpenStreetMap contributors, OpenFreeMap. Tìm đường: VIETMAP, Valhalla (FOSSGIS). Tìm địa điểm: VIETMAP, Photon. Không liên quan tới Huawei.
