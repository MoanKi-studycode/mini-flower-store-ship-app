# ARCHITECTURE.md — Kiến trúc Firebase Serverless & Cấu trúc Dữ liệu (Bản Chốt)

**Trạng thái:** **ĐÃ ĐỦ ĐIỀU KIỆN ĐÓNG GÓI**

---

## 1. Sơ đồ Luồng Dữ liệu (Data Flow)

```mermaid
flowchart LR
    subgraph Android["Flutter Android App (.apk cài trực tiếp)"]
        Z[Share từ Zalo / Tìm địa chỉ\nGoong API + URL Allowlist]
        UI1[Tạo / Sửa / Hủy đơn\nNén ảnh mẫu <= 250KB]
        UI2[Danh sách chờ\nTích chọn + Firestore Transaction]
        UI3[Goong Map Tiles + Nearest Neighbor\nTuyến Gần -> Xa + Google Maps\nCảnh báo đỏ + Ảnh POD Offline Queue]
    end

    subgraph Firebase["Firebase Blaze (Free Tier + Budget Alert $1)"]
        AUTH[Firebase Auth\nSĐT -> phone@shop.local]
        FS[(Cloud Firestore\nRealtime + Offline Cache\nTTL Policy 15 ngày cho orders)]
        ST[(Firebase Storage\nLifecycle Rule xóa orders/ sau 15 ngày)]
        CF[Cloud Functions v2\n1. notifyNewOrder\n2. notifyOrderChangedWhileDelivering]
        FCM[Firebase Cloud Messaging]
    end

    subgraph External["External Apps & APIs"]
        GOONG[Goong Map API\nMap Tiles + Place Autocomplete/Detail]
        GMAPS[Google Maps App\nDẫn đường & né kẹt xe realtime]
    end

    Z -->|Autocomplete/Detail| GOONG
    UI3 -->|Map Tiles| GOONG
    UI1 -->|Write/Update order + expireAt| FS
    UI1 -->|Upload flowerPhoto| ST
    UI2 <-->|Realtime Snapshot & Transaction| FS
    UI3 -->|Deep link lat,lng| GMAPS
    UI3 -->|Update DELIVERED + podPhoto| FS
    UI3 -->|Upload podPhoto| ST
    FS -->|onDocumentCreated / Updated| CF
    CF -->|High-priority Push| FCM
    FCM -.->|Chuông đơn mới / Cảnh báo đỏ sửa-hủy| Android
```

---

## 2. Thiết kế Schema Cloud Firestore

### 2.1. Collection `family_members/{uid}` *(Không TTL)*
```json
{
  "uid": "firebase_auth_uid",
  "displayName": "Bố",
  "phone": "0905111222",
  "fcmToken": "fcm_device_token...",
  "isActive": true,
  "createdAt": "Timestamp"
}
```

### 2.2. Collection `saved_places/{placeId}` *(KHÔNG TTL — Giữ lại lâu dài)*
```json
{
  "id": "place_uuid",
  "phone": "0905123456",
  "placeName": "Nhà hàng Tiệc cưới ABC",
  "addressText": "23 Trần Phú, Nha Trang",
  "lat": 12.2388,
  "lng": 109.1967,
  "coordSource": "ZALO_LINK",
  "note": "Giao cổng phụ bên hông",
  "searchKeywords": ["nha", "hang", "tiec", "cuoi", "abc", "0905123456"],
  "updatedAt": "Timestamp"
}
```

### 2.3. Collection `orders/{orderId}` *(BẬT FIRESTORE TTL POLICY trên `expireAt`)*
```json
{
  "id": "order_uuid",
  "createdBy": "uid_nguoi_ban",
  "createdByName": "Tín",
  "updatedBy": "uid_nguoi_sua",
  "assignedTo": "uid_bo_hoac_null",
  "assignedToName": "Bố",
  "status": "PENDING",
  "flowerType": "WREATH",
  "bannerText": "Công ty XYZ kính viếng",
  "flowerPhotoUrl": "https://firebasestorage.../orders/order_uuid/flower.webp",
  "podPhotoUrl": null,
  "recipientName": "Chú Bảy",
  "recipientPhone": "0905999888",
  "addressText": "23 Trần Phú, Nha Trang",
  "lat": 12.2388,
  "lng": 109.1967,
  "coordSource": "ZALO_LINK",
  "deliveryTimeMode": "IN_15M",
  "scheduledAt": "Timestamp",
  "paymentStatus": "UNPAID",
  "codAmount": 800000,
  "note": "Gọi trước khi tới 5 phút",
  "cancelReason": null,
  "lastAlertMessage": null,
  "deliveredAt": null,
  "createdAt": "Timestamp",
  "updatedAt": "Timestamp",
  "expireAt": "Timestamp (createdAt + 15 days)"
}
```
*Giá trị enum chuẩn:*
* `status`: `'PENDING' | 'DELIVERING' | 'DELIVERED' | 'CANCELLED'`
* `flowerType`: `'BOUQUET'` | `'BASKET'` | `'STAND'` | `'WREATH'`
* `coordSource`: `'ZALO_LINK' | 'MAP_SEARCH' | 'SAVED_PLACE' | 'SHIPPER_VERIFIED' | 'MANUAL_PIN'`
* `deliveryTimeMode`: `'NOW' | 'IN_15M' | 'IN_30M' | 'EARLY_MORNING' | 'CUSTOM'`
* `paymentStatus`: `'PAID_TRANSFER' | 'UNPAID'`

*Composite Index bắt buộc (`firestore.indexes.json`):*
* `orders`: `status (ASC)` + `scheduledAt (ASC)`.
* `orders`: `assignedTo (ASC)` + `status (ASC)` + `scheduledAt (ASC)`.

---

## 3. Cơ chế Tự động Xóa sau 15 ngày (Firestore TTL + Storage Lifecycle)

1. **Firestore TTL Policy:** Bật TTL trên collection `orders` trường `expireAt` ([Firestore TTL Policies](https://firebase.google.com/docs/firestore/ttl)). Query ở app lọc thêm `expireAt > Timestamp.now()` để ẩn ngay đơn đã quá hạn trong lúc chờ TTL dọn nền (tối đa 24h).
2. **Firebase Storage Lifecycle (`storage-lifecycle.json`):** Áp dụng lên Storage bucket (gói Blaze Free Tier, đặt Budget Alert `$1` trên Google Cloud Billing):
```json
{
  "rule": [
    {
      "action": { "type": "Delete" },
      "condition": {
        "age": 15,
        "matchesPrefix": ["orders/"]
      }
    }
  ]
}
```

---

## 4. Đặc tả Core Functions & Cloud Functions

### 4.1. `parseZaloMessage(rawText: String)` *(Flutter)*
* Tách SĐT VN + mở rộng URL thuộc allowlist (`maps.app.goo.gl`, `goo.gl`, `maps.google.com`, `www.google.com`, `followRedirects: false`, max 3 hop, timeout `3000ms`) → trích xuất `{ lat, lng }` theo thứ tự `!3d!4d` → `q=/ll=` → `@lat,lng`.

### 4.2. `claimOrdersForDelivery(orderIds, member)` *(Firestore Transaction — Bắt buộc Online)*
* Kiểm tra kết nối mạng trước; nếu offline trả lỗi `NETWORK_REQUIRED_TO_CLAIM`.
* Chạy `runTransaction()`: từ chối các đơn có `status != 'PENDING'` (trả `alreadyClaimedIds` kèm tên người nhận), chuyển các đơn hợp lệ sang `DELIVERING` + `assignedTo = member.uid`.

### 4.3. `sortNearestToFarthest(origin: LatLng, orders: List<Order>)` *(Flutter)*
* Haversine + Nearest Neighbor xuất phát từ GPS hiện tại của shipper (`O(N²)`, chạy `< 1ms` ngay cả khi Offline). Tự động tính lại từ GPS mới nhất mỗi khi mở lại màn hình `delivery_map`.

### 4.4. Cloud Functions (`functions/src/index.ts`)
1. **`notifyNewOrder`** (`onDocumentCreated('orders/{orderId}')`):
   * Gửi FCM tới `assignedTo` (nếu có) hoặc topic `family_shippers` (trừ `createdBy`).
2. **`notifyOrderChangedWhileDelivering`** (`onDocumentUpdated('orders/{orderId}')`):
   * Kích hoạt khi `before.status == 'DELIVERING'` và:
     * `after.status == 'CANCELLED'` → gửi FCM ưu tiên cao (Android channel cảnh báo khẩn): `"KHẨN: Đơn [Địa chỉ] ĐÃ BỊ HỦY — Lý do: [cancelReason]"` tới `before.assignedTo`.
     * Hoặc `after.bannerText != before.bannerText || after.addressText != before.addressText || after.scheduledAt != before.scheduledAt` → gửi FCM ưu tiên cao: `"CHÚ Ý: Đơn [Địa chỉ] vừa được cập nhật băng chữ/thông tin!"` tới `after.assignedTo` và cập nhật `lastAlertMessage` để hiện banner đỏ ngay trên `delivery_map`.

---

## 5. Build & Biến môi trường

Không commit API key vào Git; build file `.apk` cài cho máy gia đình bằng lệnh:
```bash
flutter build apk --release --dart-define=GOONG_API_KEY=your_goong_key_here
```
Khóa giới hạn quota hàng ngày cho `GOONG_API_KEY` trên Goong Dashboard.
