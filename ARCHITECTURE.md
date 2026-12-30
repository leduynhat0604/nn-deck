# Kiến trúc

```
iPhone (SwiftUI)                          Mac (SwiftUI, thanh menu)
DeckClient ── WebSocket đã mã hoá ──▶ AgentServer ─▶ ActionRunner ─▶ MacPerformer
ConfigReplica ◀──── đồng bộ ────▶ ConfigStore (bản chính)      phím, âm lượng, ứng dụng, MIDI…
```

| Thư mục | Vai trò |
|---|---|
| `Packages/NNDeckKit/Sources/NNDeckKit` | Dùng chung: mô hình, action, mã hoá, giao thức, client, bản sao cấu hình, profile mẫu |
| `Packages/NNDeckKit/Sources/NNDeckAgentCore` | Máy chủ, kho cấu hình, thiết bị, bộ chạy action, thực thi trên macOS |
| `MacAgent`, `iPhone` | Giao diện hai ứng dụng |
| `iPhoneUITests`, `Tools/ui-test.sh` | Kiểm thử giao diện với Mac Agent thật |

## Vì sao viết lại
Dự án cũ không còn trên máy (xem TEST_REPORT.md). Swift gốc cần cho CGEvent, Accessibility, Keychain và chạy nền nhẹ.

## Kết nối
Network.framework, WebSocket cổng 47800, tìm Mac bằng Bonjour `_decklink._tcp`, có thể nhập IP. Tự nối lại khi mất mạng.

## Bảo mật
- **Ghép đôi:** CPace (X25519, SHA-512). Mã PIN không đi qua mạng và không dò được từ gói tin bắt được. Cửa sổ ghép 180 giây, 5 lần thử.
- **Mỗi phiên:** khoá X25519 tạm thời trộn với khoá thiết bị, mã hoá ChaCha20-Poly1305, có bộ đếm chống phát lại.
- **Khoá thiết bị** nằm trong Keychain. Thu hồi sẽ xoá khoá và ngắt ngay.
- **Lệnh bấm** có hạn 3 giây và mã riêng, Mac bỏ lệnh cũ hoặc trùng.
- **Hành động phá huỷ** phải có xác nhận, Mac tự kiểm tra lại.
- **Script** tắt mặc định, duyệt theo nội dung, có giới hạn thời gian.

Giới hạn: ai đã mở khoá được iPhone đã ghép thì điều khiển được Mac cho đến khi bạn thu hồi.

## Đồng bộ
Mac giữ bản chính, mỗi profile có số phiên bản. Sửa khi offline được gửi khi nối lại. Nếu hai bên cùng sửa, cả hai bản được giữ. Tệp ghi nguyên tử, tệp hỏng tự khôi phục từ bản sao lưu.

## Chạy action
Các nút gửi phím và chữ chạy theo hàng đợi nên không xen vào nhau; việc chậm như HTTP không chặn nút khác. Phím được dịch theo bố cục bàn phím hiện tại (kể cả JIS). Khi gõ chữ, bộ gõ được tạm chuyển rồi trả lại.

## Đèn RGB
| Thành phần | Vai trò |
|---|---|
| `RGBGradientEngine`, `RGBSettings` (NNDeckKit) | Vòng màu liền mạch, vị trí theo chu vi, tuỳ chọn; có kiểm thử |
| `RGBBorder`, `RGBController` (iPhone) | Lớp Core Animation và lưu tuỳ chọn |
| `NeonButton` (iPhone) | Màu nhấn, quầng sáng vẽ sẵn, hiệu ứng bấm |

Màu là một gradient tròn có 72 điểm đặt cách đều theo chu vi; hoạt ảnh dịch màu từng điểm nên không có mối nối. Hình dải đèn và quầng sáng là mặt nạ vẽ một lần. Mọi khung hình do render server của iOS dựng, luồng chính không tham gia, nên không làm chậm lệnh gửi tới Mac. Hoạt ảnh bị gỡ khi app rời nền trước.
