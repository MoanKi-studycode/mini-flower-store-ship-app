# Hướng dẫn Thiết lập Firebase (Phase 0)

Tài liệu này hướng dẫn từng bước cấu hình hạ tầng **Firebase Serverless (Blaze Free Tier)** cho **App Giao Hoa Gia Đình (`mini-flower-store-ship-app`)** theo đúng kiến trúc trong `ARCHITECTURE.md` và `PRD.md`.

> **Cảnh báo bảo mật:** Không bao giờ dán hoặc commit `google-services.json`, `GOONG_API_KEY`, file `.env`, `key.properties`, `.firebaserc` (nếu muốn ẩn Project ID trên repo công khai), hay Service Account JSON thật vào Git repository.

---

## 0. Công cụ cần chuẩn bị

- Tài khoản Google (có thẻ thanh toán quốc tế hợp lệ để bật gói Firebase Blaze — vẫn dùng trong hạn mức miễn phí Free Tier).
- [Node.js 22 LTS](https://nodejs.org/) và **Firebase CLI**:
  ```bash
  npm install -g firebase-tools
  firebase login
  ```
- [Google Cloud CLI (`gcloud`)](https://cloud.google.com/sdk/docs/install) để bật Firestore TTL Policy và áp dụng Storage Lifecycle Rule qua dòng lệnh (tài khoản cần quyền `Owner` hoặc `Cloud Datastore Owner` + `Storage Admin`):
  ```bash
  gcloud auth login
  ```

---

## 1. Tạo dự án Firebase & Nâng cấp gói Blaze

1. Truy cập [Firebase Console](https://console.firebase.google.com/) → **Create a project**.
2. Đặt tên dự án (ví dụ: `mini-flower-store-ship-app`, ghi nhớ `<YOUR_PROJECT_ID>`).
3. Có thể tắt **Google Analytics** nếu không cần thống kê bổ sung để giữ dự án gọn nhẹ.
4. Sau khi tạo xong, ở góc dưới thanh điều hướng bên trái, nhấn **Upgrade** → chọn gói **Blaze (Pay as you go)** và liên kết Cloud Billing Account.
   - *Lý do:* Cloud Functions v2 và Google Cloud Storage Lifecycle yêu cầu gói Blaze, nhưng mức sử dụng của tiệm hoa gia đình nằm gọn trong **Free Tier** ($0/tháng).

---

## 2. Đặt Google Cloud Billing Budget Alert = `$1/tháng`

Thực hiện ngay sau khi bật gói Blaze để kiểm soát chi phí tuyệt đối:

1. Mở [Google Cloud Console — Billing](https://console.cloud.google.com/billing) → chọn Billing Account vừa liên kết.
2. Vào mục **Budgets & alerts** → nhấn **Create budget**.
3. Cấu hình phạm vi (**Scope**):
   - **Name:** `mini-flower-store-ship-app-monthly-1usd`
   - **Time range:** `Monthly`
   - **Projects:** Chỉ chọn `<YOUR_PROJECT_ID>`
   - **Services:** `All services`
4. Cấu hình hạn mức (**Amount**):
   - **Budget type:** `Specified amount`
   - **Target amount:** `$1.00` (USD)
5. Cấu hình cảnh báo (**Actions**):
   - Đặt các mốc **Percent of budget**: `50%` ($0.50), `90%` ($0.90), `100%` ($1.00) theo **Actual** (và khuyến nghị thêm `100%` **Forecasted**).
   - Tích chọn **Email alerts to billing admins and users**.
6. Nhấn **Finish** để lưu.

> **Lưu ý quan trọng:** Google Cloud Billing Budget Alert **chỉ gửi email cảnh báo, KHÔNG tự động ngắt dịch vụ** khi chạm mức `$1`. Do đó cần kết hợp: (1) theo dõi email cảnh báo, (2) giữ chính sách TTL & Storage Lifecycle 15 ngày hoạt động, và (3) cấu hình `maxInstances` hợp lý cho Cloud Functions ở Phase 1.

---

## 3. Bật 4 dịch vụ Firebase cốt lõi

1. **Authentication:**
   - Vào **Build → Authentication → Get started**.
   - Tab **Sign-in method** → bật **Email/Password** (chỉ bật *Email/Password*, **tắt** *Email link (passwordless)*).
2. **Cloud Firestore:**
   - Vào **Build → Firestore Database → Create database**.
   - Database ID: `(default)` | Location: **`asia-southeast1` (Singapore)** | Mode: **Start in production mode**.
   - *Lưu ý Free Tier:* Firestore Free Tier (1 GiB lưu trữ, 50.000 reads/ngày, 20.000 writes/ngày, 20.000 deletes/ngày) áp dụng cho `asia-southeast1`.
3. **Firebase Storage:**
   - Vào **Build → Storage → Get started**.
   - Mode: **Start in production mode**.
   - *Chọn Location:* Chọn **`us-central1`** nếu muốn dùng trọn định mức **Always Free 5GB/tháng** của Cloud Storage, hoặc chọn **`asia-southeast1`** để tối ưu tốc độ tải ảnh tại Việt Nam (chi phí rất nhỏ ~$0.02/GB/tháng, gần như $0 với ảnh đã nén `<= 250KB` tự xóa sau 15 ngày).
   - Ghi nhận tên bucket mặc định `<YOUR_BUCKET_NAME>` (dạng `<YOUR_PROJECT_ID>.firebasestorage.app` hoặc `<YOUR_PROJECT_ID>.appspot.com`).
4. **Cloud Messaging (FCM):**
   - Vào **Project Settings → Cloud Messaging** và xác nhận **Firebase Cloud Messaging API (V1)** đang ở trạng thái **Enabled**.

---

## 4. Deploy Rules & Composite Indexes

> **Điều kiện tiên quyết:** Đảm bảo các file `firebase.json`, `firestore.rules`, `firestore.indexes.json`, `storage.rules` và `storage-lifecycle.json` đã có đầy đủ ở thư mục gốc trước khi deploy.

Từ thư mục gốc của repository, chạy lệnh deploy (dùng `--project` để tránh tạo/commit file `.firebaserc` chứa Project ID thật lên Git):

```bash
firebase deploy --project <YOUR_PROJECT_ID> --only firestore,storage
```

Sau khi deploy thành công:
1. Kiểm tra trong **Firebase Console → Firestore Database → Indexes** xem cả **2 composite indexes** trên collection `orders` đã chuyển sang trạng thái **Enabled**:
   - `orders`: `status (Ascending)` + `scheduledAt (Ascending)`
   - `orders`: `assignedTo (Ascending)` + `status (Ascending)` + `scheduledAt (Ascending)`
2. Kiểm tra nhanh **Firestore Rules Playground** (Firestore Database → Rules → Rules Playground):
   - Mô phỏng `get` vào `/orders/test_order` với user **chưa đăng nhập** → phải trả về **Denied**.
   - Mô phỏng `get` vào `/orders/test_order` sau khi đã tạo `family_members/{uid}` với `isActive: true` → phải trả về **Allowed**.

---

## 5. Bật Firestore TTL Policy trên `orders.expireAt` (Tự xóa sau 15 ngày)

Cơ chế này tự động xóa document đơn hoa cũ sau 15 ngày mà **không ảnh hưởng** đến `family_members` và `saved_places` (giữ lâu dài).

### Cách 1: Qua Google Cloud CLI (1 dòng — chạy được trên cả Windows PowerShell/CMD và macOS/Linux)
```bash
gcloud firestore fields ttls update expireAt --collection-group=orders --enable-ttl --project=<YOUR_PROJECT_ID>
```

Kiểm tra trạng thái chính sách TTL:
```bash
gcloud firestore fields ttls list --project=<YOUR_PROJECT_ID>
```

### Cách 2: Qua Firebase Console
1. Vào **Firestore Database → Time-to-live (TTL)** → **Create policy**.
2. **Collection group:** `orders`
3. **Timestamp field:** `expireAt`
4. Nhấn **Create** và chờ trạng thái chuyển sang **Active**.

> **Lưu ý:** Firestore TTL dọn nền thường trong vòng 24 giờ kể từ thời điểm `expireAt`. Ứng dụng Flutter sẽ lọc bổ sung `expireAt > Timestamp.now()` để ẩn ngay đơn đã hết hạn trên giao diện.

---

## 6. Áp dụng Storage Lifecycle Rule (`storage-lifecycle.json`)

File `storage-lifecycle.json` ở thư mục gốc định nghĩa quy tắc tự động xóa mọi ảnh (ảnh mẫu hoa và ảnh POD) dưới prefix `orders/` sau **15 ngày**.

Chạy lệnh 1 dòng sau tại thư mục gốc repository (thay `<YOUR_BUCKET_NAME>` bằng tên bucket thực tế từ Bước 3):

```bash
gcloud storage buckets update gs://<YOUR_BUCKET_NAME> --lifecycle-file=storage-lifecycle.json --project=<YOUR_PROJECT_ID>
```

Xác minh Lifecycle Rule đã được áp dụng thành công:

```bash
gcloud storage buckets describe gs://<YOUR_BUCKET_NAME> --format="default(lifecycle_config)" --project=<YOUR_PROJECT_ID>
```

Kết quả mong đợi hiển thị `action.type: Delete`, `condition.age: 15`, `condition.matchesPrefix: ['orders/']`.

---

## 7. Tạo tài khoản Gia đình (`<phone>@shop.local`) & Collection `family_members`

Ứng dụng không mở màn hình tự đăng ký công khai; quản trị viên tạo tài khoản thủ công cho từng thành viên trong gia đình (ví dụ: Bố, Anh, Người bán).

### 7.1. Tạo tài khoản trong Firebase Authentication
1. Vào **Build → Authentication → Users → Add user**.
2. Nhập thông tin theo quy ước ánh xạ SĐT:
   - **Email:** `<phone>@shop.local` (chỉ gồm chữ số SĐT không khoảng trắng, ví dụ: `0905111222@shop.local`).
   - **Password:** Mật khẩu mạnh (tối thiểu 8 ký tự).
3. Nhấn **Add user**, sau đó sao chép **User UID** vừa sinh ra (`<FIREBASE_AUTH_UID>`).

### 7.2. Tạo document tương ứng trong `family_members/{uid}`
1. Vào **Build → Firestore Database → Data → Start collection** (hoặc chọn `family_members`).
2. **Document ID:** dán chính xác `<FIREBASE_AUTH_UID>` (phải trùng khớp với Auth UID thì `firestore.rules` mới cho phép truy cập).
3. Thêm đầy đủ các trường với **đúng kiểu dữ liệu Firestore** sau:

| Trường (`Field`) | Kiểu dữ liệu (`Type`) | Giá trị mẫu (`Value`) | Ghi chú |
| :--- | :--- | :--- | :--- |
| `uid` | `string` | `<FIREBASE_AUTH_UID>` | Trùng khớp Document ID & Auth UID |
| `displayName` | `string` | `Bố` | Tên hiển thị trên đơn & cảnh báo |
| `phone` | `string` | `0905111222` | Khớp phần `<phone>` trước `@shop.local` |
| `fcmToken` | `null` | `null` | App tự cập nhật sau khi đăng nhập |
| `isActive` | `boolean` | `true` | Bắt buộc kiểu `boolean` (không phải chuỗi `"true"`) |
| `createdAt` | `timestamp` | *(Chọn thời điểm hiện tại)* | Bắt buộc kiểu `timestamp` |

- Khi thành viên đăng nhập trên máy Android, ứng dụng sẽ tự động ghi `fcmToken` vào đúng document `family_members/{uid}` của họ.
- **Thu hồi quyền khẩn cấp (khi mất máy hoặc ngưng giao):** Chỉ cần đổi `isActive` thành `false` trong `family_members/{uid}` (và tùy chọn Disable user trong Firebase Authentication). Toàn bộ quyền đọc/ghi Firestore sẽ bị chặn ngay lập tức.

---

## 8. Bảo mật API Key & File cấu hình Android

- **Firebase Android (`google-services.json`):** Tải từ **Project Settings → Your apps → Add Android app** (hoặc sinh bằng `flutterfire configure` ở Phase 2) và đặt tại `app/android/app/google-services.json` (đã nằm trong `.gitignore`).
- **Goong Map API Key:** Tạo key trên [Goong Dashboard](https://account.goong.io/), bật giới hạn quota theo ngày để tránh vượt mức miễn phí, và chỉ truyền qua `--dart-define` lúc build `.apk`:
  ```bash
  flutter build apk --release --dart-define=GOONG_API_KEY=<YOUR_GOONG_API_KEY>
  ```

---

## 9. Xử lý lỗi thường gặp (Troubleshooting)

| Triệu chứng | Nguyên nhân phổ biến | Cách khắc phục |
| :--- | :--- | :--- |
| App báo `PERMISSION_DENIED` dù đã đăng nhập | Document ID trong `family_members/` không khớp Auth UID, hoặc trường `isActive` đang ở kiểu `string` (`"true"`) thay vì `boolean` (`true`) | Kiểm tra lại Document ID trùng đúng Auth UID và đổi kiểu `isActive` sang `boolean` = `true` |
| `firebase deploy --only firestore,storage` báo thiếu file `storage.rules` | Chưa tạo/merge file `storage.rules` & `storage-lifecycle.json` | Hoàn tất cấu hình Storage Rules trước khi chạy lệnh deploy đầy đủ (hoặc chạy riêng `--only firestore`) |
| `gcloud` báo lỗi `PERMISSION_DENIED` khi bật TTL / Lifecycle | Tài khoản `gcloud auth login` chưa đúng hoặc thiếu quyền trên GCP Project | Chạy `gcloud config set project <YOUR_PROJECT_ID>` và đảm bảo tài khoản có vai trò `Owner` |

---

## 10. Checklist nghiệm thu Phase 0

- [ ] Đã tạo Firebase project và nâng lên gói **Blaze**.
- [ ] Đã tạo **Google Cloud Billing Budget Alert = `$1/tháng`** với mốc 50% / 90% / 100%.
- [ ] Đã bật đủ 4 dịch vụ: **Authentication (Email/Password)**, **Firestore (`asia-southeast1`)**, **Storage**, **FCM (V1)**.
- [ ] Đã chạy `firebase deploy --project <YOUR_PROJECT_ID> --only firestore,storage` thành công, 2 composite indexes trên `orders` ở trạng thái `Enabled` và đã smoke-test Rules Playground.
- [ ] Đã bật **Firestore TTL Policy** trên `orders.expireAt` ở trạng thái `Active`.
- [ ] Đã áp dụng `storage-lifecycle.json` lên bucket và xác minh bằng `gcloud storage buckets describe`.
- [ ] Đã tạo đủ tài khoản `<phone>@shop.local` và document `family_members/{uid}` (`isActive: true`, đúng kiểu dữ liệu Firestore) cho từng thành viên.
