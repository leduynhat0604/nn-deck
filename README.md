# NN Deck

Biến iPhone thành bảng phím điều khiển cho Mac qua Wi-Fi nội bộ. Gồm hai phần viết bằng Swift gốc, không dùng thư viện bên ngoài và không cần máy chủ trên mạng:

- **App Mac**: chạy ở thanh menu, nhận lệnh và thực hiện trên máy.
- **App iPhone** (iOS 17 trở lên): lưới nút, profile, trang, thư mục, trình sửa nút.

![NN Deck trên iPhone xoay ngang](docs/iphone-ngang.jpg)

## Tải và cài

Xem **[Hướng dẫn cài từng bước](INSTALLATION.md)**, viết cho người chưa từng dùng Xcode. Tóm tắt:

1. Cài Xcode từ App Store.
2. Bấm **Code › Download ZIP** trên trang này rồi mở tệp ZIP.
3. Trên Mac: mở Terminal trong thư mục đó, chạy `zsh Tools/cai-mac.sh`.
4. Trên iPhone: mở `NNDeck.xcodeproj`, chọn tài khoản Apple của bạn, đổi Bundle Identifier, bấm ▶.
5. Ghép hai máy bằng mã 6 số.

Dùng tài khoản Apple miễn phí được, nhưng app iPhone phải cài lại 7 ngày một lần.

## Tài liệu

| Tài liệu | Nội dung |
|---|---|
| [INSTALLATION.md](INSTALLATION.md) | Tải, cài lên Mac và iPhone, ghép đôi, cập nhật, xử lý trục trặc |
| [USER_GUIDE.md](USER_GUIDE.md) | Cách dùng hằng ngày |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Cấu trúc mã, giao thức, bảo mật |
| [TEST_REPORT.md](TEST_REPORT.md) | Những gì đã và chưa được kiểm chứng |
| [CHANGELOG.md](CHANGELOG.md) | Lịch sử thay đổi |

**Tình trạng 1.0.0 (bản thử):** đã kết nối qua Wi-Fi với iPhone thật. Nhiều chức năng khác, nhất là phím tắt trong từng ứng dụng, mới được kiểm trên máy giả lập. Chi tiết trong [TEST_REPORT.md](TEST_REPORT.md).

Dự án cá nhân, không liên quan tới Apple, Blackmagic Design, Adobe, Elgato hay hãng nào khác. Tên và logo ứng dụng thuộc về chủ sở hữu của chúng.
