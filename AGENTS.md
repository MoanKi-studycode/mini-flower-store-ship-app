# AGENTS.md — Luật & Ngữ cảnh cốt lõi cho AI Coding Agent (App Giao Hoa Gia Đình — Firebase Serverless)

**Trạng thái đặc tả:** **ĐÃ ĐỦ ĐIỀU KIỆN ĐÓNG GÓI**  
Tài liệu này là nguồn chuẩn duy nhất (Single Source of Truth) cho AI Coding Agent triển khai ứng dụng quản lý và giao đơn tiệm hoa gia đình. Không tự ý thêm VPS, Docker, PostgreSQL, Redis hay Web Admin.

---

## 1. Tech Stack Khóa Cứng (Firebase Blaze Free Tier + Flutter Android APK)

### 1.1. Công nghệ & Thư viện BẮT BUỘC dùng
| Phạm vi | Công nghệ & Thư viện bắt buộc |
| :--- | :--- |
| **Mobile App (Android — Cài `.apk` trực tiếp)** | **Flutter `3.24+`** (Dart `3.5+`), `flutter_riverpod`, `go_router`, `dio`, `geolocator`, `url_launcher` (mở Google Maps chỉ đường), `receive_sharing_intent` (nhận Share từ Zalo), `flutter_image_compress`, `image_picker`, `cached_network_image`, `connectivity_plus`, `shared_preferences`, `flutter_map` + `latlong2` (dùng nền tile **Goong Map**) |
| **Cloud Backend (Firebase Blaze — đặt Budget Alert $1)** | **Firebase**: `firebase_core`, `firebase_auth`, `cloud_firestore` (Offline Persistence mặc định trên Android + TTL Policy 15 ngày), `firebase_storage` (Bucket Lifecycle Rule xóa `orders/` sau 15 ngày), `firebase_messaging` (FCM) |
| **Cloud Functions v2 (TypeScript, Node.js 22)** | 2 triggers gọn nhẹ trong `functions/src/index.ts`: (1) `notifyNewOrder` (`onDocumentCreated`), (2) `notifyOrderChangedWhileDelivering` (`onDocumentUpdated` — bắn cảnh báo đỏ khi sửa băng chữ / hủy đơn lúc đang giao) |
| **Bản đồ & Tìm địa chỉ VN** | **Goong Map API** (Tile hiển thị trên `flutter_map` + `Place Autocomplete` + `Place Detail`). Key truyền qua `--dart-define=GOONG_API_KEY=...` khi build `.apk` |
| **Testing & Lint** | Flutter: `flutter_test`, `mocktail`, `flutter_lints`. Cloud Functions: `vitest`, `eslint` |

### 1.2. Công nghệ & Hành vi CẤM DÙNG
* **CẤM** thêm VPS, Docker, Node.js Express/Fastify server, PostgreSQL, SQLite Drift, Redis, OpenRouteService, hay React Web Admin.
* **CẤM** thêm chế độ Ngày lễ riêng hoặc tính năng báo ngập (chỉ dùng 1 luồng: tích chọn đơn trong danh sách chờ → sắp **Gần → Xa** → mở Google Maps tự né kẹt xe).
* **CẤM** khai báo `ACCESS_BACKGROUND_LOCATION` trong `AndroidManifest.xml`.
* **CẤM** commit `GOONG_API_KEY` hoặc file `.env` chứa secret vào Git (chỉ đọc qua `const String.fromEnvironment('GOONG_API_KEY')`).
* **CẤM** dùng `double` cho tiền VND (bắt buộc `int`) hoặc upload ảnh chưa nén `<= 250KB`.

---

## 2. Cấu trúc Thư mục Dự án Chuẩn

```text
flower-ship-app/
├── AGENTS.md
├── ARCHITECTURE.md
├── PRD.md
├── IMPLEMENTATION_PLAN.md
├── firebase.json
├── firestore.rules
├── firestore.indexes.json
├── storage.rules
├── storage-lifecycle.json              # GCS Lifecycle Rule: xóa orders/ sau 15 ngày
├── functions/                          # 2 Cloud Functions bắn FCM Push
│   ├── package.json
│   ├── tsconfig.json
│   └── src/
│       └── index.ts                    # notifyNewOrder + notifyOrderChangedWhileDelivering
└── app/                                # Flutter Android App (build .apk cài trực tiếp)
    ├── android/app/src/main/AndroidManifest.xml
    └── lib/
        ├── main.dart
        ├── core/
        │   ├── config/app_env.dart     # Đọc GOONG_API_KEY từ --dart-define
        │   ├── firebase/               # Firebase init + Firestore Offline Persistence
        │   ├── location/               # geolocator + nearest_neighbor.dart (Gần -> Xa)
        │   ├── zalo/                   # zalo_parser.dart + url_allowlist_guard.dart
        │   ├── geo_search/             # goong_places_service.dart
        │   ├── media/                  # image_compressor.dart + pending_upload_queue.dart
        │   └── navigation/             # gmaps_launcher.dart (mở Google Maps theo lat,lng)
        └── features/
            ├── auth/                   # SĐT + Mật khẩu -> <phone>@shop.local
            ├── create_order/           # Lên đơn 15s + Sửa/Hủy đơn + Share Zalo + Ảnh mẫu hoa
            ├── order_list/             # Danh sách chờ có Checkbox tích chọn nhiều đơn
            ├── delivery_map/           # Bản đồ Goong + Tuyến Gần -> Xa + Cảnh báo đỏ + POD
            └── saved_places/           # Kho SĐT & tọa độ khách quen / địa điểm hay giao
```

---

## 3. Coding Conventions & Quy tắc Bắt buộc

* **Đặt tên:** File Dart `snake_case.dart`; biến/hàm & trường Firestore `camelCase`.
* **UI thân thiện người lớn tuổi:** Font nội dung chính `>= 16sp`, nút thao tác `>= 48dp`, phân biệt màu rõ cho 4 loại hoa (`BOUQUET`, `BASKET`, `STAND`, `WREATH`).
* **Ràng buộc Online khi nhận đơn:** `claimOrdersForDelivery()` dùng `FirebaseFirestore.instance.runTransaction()` nên **bắt buộc có mạng**; nếu offline phải hiện thông báo *"Cần có mạng để nhận đơn, tránh giao trùng với người nhà"*. Sau khi nhận xong, toàn bộ luồng xem đơn/chỉ đường/chụp POD hoạt động Offline bình thường.
* **Hàng đợi ảnh POD Offline:** Lưu đường dẫn ảnh POD cục bộ + `orderId` vào `SharedPreferences` khi mất mạng; dùng `connectivity_plus` tự upload lên Storage và cập nhật `podPhotoUrl` ngay khi có mạng lại.
* **Sắp lại Gần → Xa khi mở lại app:** Khi shipper tắt/mở lại app giữa chuyến (`status == 'DELIVERING'`), `delivery_map` tự lấy GPS mới nhất để sắp xếp lại thứ tự **Gần → Xa** cho các đơn còn lại.
* **Bảo mật link Zalo (`url_allowlist_guard.dart`):** Chỉ cho phép hostname thuộc `maps.app.goo.gl`, `goo.gl`, `maps.google.com`, `www.google.com`, manual redirect tối đa 3 hop, timeout `3000ms`.

---

## 4. Quy trình Làm việc của AI Coding Agent

1. Đối chiếu `ARCHITECTURE.md` và `PRD.md` trước khi triển khai từng bước trong `IMPLEMENTATION_PLAN.md`.
2. Chỉ đánh dấu `[x]` sau khi chạy pass:
   * Flutter: `flutter analyze && flutter test`.
   * Cloud Functions: `npm run build && npm test`.
3. Bắt buộc có Unit Test cho: `zalo_parser.dart`, `url_allowlist_guard.dart`, `nearest_neighbor.dart`, logic `expireAt = +15 days`, và trigger `notifyOrderChangedWhileDelivering`.
