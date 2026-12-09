# Giao Hoa Gia Đình (`mini-flower-store-ship-app`)

![Platform](https://img.shields.io/badge/Platform-Android%20APK-3DDC84?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.24%2B%20%7C%20Dart%203.5%2B-02569B?logo=flutter&logoColor=white)
![Backend](https://img.shields.io/badge/Backend-Firebase%20Serverless%20(Blaze%20Free%20Tier)-FFCA28?logo=firebase&logoColor=black)
![Cloud Functions](https://img.shields.io/badge/Cloud%20Functions%20v2-Node.js%2022%20%7C%20TypeScript-3178C6?logo=typescript&logoColor=white)
![Tests](https://img.shields.io/badge/Automated%20Tests-292%20Passing%20(231%20Flutter%20%2B%2061%20Functions)-2E7D32)

Ứng dụng Android nội bộ (cài trực tiếp qua file `.apk`, không tốn phí Google Play) giúp tiệm hoa gia đình **lên đơn trong 15 giây từ Zalo**, **nhận đơn chống giao trùng bằng Firestore Transaction**, **sắp tuyến Gần → Xa trên nền Goong Map**, **bắn cảnh báo đỏ tức thì khi sửa băng chữ hoặc hủy đơn giữa chừng**, và **giao hàng + chụp ảnh bằng chứng (POD) ổn định ngay cả khi mất sóng 4G**.

Toàn bộ backend vận hành theo kiến trúc **Firebase Serverless (Blaze Free Tier + Google Cloud Billing Budget Alert `$1/tháng`)** — không cần thuê VPS, Docker hay duy trì server riêng.

---

## Mục lục

- [Bài toán & Tính năng cốt lõi](#bài-toán--tính-năng-cốt-lõi)
- [Kiến trúc hệ thống](#kiến-trúc-hệ-thống)
- [Tech Stack](#tech-stack)
- [Cấu trúc thư mục](#cấu-trúc-thư-mục)
- [Cài đặt & Chạy ứng dụng](#cài-đặt--chạy-ứng-dụng)
- [Build file `.apk` phát hành nội bộ](#build-file-apk-phát-hành-nội-bộ)
- [Kiểm thử tự động](#kiểm-thử-tự-động)
- [Checklist kiểm thử thực tế trên 2 máy Android](#checklist-kiểm-thử-thực-tế-trên-2-máy-android)
- [Ảnh chụp màn hình (Screenshots)](#ảnh-chụp-màn-hình-screenshots)
- [Tài liệu tham khảo & Quy tắc bảo mật](#tài-liệu-tham-khảo--quy-tắc-bảo-mật)

---

## Bài toán & Tính năng cốt lõi

Các tiệm hoa gia đình thường gặp 4 vấn đề thực tế mỗi ngày: khách gửi địa chỉ lộn xộn qua Zalo, 2 người nhà dễ giao trùng một đơn, khách đột ngột đổi băng chữ hoặc hủy đơn lúc shipper đang trên đường, và người lớn tuổi khó thao tác các app giao hàng phức tạp.

| Tính năng | Giải pháp trong ứng dụng |
| :--- | :--- |
| **Lên đơn 15 giây & Share từ Zalo** | Chọn 4 loại hoa có màu phân biệt (`Bông lẻ/Bó`, `Lẵng`, `Đôn`, `Vòng hoa lớn`), nhập băng chữ, chụp ảnh mẫu hoa tự nén `<= 250KB` (WebP), nhận trực tiếp **Share từ Zalo (`ACTION_SEND`)**, giải mã link rút gọn Google Maps qua allowlist an toàn (tối đa 3 hop / `3000ms`), tìm địa chỉ kết hợp `saved_places` + Goong Map và chấm ghim tay 1 chạm. |
| **Nhận đơn chống trùng (Firestore Transaction)** | Danh sách chờ realtime (`status == 'PENDING'`, lọc `expireAt > now`, sắp theo `scheduledAt ASC`) với chữ to `>= 16sp`, nút chạm `>= 48dp` và Checkbox tích chọn nhiều đơn. Nút **"Bắt đầu giao (Gần → Xa)"** chặn ngay khi offline và dùng `FirebaseFirestore.instance.runTransaction()` khóa đơn sang `DELIVERING`, báo rõ tên người nhà nếu đơn đã bị nhận trùng. |
| **Tuyến Gần → Xa & Chỉ đường 1 chạm** | Thuật toán **Haversine + Nearest Neighbor** chạy hoàn toàn offline (`< 1ms`), đánh số ghim `1, 2, 3...` trên nền **Goong Map** (`flutter_map`), tự động tính lại từ GPS mới nhất mỗi khi mở lại app (`AppLifecycleState.resumed`), bấm **"Chỉ đường"** mở thẳng Google Maps theo `lat,lng`. |
| **Cảnh báo đỏ khẩn cấp khi đang giao** | Người bán được sửa băng chữ/địa chỉ/giờ giao hoặc hủy đơn (bắt buộc nhập lý do) kể cả khi đơn đang `DELIVERING`. Cloud Function `notifyOrderChangedWhileDelivering` bắn FCM ưu tiên cao vào kênh `urgent_order_alerts` (âm báo khẩn `USAGE_ALARM`, đèn LED đỏ `#D32F2F`, rung 3 nhịp) và hiện banner cảnh báo đỏ nổi bật ngay trên thẻ đơn. |
| **Offline-first & Tự dọn dữ liệu sau 15 ngày** | Bật Firestore Offline Persistence; mất sóng 4G vẫn xem ảnh mẫu, băng chữ, chỉ đường và bấm **"Đã giao xong"**. Ảnh POD được lưu vào hàng đợi cục bộ (`SharedPreferences` + `connectivity_plus`) và tự upload khi có mạng lại. Đơn hàng & ảnh tự xóa sau 15 ngày (Firestore TTL + Storage Lifecycle), còn **Kho địa điểm quen (`saved_places`)** được lưu lâu dài. |

---

## Kiến trúc hệ thống

```mermaid
flowchart LR
    subgraph Android["Flutter Android App (.apk cài trực tiếp)"]
        Z["Share từ Zalo (ACTION_SEND)\nAllowlist URL Guard + Zalo Parser"]
        UI1["Tạo / Sửa / Hủy đơn\nNén ảnh mẫu <= 250KB + Goong Search"]
        UI2["Danh sách đơn chờ\nCheckbox + Firestore Transaction"]
        UI3["Bản đồ Goong (flutter_map)\nNearest Neighbor Gần -> Xa\nCảnh báo đỏ + POD Offline Queue"]
        UI4["Kho địa điểm quen\nTra cứu không dấu + SĐT"]
    end

    subgraph Firebase["Firebase Serverless (Blaze Free Tier + Budget Alert $1)"]
        AUTH["Firebase Auth\nSĐT -> phone@shop.local"]
        FS[("Cloud Firestore\nRealtime + Offline Cache\nTTL 15 ngày trên orders")]
        ST[("Firebase Storage\nLifecycle xóa orders/ sau 15 ngày")]
        CF["Cloud Functions v2 (Node.js 22)\n1. notifyNewOrder\n2. notifyOrderChangedWhileDelivering"]
        FCM["Firebase Cloud Messaging\nKênh new_orders & urgent_order_alerts"]
    end

    subgraph External["Dịch vụ Bản đồ & Dẫn đường"]
        GOONG["Goong Map API\nMap Tiles + Autocomplete/Detail"]
        GMAPS["Google Maps App\nDẫn đường & né kẹt xe"]
    end

    Z --> UI1
    UI1 -->|"Autocomplete / Detail"| GOONG
    UI3 -->|"Map Tiles"| GOONG
    UI1 -->|"Lưu đơn (+15d expireAt)"| FS
    UI1 -->|"Upload flower.webp"| ST
    UI2 <-->|"Realtime & Transaction"| FS
    UI4 <-->|"CRUD lâu dài (No TTL)"| FS
    UI3 -->|"google.navigation:q=lat,lng"| GMAPS
    UI3 -->|"DELIVERED + podPhotoUrl"| FS
    UI3 -->|"Upload pod.webp khi có mạng"| ST
    FS -->|"onDocumentCreated / Updated"| CF
    CF -->|"High-priority Push"| FCM
    FCM -.->|"Chuông đơn mới / Âm báo đỏ"| Android
```

---

## Tech Stack

Các thư viện dưới đây được trích xuất trực tiếp từ [`app/pubspec.yaml`](app/pubspec.yaml) và [`functions/package.json`](functions/package.json):

### Mobile App (`app/` — Flutter & Dart)
| Nhóm | Thư viện / Công nghệ | Phiên bản (`pubspec.yaml`) | Vai trò |
| :--- | :--- | :--- | :--- |
| **Framework & UI** | Flutter SDK / Dart SDK, `material_ui` | Dart `>=3.5.0 <4.0.0`, `material_ui ^1.12.0` | Giao diện chữ to (`>= 16sp`), nút chạm `>= 48dp` |
| **State & Routing** | `flutter_riverpod`, `go_router` | `^3.5.0`, `^18.1.5` | Quản lý state phản ứng & phân nhánh Auth / Main |
| **Firebase Client** | `firebase_core`, `firebase_auth`, `cloud_firestore`, `firebase_storage`, `firebase_messaging` | `^5.2.0`, `^7.1.0`, `^7.2.0`, `^14.1.0`, `^17.1.0` | Auth nội bộ, Firestore realtime + offline cache, lưu ảnh & nhận FCM |
| **Bản đồ & GPS** | `flutter_map`, `latlong2`, `geolocator`, `url_launcher` | `^8.4.0`, `^0.10.1`, `^14.0.1`, `^6.3.3` | Nền tile Goong Map, GPS foreground, Nearest Neighbor & mở Google Maps |
| **Mạng & Offline** | `dio`, `connectivity_plus`, `shared_preferences` | `^5.11.1`, `^7.3.2`, `^2.5.6` | Gọi Goong API, giải mã link Zalo, hàng đợi upload ảnh POD offline |
| **Zalo & Hình ảnh** | `receive_sharing_intent`, `flutter_image_compress`, `image_picker`, `cached_network_image` | `^1.9.0`, `^2.5.1`, `^1.2.4`, `^4.1.1` | Nhận Share từ Zalo, chụp & nén ảnh `<= 250KB`, cache ảnh mẫu hoa |
| **Kiểm thử & Lint** | `flutter_test`, `mocktail`, `flutter_lints` | SDK, `^1.0.5`, `^6.0.0` | Unit/Widget tests & phân tích tĩnh nghiêm ngặt |

### Cloud Backend (`functions/` — Firebase Cloud Functions v2)
| Nhóm | Thư viện / Công nghệ | Phiên bản (`package.json`) | Vai trò |
| :--- | :--- | :--- | :--- |
| **Runtime & Ngôn ngữ** | Node.js `22`, TypeScript | `^5.7.3` | Viết 2 trigger `notifyNewOrder` & `notifyOrderChangedWhileDelivering` |
| **Firebase Admin & SDK** | `firebase-admin`, `firebase-functions` | `^13.0.0`, `^6.3.0` | Lắng nghe Firestore triggers & gửi FCM push ưu tiên cao |
| **Kiểm thử & Lint** | `vitest`, `eslint`, `typescript-eslint` | `^3.0.4`, `^9.19.0`, `^8.22.0` | Unit tests cho 2 Cloud Functions & kiểm tra chất lượng mã |

---

## Cấu trúc thư mục

```text
mini-flower-store-ship-app/
├── ARCHITECTURE.md                     # Đặc tả kiến trúc Firebase Serverless & schema Firestore
├── PRD.md                              # Yêu cầu nghiệp vụ, Use Cases & Acceptance Criteria
├── firebase.json                       # Cấu hình Firestore Rules/Indexes, Storage & Functions
├── firestore.rules                     # Quy tắc bảo mật Cloud Firestore
├── firestore.indexes.json              # Composite indexes (status+scheduledAt, assignedTo+status+scheduledAt)
├── docs/
│   └── FIREBASE_SETUP.md               # Hướng dẫn cấu hình Firebase Blaze, Budget Alert $1 & TTL 15 ngày
├── functions/                          # Cloud Functions v2 (TypeScript, Node.js 22)
│   ├── package.json
│   └── src/
│       ├── index.ts                    # Đăng ký notifyNewOrder & notifyOrderChangedWhileDelivering
│       ├── notify_new_order.ts         # Bắn FCM báo đơn mới tới assignedTo hoặc topic family_shippers
│       ├── notify_order_changed.ts     # Bắn cảnh báo đỏ khi sửa băng chữ/địa chỉ/giờ hoặc hủy lúc DELIVERING
│       ├── fcm.ts                      # Định dạng nội dung đẩy & dọn token hết hạn
│       └── constants.ts                # Khai báo region, kênh new_orders & urgent_order_alerts
└── app/                                # Flutter Android App (build .apk cài trực tiếp)
    ├── pubspec.yaml
    ├── android/
    │   └── app/
    │       ├── build.gradle.kts        # compileSdk 37, ProGuard, tự áp dụng google-services & key.properties
    │       ├── proguard-rules.pro      # Rule R8 giữ MainActivity, NotificationChannels & Flutter plugins
    │       └── src/main/
    │           ├── AndroidManifest.xml # Quyền foreground GPS, ACTION_SEND Zalo, không có background location
    │           └── kotlin/.../
    │               ├── MainActivity.kt
    │               └── NotificationChannels.kt # Kênh new_orders & urgent_order_alerts (âm báo khẩn)
    ├── lib/
    │   ├── main.dart                   # Khởi tạo Firebase, Zalo Share Intent & Foreground FCM alerts
    │   ├── core/
    │   │   ├── config/                 # app_env.dart đọc GOONG_API_KEY từ --dart-define
    │   │   ├── firebase/               # Bootstrap offline persistence, providers & notification channels
    │   │   ├── geo_search/             # goong_places_service.dart (ưu tiên saved_places + Goong API)
    │   │   ├── location/               # nearest_neighbor.dart (Haversine + Gần -> Xa offline)
    │   │   ├── media/                  # image_compressor.dart (<= 250KB) & pending_upload_queue.dart
    │   │   ├── models/                 # Order, FamilyMember, SavedPlace & bỏ dấu tiếng Việt
    │   │   ├── navigation/             # gmaps_launcher.dart (google.navigation:q=lat,lng + web fallback)
    │   │   ├── router/                 # go_router phân nhánh Auth / Main Shell
    │   │   ├── theme/                  # Material Theme chữ to >= 16sp & bảng màu 4 loại hoa
    │   │   └── zalo/                   # url_allowlist_guard.dart, zalo_parser.dart & share intent service
    │   └── features/
    │       ├── auth/                   # Đăng nhập SĐT + Mật khẩu, kiểm tra isActive & lưu FCM token
    │       ├── create_order/           # Lên đơn 15s, Sửa/Hủy (kể cả DELIVERING), Share Zalo & Goong mini-map
    │       ├── order_list/             # Danh sách chờ realtime, Checkbox & claimOrdersForDelivery Transaction
    │       ├── delivery_map/           # Goong Map đánh số 1,2,3..., cảnh báo đỏ, Google Maps & POD offline
    │       └── saved_places/           # Tra cứu không dấu/SĐT, thêm/sửa/xóa địa điểm quen (No TTL)
    └── test/                           # 231 Unit & Widget tests + kiểm tra tuân thủ AndroidManifest.xml
```

---

## Cài đặt & Chạy ứng dụng

### 1. Yêu cầu môi trường
- **Flutter SDK** `3.24+` (Dart `3.5+`) và **Android SDK** (có platform `android-37` cho `receive_sharing_intent`).
- **Node.js `22 LTS`** và **Firebase CLI** (`npm install -g firebase-tools`).
- API key từ [Goong Map Dashboard](https://account.goong.io/) (khuyến nghị giới hạn daily quota để tránh vượt gói miễn phí).

### 2. Thiết lập hạ tầng Firebase (lần đầu)
Thực hiện theo hướng dẫn chi tiết tại [`docs/FIREBASE_SETUP.md`](docs/FIREBASE_SETUP.md):
1. Tạo dự án Firebase trên gói **Blaze** và đặt **Google Cloud Billing Budget Alert = `$1/tháng`**.
2. Bật **Authentication (Email/Password)**, **Cloud Firestore**, **Firebase Storage** và **Cloud Messaging**.
3. Tạo tài khoản thành viên gia đình (`<phone>@shop.local`) và document tương ứng trong `family_members/{uid}` với `isActive: true`.
4. Bật **Firestore TTL Policy** trên trường `expireAt` của collection `orders` và áp dụng Storage Lifecycle xóa `orders/` sau 15 ngày.
5. Tải file `google-services.json` từ Firebase Console đặt vào `app/android/app/google-services.json` *(file này đã nằm trong `.gitignore`, tuyệt đối không commit lên Git)*.
6. Deploy Firestore Rules/Indexes và Cloud Functions *(cấu hình Storage Rules & Lifecycle 15 ngày theo hướng dẫn trong [`docs/FIREBASE_SETUP.md`](docs/FIREBASE_SETUP.md))*:
   ```bash
   cd functions
   npm ci
   npm run verify
   cd ..
   firebase deploy --only firestore,functions
   ```

### 3. Chạy app ở chế độ Debug
```bash
cd app
flutter pub get
flutter run --dart-define=GOONG_API_KEY=<YOUR_GOONG_API_KEY>
```

---

## Build file `.apk` phát hành nội bộ

> **Không commit `GOONG_API_KEY`, `google-services.json` hay file `.apk` lên Git.** Luôn truyền API key qua `--dart-define` lúc build.

### Build `.apk` phát hành cho máy gia đình
```bash
cd app
flutter pub get
flutter build apk --release --dart-define=GOONG_API_KEY=<YOUR_GOONG_API_KEY>
```

File đầu ra được tạo tại:
```text
app/build/app/outputs/flutter-apk/app-release.apk
```

### (Khuyến nghị) Ký `.apk` bằng keystore cố định
Để các bản cập nhật `.apk` sau này cài đè trực tiếp lên máy Bố/Anh mà **không cần gỡ app** (giữ nguyên hàng đợi ảnh POD offline), tạo file `app/android/key.properties` *(đã nằm trong `.gitignore`)*:
```properties
storePassword=<YOUR_STORE_PASSWORD>
keyPassword=<YOUR_KEY_PASSWORD>
keyAlias=<YOUR_KEY_ALIAS>
storeFile=<PATH_TO_YOUR_RELEASE_KEYSTORE_JKS>
```
`app/android/app/build.gradle.kts` sẽ tự động dùng keystore này khi tồn tại, hoặc fallback về chữ ký debug nếu chưa cấu hình.

---

## Kiểm thử tự động

### Flutter App (`app/`) — 231 tests
```bash
cd app
flutter analyze
flutter test
```
Bao phủ:
- Bảo mật & parsing: `url_allowlist_guard_test.dart`, `zalo_parser_test.dart`, `zalo_share_intent_service_test.dart`.
- Bản đồ, tuyến & media: `goong_places_service_test.dart`, `nearest_neighbor_test.dart`, `gmaps_launcher_test.dart`, `image_compressor_test.dart`, `pending_upload_queue_test.dart`.
- Nghiệp vụ & giao diện: `auth`, `create_order` (kể cả sửa/hủy `DELIVERING` & `expireAt = +15 ngày`), `order_list` (Transaction chống nhận trùng & chặn offline), `delivery_map` (Gần → Xa, cảnh báo đỏ, POD offline), `saved_places` (tìm không dấu + SĐT).
- Tuân thủ Android: `android_manifest_test.dart` xác minh **không chứa `ACCESS_BACKGROUND_LOCATION`**, có `ACTION_SEND`, đồng bộ ID kênh thông báo 4 lớp (`AndroidManifest.xml`, `NotificationChannels.kt`, Dart và `functions/src/constants.ts`) và cấu hình ProGuard.

### Cloud Functions (`functions/`) — 61 tests
```bash
cd functions
npm run verify
```
Chạy đủ `eslint`, `tsc --noEmit`, `tsc` build và `vitest run` cho `notifyNewOrder`, `notifyOrderChangedWhileDelivering` và bộ định dạng FCM.

---

## Checklist kiểm thử thực tế trên 2 máy Android

Trước khi đưa vào sử dụng chính thức tại tiệm hoa, cài `app-release.apk` lên **2 máy Android thật** (Máy A: Người bán, Máy B: Shipper) và kiểm tra đủ 5 kịch bản:

- [ ] **1. Share Zalo → Lên đơn 15s → Chuông đơn mới:**
  - Trên Máy A, chọn một tin nhắn chứa SĐT + link Google Maps từ Zalo → bấm **Chia sẻ** sang app **Giao Hoa** → xác nhận SĐT, địa chỉ và ghim Goong Map tự điền.
  - Chọn loại hoa (VD: `Vòng hoa lớn`), nhập băng chữ, chụp ảnh mẫu hoa, bấm lưu → kiểm tra Máy B đổ chuông FCM kênh `new_orders` đầy đủ loại hoa, giờ giao và băng chữ.
- [ ] **2. Chặn nhận đơn khi Offline & Chống nhận trùng bằng Transaction:**
  - Tắt Wi-Fi/4G trên Máy B → tích chọn đơn và bấm **"Bắt đầu giao (Gần → Xa)"** → xác nhận app chặn ngay với thông báo *"Cần có mạng để nhận đơn, tránh giao trùng với người nhà"*.
  - Bật mạng lại trên cả 2 máy → cả Máy A và Máy B cùng tích chọn 1 đơn và bấm nhận cùng lúc → xác nhận 1 máy nhận thành công sang `DELIVERING`, máy còn lại nhận thông báo rõ tên người nhà đã nhận.
- [ ] **3. Sửa băng chữ & Hủy đơn khẩn khi đang giao (`DELIVERING`):**
  - Khi Máy B đang giữ đơn `DELIVERING`, Máy A mở đơn đó để sửa `bannerText` → xác nhận Máy B nổ chuông khẩn kênh `urgent_order_alerts` và hiện **banner cảnh báo đỏ** trên thẻ đơn.
  - Tiếp tục thử **Hủy đơn** kèm lý do từ Máy A → xác nhận Máy B hiện thẻ **gạch ngang đỏ kèm lý do hủy** và nút *"Đã biết — Ẩn khỏi tuyến"*.
- [ ] **4. Tuyến Gần → Xa trên Goong Map & Chỉ đường Google Maps:**
  - Trên Máy B, tích chọn 3 đơn ở 3 khoảng cách khác nhau → xác nhận bản đồ Goong hiển thị đủ ghim đánh số `1, 2, 3` theo thứ tự **Gần → Xa** từ GPS hiện tại.
  - Đóng app, di chuyển sang vị trí khác rồi mở lại app → xác nhận thứ tự `1, 2, 3` tự sắp lại theo GPS mới nhất; bấm **"Chỉ đường"** mở thẳng Google Maps tới đúng `lat,lng`.
- [ ] **5. Chế độ máy bay (Offline) & Hàng đợi ảnh POD tự đồng bộ:**
  - Bật **Chế độ máy bay** trên Máy B → kiểm tra vẫn xem được ảnh mẫu hoa, băng chữ và địa chỉ.
  - Bấm **"Đã giao xong"** → chụp ảnh POD, tích chọn *"Cập nhật tọa độ cửa nhà vào Kho địa điểm quen"* → xác nhận giao diện không bị treo và báo đã lưu hàng đợi đồng bộ.
  - Tắt Chế độ máy bay → kiểm tra ảnh POD tự nén `<= 250KB`, tự tải lên Firebase Storage (`orders/{orderId}/pod.webp`), cập nhật `podPhotoUrl` + `DELIVERED` và lưu địa điểm mới trong `saved_places`.

---

## Ảnh chụp màn hình (Screenshots)

> *Sau khi cài `app-release.apk` lên máy Android thật, lưu 5 ảnh chụp màn hình vào `docs/screenshots/` theo đúng tên file bên dưới và bỏ comment các thẻ `![...]` để hiển thị trực tiếp trên trang chủ GitHub.*

| Màn hình | Tệp ảnh đề xuất | Điểm nổi bật hiển thị |
| :--- | :--- | :--- |
| **1. Đăng nhập (Chữ to)** | `docs/screenshots/01_login.png` | Đăng nhập SĐT + Mật khẩu nội bộ, font `>= 16sp`, nút chạm `>= 48dp` |
| **2. Lên đơn 15s + Zalo Share** | `docs/screenshots/02_create_order.png` | 4 loại hoa, băng chữ, ảnh mẫu nén `<= 250KB`, tìm địa chỉ Goong & mini-map |
| **3. Danh sách đơn chờ** | `docs/screenshots/03_order_list.png` | Stream realtime, ảnh mẫu hoa, nhãn màu loại hoa & Checkbox chọn nhiều đơn |
| **4. Bản đồ Goong & Cảnh báo đỏ** | `docs/screenshots/04_delivery_map.png` | Ghim đánh số `1, 2, 3...` Gần → Xa, banner cảnh báo đỏ & hộp thoại chụp POD |
| **5. Kho địa điểm quen** | `docs/screenshots/05_saved_places.png` | Tra cứu không dấu theo SĐT/tên quán, thêm/sửa/xóa & lưu lâu dài (No TTL) |

<!-- Bỏ comment khối dưới sau khi thêm ảnh vào docs/screenshots/:
| 1. Đăng nhập | 2. Lên đơn 15s | 3. Danh sách chờ | 4. Bản đồ Goong | 5. Địa điểm quen |
| :---: | :---: | :---: | :---: | :---: |
| ![Đăng nhập](docs/screenshots/01_login.png) | ![Tạo đơn](docs/screenshots/02_create_order.png) | ![Đơn chờ](docs/screenshots/03_order_list.png) | ![Bản đồ giao](docs/screenshots/04_delivery_map.png) | ![Địa điểm quen](docs/screenshots/05_saved_places.png) |
-->

---

## Tài liệu tham khảo & Quy tắc bảo mật

- **Kiến trúc & Schema chi tiết:** [`ARCHITECTURE.md`](ARCHITECTURE.md)
- **Yêu cầu nghiệp vụ & Use Cases:** [`PRD.md`](PRD.md)
- **Hướng dẫn thiết lập Firebase Blaze:** [`docs/FIREBASE_SETUP.md`](docs/FIREBASE_SETUP.md)
- **Cam kết bảo mật & quyền riêng tư:**
  - Tuyệt đối **không** khai báo `ACCESS_BACKGROUND_LOCATION` (chỉ dùng Foreground Location khi mở màn hình bản đồ).
  - Tuyệt đối **không** lưu secret/API key (`GOONG_API_KEY`, `google-services.json`, `key.properties`) trong Git.
  - Kiểm soát liên kết Zalo bằng allowlist chặt (`maps.app.goo.gl`, `goo.gl`, `maps.google.com`, `www.google.com`, tối đa 3 hop redirect, timeout `3000ms`).
  - Toàn bộ số tiền VND (`codAmount`) lưu chuẩn kiểu số nguyên (`int`), ảnh nén `<= 250KB` trước khi tải lên Storage.
