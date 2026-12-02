# IMPLEMENTATION_PLAN.md — Lộ trình Triển khai (Firebase Blaze + Flutter Android APK)

**Trạng thái:** **ĐÃ ĐỦ ĐIỀU KIỆN ĐÓNG GÓI**  
Thực hiện tuần tự từ Phase 0 đến Phase 4. Đánh dấu `[x]` sau khi pass toàn bộ lệnh kiểm tra của từng Phase.

---

## Phase 0: Thiết lập Firebase Blaze, Budget Alert $1 & Quy tắc 15 Ngày
- [ ] Tạo dự án Firebase, nâng lên gói **Blaze** và đặt **Google Cloud Billing Budget Alert = $1/tháng**.
- [ ] Bật **Authentication (Email/Password)**, **Cloud Firestore**, **Firebase Storage**, **Cloud Messaging**.
- [ ] Tạo `firestore.rules`, `firestore.indexes.json` (`status + scheduledAt`, `assignedTo + status + scheduledAt`), `storage.rules` (`image/*`, `<= 500KB`).
- [ ] Tạo `storage-lifecycle.json` (xóa prefix `orders/` sau `15` ngày) và áp dụng lên Storage bucket.
- [ ] Bật **Firestore TTL Policy** cho collection `orders` trên trường `expireAt`.
- [ ] Tạo tài khoản Auth cho thành viên gia đình (`<phone>@shop.local`) và thêm document vào `family_members`.
- [ ] **Verify Phase 0:** Deploy `firebase deploy --only firestore,storage` thành công.

---

## Phase 1: Cloud Functions Thông báo Đơn mới & Cảnh báo Đỏ Sửa/Hủy (`functions/`)
- [ ] Khởi tạo `functions/` (TypeScript, Node.js 22, Firebase Functions v2).
- [ ] Viết trigger `notifyNewOrder` (`onDocumentCreated('orders/{orderId}')`) bắn FCM báo đơn mới kèm loại hoa, giờ giao, địa chỉ và băng chữ.
- [ ] Viết trigger `notifyOrderChangedWhileDelivering` (`onDocumentUpdated('orders/{orderId}')`): khi đơn đang `DELIVERING` bị hủy hoặc đổi `bannerText`/`addressText`/`scheduledAt`, bắn FCM ưu tiên cao (kèm âm báo khẩn) tới máy `assignedTo`.
- [ ] **Verify Phase 1:** Chạy `npm run build && npm test` (Unit Test cho cả 2 trigger) và `firebase deploy --only functions`.

---

## Phase 2: Flutter Core — Goong Map, Offline, Zalo Parser & Sắp Xếp Gần → Xa
- [ ] Khởi tạo `app/` Flutter Android + `flutterfire configure`, bật Firestore Offline Persistence (`persistenceEnabled: true`).
- [ ] Tạo `core/config/app_env.dart` đọc `GOONG_API_KEY` từ `String.fromEnvironment('GOONG_API_KEY')` (không lưu key trong repo).
- [ ] Cấu hình `AndroidManifest.xml`: `<intent-filter>` cho `ACTION_SEND` (`text/plain`) từ Zalo; chỉ khai báo Foreground Location (`ACCESS_FINE_LOCATION`), **không** khai báo `ACCESS_BACKGROUND_LOCATION`.
- [ ] Viết `core/zalo/url_allowlist_guard.dart` và `core/zalo/zalo_parser.dart` (tách SĐT, mở rộng `maps.app.goo.gl` tối đa 3 hop/3s, trích xuất `{ lat, lng }` theo thứ tự `!3d!4d` → `q=/ll=` → `@lat,lng`).
- [ ] Viết `core/geo_search/goong_places_service.dart` (tìm kết hợp `saved_places` + Goong Place Autocomplete/Detail).
- [ ] Viết `core/location/nearest_neighbor.dart` (Haversine + Nearest Neighbor sắp **Gần → Xa** từ GPS hiện tại) và `core/navigation/gmaps_launcher.dart` (`google.navigation:q=lat,lng`).
- [ ] Viết `core/media/image_compressor.dart` (`<= 250KB`) và `core/media/pending_upload_queue.dart` (hàng đợi upload ảnh POD khi mất sóng + tự đồng bộ qua `connectivity_plus`).
- [ ] **Verify Phase 2:** Pass 100% Unit Tests (`flutter test`) cho `zalo_parser`, `url_allowlist_guard`, `nearest_neighbor` và logic `expireAt = +15 days`.

---

## Phase 3: Giao diện Flutter Android (Chữ to `>= 16sp`, Nền Goong Map)
- [ ] Màn hình **Đăng nhập (`features/auth`)**: SĐT + Mật khẩu (`<phone>@shop.local`), lưu FCM token vào `family_members/{uid}` và subscribe topic `family_shippers`.
- [ ] Màn hình **Tạo / Sửa / Hủy đơn (`features/create_order`)**:
  - Chip chọn 4 loại hoa (`Bông lẻ/Bó`, `Lẵng`, `Đôn`, `Vòng hoa lớn`), ô băng chữ, chụp ảnh mẫu hoa (`<= 250KB`).
  - Chọn mốc giờ giao (`Giao ngay`, `+15p`, `+30p`, `Sáng sớm`, `Chọn giờ`), thanh toán (`Đã CK` / `Thu tiền mặt`).
  - Tự điền từ **Share Zalo**, tìm địa chỉ Goong hoặc chọn từ `saved_places` + bản đồ mini Goong kiểm tra ghim.
  - Hỗ trợ **Sửa băng chữ/thông tin** hoặc **Hủy đơn (kèm lý do)** kể cả khi đơn đang `DELIVERING`.
- [ ] Màn hình **Danh sách đơn chờ (`features/order_list`)**:
  - Stream realtime `status == 'PENDING'` (sắp theo `scheduledAt ASC`), có ảnh mẫu hoa, nhãn màu loại hoa, băng chữ và **Checkbox tích chọn nhiều đơn**.
  - Nút lớn **"Bắt đầu giao (Gần → Xa)"**: kiểm tra có mạng → chạy Firestore Transaction khóa đơn tránh nhận trùng.
- [ ] Màn hình **Bản đồ & Chuyến đang giao (`features/delivery_map`)**:
  - Hiển thị nền **Goong Map** + ghim đánh số `1, 2, 3...` theo thứ tự **Gần → Xa** (tự sắp lại từ GPS mới nhất mỗi lần mở lại app).
  - Hiển thị **banner cảnh báo đỏ** nổi bật nếu đơn vừa bị sửa băng chữ hoặc bị hủy giữa chừng.
  - Nút **"Chỉ đường"** (mở Google Maps), nút **"Đã giao xong"** (chụp ảnh POD + tùy chọn chốt tọa độ cửa nhà vào `saved_places`), và nút **"Trả lại danh sách chờ"**.
- [ ] Màn hình **Kho địa điểm quen (`features/saved_places`)**: tra cứu, sửa, xóa SĐT & tọa độ khách quen.
- [ ] **Verify Phase 3:** Chạy `flutter analyze && flutter test` không lỗi.

---

## Phase 4: Kiểm thử Thực Tế & Build File `.apk` Cài Cho Gia Đình
- [ ] Test toàn trình trên 2 máy Android thật:
  1. Share vị trí Zalo → tạo đơn vòng hoa + băng chữ + ảnh mẫu hoa → máy người nhà đổ chuông FCM.
  2. Tắt mạng bấm nhận đơn → báo cần có mạng; bật mạng 2 máy cùng bấm 1 đơn → Transaction chặn nhận trùng.
  3. Đang `DELIVERING`, người bán sửa băng chữ hoặc hủy đơn → máy shipper nổ chuông cảnh báo đỏ + hiện banner đỏ.
  4. Tích chọn 3 đơn → kiểm tra tuyến **Gần → Xa** trên Goong Map → mở Google Maps chỉ đường.
  5. Bật chế độ máy bay → xem lại ảnh mẫu hoa/băng chữ → chụp ảnh POD & bấm **Đã giao** → bật mạng lại xác nhận ảnh tự upload và đồng bộ `DELIVERED`.
- [ ] Build file `.apk` phát hành nội bộ: `flutter build apk --release --dart-define=GOONG_API_KEY=<key>` và cài trực tiếp lên điện thoại Bố, Anh và Bạn.