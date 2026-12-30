# Lịch sử thay đổi

## Đổi tên thành NN Deck (2026-12-30)
- Tên cũ là DeckLink Pro. Mã app, thư mục dữ liệu và giao thức giữ tên cũ để không mất ghép đôi và các phím đã tạo.

## Phím tuỳ chỉnh và thanh công cụ (2026-12-30)
- Cài đặt có mục Phím tuỳ chỉnh: xem mọi phím của một profile, tạo phím mới, gán chức năng và hình đại diện.
- Hình đại diện lấy từ thư viện ảnh (kéo và phóng để căn), biểu tượng, logo ứng dụng, emoji hoặc chỉ chữ. Logo PNG nền trong giữ nguyên hình.
- Bỏ nút Nói và Chụp. Nút Phím tắt (⌘) chuyển lên cạnh bút chì, phím khi máy dọc to thêm.
- Thanh bên phải khi máy ngang chỉ còn: đổi profile, trang, phím tắt.

## Màn hình nghỉ (2026-12-30)
- Không chạm 30 giây (chỉnh được) thì trình chiếu ảnh tự chọn hoặc album Mục yêu thích, kèm đồng hồ. Chạm hoặc đưa tay lại gần thì về đúng chỗ đang dùng.
- Nhận tay bằng cảm biến gần; có thể bật thêm camera trước để nhận từ xa hơn và khi máy ngang.
- Chỉnh trong Cài đặt, mục Màn hình nghỉ.

## iPhone 18 Pro (2026-12-30)
- Máy có Dynamic Island: khi dọc, thanh trên nằm hai bên đảo nên phím to hơn khoảng 10%; khi ngang, thanh tab sát đảo hơn. iPhone 13 Pro giữ nguyên.
- Chuyển động trong app được chạy tới 120 Hz trên màn hình ProMotion.

## Giao diện RGB Neon (2026-12-29)
- Viền đèn RGB chạy theo đúng chu vi màn hình, vòng quanh tai thỏ, đúng cả khi xoay ngang hai chiều.
- Sáu chế độ: Cầu vồng, Nhịp thở, Một màu, Hai màu, Phản ứng, Tắt. Chỉnh tốc độ, hướng, độ sáng, quầng sáng, độ dày, màu; tự lưu.
- Nút kính tối viền neon theo màu riêng, bừng sáng khi bấm. Chiều ngang nút rộng hơn.
- Thanh dưới: Deck, Profile, Yêu thích, Cài đặt. Đổi profile vẫn chỉ một chạm.
- Giao diện ngang riêng: lưới dùng hết chiều cao, các tab và nút Nói, Phím tắt, Chụp nằm ở hai bên. Xoay máy không đóng bảng đang mở.
- Khi có bản mới trên Mac, iPhone và Mac hiện nút Khởi động lại NN Deck.
- Trợ lý chạy trên Mac không còn chen chữ Trung hay chữ Nga vào câu tiếng Việt.
- Phím logo lớn: logo thật của ứng dụng phủ kín phím, không hiện tên (bật lại trong Cài đặt, mục Giao diện). Lệnh không có biểu tượng rõ nghĩa thì dùng chữ lớn làm hình.
- Trợ lý nói chuyện rảnh tay bằng tiếng Việt, chen lời được, làm việc trên Mac, mở bằng Siri. Bộ não là Ollama trên Mac hoặc Claude nếu lệnh claude đã đăng nhập.
- Tab Ứng dụng hiện mọi app cài trên Mac, có tìm kiếm và nhóm hay dùng.
- Nút Phím tắt: đọc phím tắt thật từ menu của app đang mở, giữ để ghim lên Deck.
- Xếp lại các profile mẫu chưa sửa: nút hay bấm ở hàng dưới, nút cặp ở hai bên, nút hiếm hoặc nguy hiểm ở hàng trên.
- Tab Trợ lý: giờ, ngày, thời tiết theo vị trí gần đúng (Open-Meteo), CPU, bộ nhớ, nhiệt độ chip, lưu lượng Claude và Codex đọc từ tệp trên Mac, và màn hình Claude thu nhỏ có thể chạm, cuộn, nói.
- Nối tới Mac qua bốn đường thử gần như cùng lúc: Wi-Fi, địa chỉ đã nhớ, trực tiếp hai máy, cáp USB. App ghi rõ đường đang dùng và lý do khi mất kết nối.
- Nút Nói (gõ lời nói vào Mac) và nút Chụp (dán ảnh vào Mac).
- Tab Đang mở trên iPhone: app đang chạy trên Mac, tự cập nhật, chạm để chuyển.
- Profile ỨNG DỤNG: 15 app dùng nhiều nhất trên Mac này, biểu tượng thật của từng app.
- Profile TAB: chuyển, mở, đóng tab ngay trên deck.
- Rút cáp hoặc mất mạng thì nối lại ngay bằng đường khác; nhật ký chẩn đoán được giữ qua các lần mở app.
- iPhone ưu tiên Wi-Fi khi đang cắm cáp, không lưu địa chỉ mạng USB.
- App Mac mở cửa sổ khi bấm vào, không chạy hai bản cùng lúc.

## 1.0.0, bản thử (2026-12-29)
- Bản đầu, viết mới bằng Swift: Mac Agent, app iPhone, lõi dùng chung.
- Ghép đôi bằng PIN, mã hoá, thu hồi thiết bị, tự nối lại.
- Lưới 3×5 tuỳ chỉnh, 8 profile mẫu, trang, thư mục, trình sửa nút, nhiều action.
- Sao lưu, xuất, nhập JSON, khôi phục, đồng bộ hai chiều.
- 39 bài kiểm thử lõi và 4 bài kiểm thử giao diện.
