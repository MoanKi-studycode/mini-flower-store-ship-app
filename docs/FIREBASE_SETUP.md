# Hướng dẫn Thiết lập Firebase (Phase 0)

Tài liệu này hướng dẫn từng bước cấu hình hạ tầng **Firebase Serverless (Blaze Free Tier)** cho **App Giao Hoa Gia Đình (`mini-flower-store-ship-app`)** theo đúng kiến trúc trong `ARCHITECTURE.md` và `PRD.md`.

> **Cảnh báo bảo mật:** Không bao giờ dán hoặc commit `google-services.json`, `GOONG_API_KEY`, file `.env`, `key.properties`, hay Service Account JSON thật vào Git repository.

---

## 0. Công cụ cần chuẩn bị

- Tài khoản Google (có thẻ thanh toán quốc tế hợp lệ để bật gói Firebase Blaze — vẫn dùng trong hạn mức miễn phí Free Tier).
- [Node.js 22 LTS](https://nodejs.org/) và **Firebase CLI**:
  ```bash
  npm install -g firebase-tools
  firebase login
  ```
- [Google Cloud CLI (`gcloud`)](https://cloud.google.com/sdk/docs/install) để bật Firestore TTL Policy và áp dụng Storage Lifecycle Rule qua dòng lệnh:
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
   - Đặt các mốc **Percent of budget**: `50%` ($0.50), `90%` ($0.90), `100%` ($1.00) theo **Actual** (và tùy chọn `100%` **Forecasted**).
   - Tích chọn **Email alerts to billing admins and users**.
6. Nhấn **Finish** để lưu.

---

## 3. Bật 4 dịch vụ Firebase cốt lõi

Chọn cùng một khu vực (khuyến nghị **`asia-southeast1` — Singapore**) cho cả Firestore và Storage để tối ưu tốc độ phản hồi tại Việt Nam:

1. **Authentication:**
   - Vào **Build → Authentication → Get started**.
   - Tab **Sign-in method** → bật **Email/Password** (chỉ bật *Email/Password*, **tắt** *Email link (passwordless)*).
2. **Cloud Firestore:**
   - Vào **Build → Firestore Database → Create database**.
   - Database ID: `(default)` | Location: `asia-southeast1` | Mode: **Start in production mode**.
3. **Firebase Storage:**
   - Vào **Build → Storage → Get started**.
   - Location: `asia-southeast1` | Mode: **Start in production mode**.
   - Ghi nhận tên bucket mặc định `<YOUR_BUCKET_NAME>` (dạng `<YOUR_PROJECT_ID>.firebasestorage.app` hoặc `<YOUR_PROJECT_ID>.appspot.com`).
4. **Cloud Messaging (FCM):**
   - Vào **Project Settings → Cloud Messaging** và xác nhận **Firebase Cloud Messaging API (V1)** đang ở trạng thái **Enabled**.

---

## 4. Deploy Rules & Composite Indexes

Từ thư mục gốc của repository:

```bash
# 1. Liên kết project Firebase (chọn alias "default")
firebase use --add <YOUR_PROJECT_ID>

# 2. Deploy Firestore Rules, Firestore Indexes và Storage Rules
firebase deploy --only firestore,storage
```

Sau khi deploy, kiểm tra trong **Firebase Console → Firestore Database → Indexes** xem cả **2 composite indexes** trên collection `orders` đã chuyển sang trạng thái **Enabled**:

1. `orders`: `status (Ascending)` + `scheduledAt (Ascending)`
2. `orders`: `assignedTo (Ascending)` + `status (Ascending)` + `scheduledAt (Ascending)`

---

## 5. Bật Firestore TTL Policy trên `orders.expireAt` (Tự xóa sau 15 ngày)

Cơ chế này tự động xóa document đơn hoa cũ sau 15 ngày mà **không ảnh hưởng** đến `family_members` và `saved_places` (giữ lâu dài).

### Cách 1: Qua Google Cloud CLI (khuyến nghị)
```bash
gcloud firestore fields ttls update expireAt \
  --collection-group=orders \
  --enable-ttl \
  --project=<YOUR_PROJECT_ID>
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

Chạy lệnh sau tại thư mục gốc repository (thay `<YOUR_BUCKET_NAME>` bằng tên bucket thực tế từ Bước 3):

```bash
gcloud storage buckets update gs://<YOUR_BUCKET_NAME> \
  --lifecycle-file=storage-lifecycle.json \
  --project=<YOUR_PROJECT_ID>
```

Xác minh Lifecycle Rule đã được áp dụng thành công:

```bash
gcloud storage buckets describe gs://<YOUR_BUCKET_NAME> \
  --format="default(lifecycle_config)" \
  --project=<YOUR_PROJECT_ID>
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
3. Thêm đầy đủ các trường theo chuẩn `ARCHITECTURE.md`:

```json
{
  "uid": "<FIREBASE_AUTH_UID>",
  "displayName": "Bố",
  "phone": "0905111222",
  "fcmToken": null,
  "isActive": true,
  "createdAt": "<Timestamp hiện tại>"
}
```

- Khi thành viên đăng nhập trên máy Android, ứng dụng sẽ tự động ghi `fcmToken` vào đúng document `family_members/{uid}` của họ.
- **Thu hồi quyền khẩn cấp (khi mất máy hoặc ngưng giao):** Chỉ cần đổi `isActive` thành `false` trong `family_members/{uid}` (và tùy chọn Disable user trong Firebase Authentication). Toàn bộ quyền đọc/ghi Firestore sẽ bị chặn ngay lập tức.

---

## 8. Bảo mật API Key & File cấu hình Android

- **Firebase Android (`google-services.json`):** Tải từ **Project Settings → Your apps → Add Android app** và đặt tại `app/android/app/google-services.json` (đã nằm trong `.gitignore`).
- **Goong Map API Key:** Tạo key trên [Goong Dashboard](https://account.goong.io/), bật giới hạn quota theo ngày để tránh vượt mức miễn phí, và chỉ truyền qua `--dart-define` lúc build `.apk`:
  ```bash
  flutter build apk --release --dart-define=GOONG_API_KEY=<YOUR_GOONG_API_KEY>
  ```

---

## 9. Checklist nghiệm thu Phase 0

- [ ] Đã tạo Firebase project và nâng lên gói **Blaze**.
- [ ] Đã tạo **Google Cloud Billing Budget Alert = `$1/tháng`** với mốc 50% / 90% / 100%.
- [ ] Đã bật đủ 4 dịch vụ: **Authentication (Email/Password)**, **Firestore (`asia-southeast1`)**, **Storage (`asia-southeast1`)**, **FCM (V1)**.
- [ ] Đã chạy `firebase deploy --only firestore,storage` thành công và 2 composite indexes trên `orders` ở trạng thái `Enabled`.
- [ ] Đã bật **Firestore TTL Policy** trên `orders.expireAt` ở trạng thái `Active`.
- [ ] Đã áp dụng `storage-lifecycle.json` lên bucket và xác minh bằng `gcloud storage buckets describe`.
- [ ] Đã tạo đủ tài khoản `<phone>@shop.local` và document `family_members/{uid}` (`isActive: true`) cho từng thành viên.
