# Hướng dẫn cài NN Deck

Dành cho người mới, không cần biết lập trình. Bạn sẽ cài hai phần: một app trên Mac và một app trên iPhone. Làm lần lượt từ trên xuống.

Hiện chưa có bản cài sẵn. Máy của bạn sẽ tự tạo app từ mã nguồn bằng Xcode, công cụ miễn phí của Apple.

## Cần chuẩn bị

- Mac chạy macOS 14 trở lên và cài được Xcode bản mới. App được thử với **Xcode 27.3**; bản cũ hơn chưa được thử.
- iPhone chạy iOS 17 trở lên và một sợi cáp nối với Mac.
- Một tài khoản Apple. Tài khoản miễn phí dùng được, nhưng app iPhone phải cài lại **7 ngày một lần** (xem [Khi app iPhone hết hạn](#khi-app-iphone-hết-hạn)).
- Mac và iPhone dùng chung một mạng Wi-Fi.

## Bước 1. Cài Xcode

1. Mở **App Store** trên Mac, tìm **Xcode** và cài. Tệp rất lớn nên có thể tải lâu.
2. Mở Xcode một lần và đồng ý điều khoản. Khi được hỏi cài thêm nền tảng nào, chọn **iOS**.

## Bước 2. Tải NN Deck

1. Mở trang [github.com/leduynhat0604/nn-deck](https://github.com/leduynhat0604/nn-deck).
2. Bấm nút **Code** màu xanh, chọn **Download ZIP**.
3. Mở tệp ZIP vừa tải. Bạn sẽ có thư mục `nn-deck-main`.

Nếu trang báo **404**, kho đang ở chế độ riêng tư. Hãy nhờ chủ kho mời tài khoản GitHub của bạn, chấp nhận lời mời rồi đăng nhập và mở lại trang.

## Bước 3. Cài app trên Mac

1. Mở **Terminal** (nhấn ⌘ và phím cách, gõ `Terminal`, nhấn Return).
2. Gõ `cd`, thêm một dấu cách, kéo thư mục `nn-deck-main` thả vào cửa sổ Terminal, rồi nhấn Return.
3. Dán dòng dưới đây và nhấn Return:

```bash
zsh Tools/cai-mac.sh
```

4. Chờ tới khi hiện chữ **Xong**. Nếu macOS hỏi quyền dùng khoá ký "Apple Development", đó là để ký app bằng tài khoản của bạn.
5. Mở **NN Deck** trong thư mục Ứng dụng. Nếu macOS hỏi có cho nhận kết nối đến không, chọn **Cho phép**.
6. Trong mục **Tổng quan**, bấm **Cấp quyền…** rồi bật NN Deck trong danh sách Trợ năng (Accessibility). Thiếu quyền này, phím tắt và gõ chữ không chạy.
7. Nên bật **Tự khởi động cùng macOS**. iPhone chỉ điều khiển được khi app này đang mở.

## Bước 4. Cài app trên iPhone

**Chuẩn bị trong Xcode**

1. Mở tệp `NNDeck.xcodeproj` trong thư mục `nn-deck-main`.
2. Vào menu **Xcode › Settings… › Accounts** (hoặc Apple Accounts), thêm tài khoản Apple của bạn.
3. Ở cột trái, bấm **NNDeck** trên cùng. Trong danh sách **Targets**, chọn **NNDeck**, rồi mở thẻ **Signing & Capabilities**.
4. Ở **Team**, chọn tên của bạn.
5. Ở **Bundle Identifier**, đổi `com.duynhat.decklink.phone` thành một tên riêng, ví dụ `com.tencuaban.nndeck`. Bước này bắt buộc, vì tên cũ gắn với tài khoản của tác giả.

**Cài lên máy**

1. Cắm iPhone vào Mac, mở khoá và chọn **Tin cậy**.
2. Trên thanh phía trên của Xcode, chọn **NNDeck**, rồi chọn iPhone của bạn.
3. Bật **Chế độ nhà phát triển** trên iPhone: **Cài đặt › Quyền riêng tư & Bảo mật › Chế độ nhà phát triển**. Máy sẽ khởi động lại. Nếu chưa thấy mục này, hãy cắm máy và mở Xcode trước.
4. Bấm nút **▶** trong Xcode và chờ app được cài.
5. Nếu iPhone báo nhà phát triển chưa được tin cậy, vào **Cài đặt › Cài đặt chung › VPN & Quản lý thiết bị**, chọn tài khoản của bạn, bấm **Tin cậy**, rồi mở lại app.
6. Khi app hỏi quyền **Mạng cục bộ**, chọn **Cho phép**. Cài xong bạn có thể rút cáp.

## Bước 5. Ghép iPhone với Mac

1. Trên Mac, trong NN Deck, bấm **Ghép thiết bị mới…**. Mac hiện một mã 6 số.
2. Trên iPhone, mở NN Deck, chạm tên máy Mac và nhập mã đó.
3. Thử chạm một phím. Viền xanh nghĩa là Mac đã làm xong.

Mã hết hạn sau 3 phút hoặc sau 5 lần nhập sai. Khi đó hãy tạo mã khác.

Cách dùng hằng ngày nằm trong [Hướng dẫn sử dụng](USER_GUIDE.md).

## Khi app iPhone hết hạn

Với tài khoản Apple miễn phí, sau 7 ngày app sẽ không mở được nữa. Cắm iPhone vào Mac, mở lại `NNDeck.xcodeproj` và bấm **▶**. Đừng xoá app trước, vì cài đè sẽ giữ lại ghép đôi và các cài đặt trên iPhone. Các phím bạn đã tạo được lưu trên Mac nên không mất.

Tài khoản miễn phí cài được tối đa 3 app kiểu này trên một iPhone. Tài khoản Apple Developer trả phí dùng được một năm mỗi lần cài.

## Cập nhật bản mới

1. Tải lại ZIP như Bước 2.
2. Thoát NN Deck trên Mac (⌘Q), rồi làm lại Bước 3.
3. Làm lại Bước 4 với **đúng Bundle Identifier đã đặt lần trước**. Nếu đặt tên khác, iPhone sẽ có hai app.

Nếu trên Mac bạn chưa từng thêm tài khoản Apple vào Xcode, app Mac chỉ được ký tạm. Khi đó sau mỗi lần cập nhật, có thể phải cấp lại quyền Trợ năng: xoá NN Deck khỏi danh sách rồi thêm lại.

## Khi gặp trục trặc

| Hiện tượng | Cách xử lý |
|---|---|
| Terminal báo chưa dùng được Xcode | Mở Xcode một lần. Vẫn lỗi thì chạy `sudo xcode-select -s /Applications/Xcode.app` |
| Terminal báo NN Deck đang mở | Thoát app bằng ⌘Q rồi chạy lại |
| Xcode báo "Failed to register bundle identifier" | Đổi Bundle Identifier thành tên khác, chưa ai dùng |
| Xcode báo iOS chưa được cài hoặc không hỗ trợ iPhone | Vào **Xcode › Settings › Components** cài iOS, hoặc cập nhật Xcode |
| iPhone không thấy Mac | Kiểm tra hai máy cùng Wi-Fi, NN Deck đang mở, và quyền Mạng cục bộ trên iPhone |
| Vẫn không thấy Mac | Bấm **Nhập địa chỉ IP** trên iPhone. Địa chỉ nằm trong mục Tổng quan trên Mac |
| Đã lỡ chặn kết nối đến | **Cài đặt hệ thống › Mạng › Tường lửa › Tuỳ chọn**, cho phép NN Deck |
| Phím báo thiếu quyền | Cấp quyền Trợ năng như Bước 3. Đã bật mà vẫn báo thì tắt rồi bật lại |

## Gỡ bỏ

Thoát NN Deck rồi kéo app từ thư mục Ứng dụng vào Thùng rác. Các phím đã lưu nằm ở `~/Library/Application Support/DeckLinkPro`; xoá thư mục này nếu bạn không cần nữa.
