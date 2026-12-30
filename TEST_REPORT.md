# Báo cáo kiểm thử

Ngày 2026-12-29 · Mac Studio M2 Max, macOS 27.0.1 · iPhone 13 Pro **giả lập**.
Ký hiệu: ĐẠT = đã chạy và có bằng chứng. MỘT PHẦN = phần lõi đạt, chưa thử trong điều kiện thật. CHƯA = chưa chạy.

## Kết quả tự động
| Bộ | Kết quả |
|---|---|
| Mã hoá (gồm vector chuẩn CPace) | 4/4 |
| Mô hình, đồng bộ | 10/10 |
| Tích hợp client với máy chủ thật qua WebSocket | 18/18 |
| Bộ chạy action, kho cấu hình | 7/7 |
| Đèn RGB: vòng màu, chu vi, tuỳ chọn | 3/3 |
| Giao diện, app giả lập với Mac Agent thật | 5/5 |

Các bộ lõi dùng bộ thực thi giả, tức là ghi lại lệnh chứ không bấm phím thật. Bài giao diện dùng action HTTP thật; máy chủ thử nhận đủ yêu cầu từ Mac Agent.

## 16 bài bắt buộc

| # | Bài | Kết quả | Bằng chứng hoặc lý do |
|---|---|---|---|
| 1 | Build Mac Agent | ĐẠT | Debug và Release |
| 2 | Khởi chạy Mac Agent | ĐẠT | Chạy từ Applications, khoảng 71 MB RAM, 0% CPU lúc nghỉ |
| 3 | Kết nối cùng Wi-Fi | ĐẠT | iPhone 13 Pro thật, không cáp: mở app 6 lần đều nối qua Wi-Fi trong khoảng 1 giây |
| 4 | Ghép đôi | ĐẠT | iPhone 13 Pro thật (iOS 18.5) đã ghép; sai PIN kiểm trên giả lập |
| 5 | Nhấn nút trên iPhone | MỘT PHẦN | Đạt trên giả lập |
| 6 | Mac thực hiện đúng lệnh | MỘT PHẦN | Mới xác nhận thật với HTTP |
| 7 | Phím tắt | CHƯA | Đã có quyền, chờ bấm thử trên iPhone |
| 8 | Gõ chữ Việt, Nhật, Anh | CHƯA | Đã có quyền, chờ thử |
| 9 | Mở ứng dụng | CHƯA | |
| 10 | Nhiều action | MỘT PHẦN | Hai HTTP thật trên giả lập; thứ tự kiểm ở bài tích hợp |
| 11 | Chuyển profile | MỘT PHẦN | Đạt trên giả lập |
| 12 | Chuyển trang | MỘT PHẦN | Đạt trên giả lập, gồm cả thư mục và xoay ngang |
| 13 | Tự lưu cấu hình | MỘT PHẦN | Đạt trên giả lập và bài tích hợp |
| 14 | Mất mạng, nối lại | MỘT PHẦN | Chỉ bài tích hợp, lệnh cũ không bị chạy lại |
| 15 | Đóng, mở lại app | MỘT PHẦN | Đạt trên giả lập |
| 16 | Bảo mật, quyền Accessibility | MỘT PHẦN | Bảo mật đạt ở bài tích hợp; đã có quyền trên Mac, app báo đúng cả hai trạng thái |

**Kết luận:** chưa đủ điều kiện nghiệm thu, vì chưa xác nhận lệnh điều khiển Mac từ iPhone thật.

Photoshop và DaVinci Resolve chưa thử phím trong ứng dụng. Lightroom Classic chưa cài trên máy nên không thử được. Màn hình sao lưu, xuất và nhập chưa được bấm thử, phần lõi đã đạt.

## Hiệu năng
Từ lúc nhận bấm tới lúc thực thi: trung vị 0,27 ms, p95 0,36 ms, **chỉ trong nội bộ máy**. Độ trễ khứ hồi trên app giả lập 1 đến 14 ms. Chưa đo qua Wi-Fi.

## Đèn RGB
Trên giả lập: đủ 6 chế độ, tuỳ chọn còn sau khi mở lại, đúng tai thỏ ở cả ba hướng xoay, nút vẫn chạy thật. CPU của app khi đèn chạy khoảng 0,01 giây mỗi 10 giây; bằng 0 khi app ở nền. **Chưa đo được** tốc độ khung hình và pin trên iPhone thật.

## Phím Resolve chưa xác nhận trong sách hướng dẫn
⌥S (serial), ⌥P (parallel), ⇧1–9 (đổi trang), ⌥⇧' (node sau).

## Chưa thử
Ghi phím tắt trên Mac, duyệt script, MIDI, AppleScript, Shortcuts, Shell, tự khởi động cùng macOS, khoá máy, ngủ, đổ Thùng rác.

## Tab Đang mở (2026-12-29)

Trình giả lập với Mac thật: chạm Finder thì macOS báo Finder lên trước. Bài `test6_RunningApps` đạt 1 lần, trượt 2 lần khi có người đang dùng Mac và app phía trước đổi lại trong 4 giây chờ. Đừng dùng Mac khi chạy bài này. Chưa có người xác nhận trên iPhone thật.

## Nói và Chụp (2026-12-29)

Đạt: ghép chữ qua quãng ngừng, gửi chữ và ảnh 2 MB qua kênh mã hoá, từ chối ảnh quá lớn, thao tác trên giao diện giả lập. Chưa thử: mic, nhận dạng tiếng Việt, camera trên iPhone thật, và gõ hoặc dán thật vào ứng dụng trên Mac.

## Nhiều đường kết nối (2026-12-29)

iPhone 13 Pro thật, ép dùng riêng từng đường: Wi-Fi đạt, cáp USB đạt. Địa chỉ đã nhớ: đạt trong bài kiểm thử tự động, chưa thử trên iPhone. Trực tiếp hai máy: chưa thử, cần mở lại NN Deck trên Mac. Mac tắt NN Deck: app báo đúng lý do và tự nối lại khi mở (kiểm thử tự động).

## Tab Trợ lý (2026-12-29)

Mô phỏng: giờ, thời tiết, số liệu Mac, lưu lượng đạt. Đọc tệp lưu lượng có kiểm thử tự động. Chưa thử: truyền cửa sổ Claude, chạm, cuộn, gõ vào Claude (cần quyền Ghi màn hình).

## Ứng dụng, phím tắt, trợ lý nói chuyện (2026-12-29)

Đạt trên mô phỏng với Mac thật: 137 ứng dụng, tìm kiếm, bố cục mới, trò chuyện bằng chữ và nhớ ngữ cảnh. Lệnh claude chỉ thử bằng lệnh giả. Chưa thử: giọng nói hai chiều, chen lời, Siri, đọc menu của app thật (cần bản Mac mới đang chạy với quyền Accessibility).
