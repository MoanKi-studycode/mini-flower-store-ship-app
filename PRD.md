# PRD.md — Yêu cầu Chức năng & Nghiệp vụ (App Giao Hoa Gia Đình — Bản Chốt)

**Trạng thái:** **ĐÃ ĐỦ ĐIỀU KIỆN ĐÓNG GÓI**

---

## 1. Mục tiêu Cốt lõi & Phạm vi Loại trừ

### 1.1. Mục tiêu cốt lõi
Xây dựng **1 App Android duy nhất** (Flutter build `.apk` cài trực tiếp cho gia đình — 0đ phí Google Play, chạy trên **Firebase Blaze Free Tier + Budget Alert $1**):
1. **Tạo & bàn giao đơn hoa trong 15 giây:** Chọn loại hoa (`Bông lẻ/Bó`, `Lẵng`, `Đôn`, `Vòng hoa lớn`), băng chữ (tùy chọn), chụp **ảnh mẫu hoa thành phẩm**, chọn giờ giao linh hoạt và định vị sẵn từ Zalo / tìm địa chỉ Goong / kho địa điểm quen.
2. **Danh sách chờ tích chọn linh hoạt (1 luồng duy nhất):** Shipper tích chọn các đơn sẽ chở → khóa đơn bằng Firestore Transaction → hiển thị trên nền **Goong Map** theo thứ tự **Gần → Xa** từ GPS hiện tại → bấm 1 chạm mở **Google Maps chỉ đường**.
3. **Sửa/Hủy khẩn khi đang giao:** Người bán được sửa băng chữ/thông tin hoặc hủy đơn kể cả khi shipper đang trên đường (`DELIVERING`), hệ thống tự bắn **cảnh báo đỏ** tức thì tới máy shipper.
4. **Offline-ready khi đang đi giao & Tự xóa 15 ngày:** Mất sóng vẫn xem đơn, ảnh mẫu hoa, mở chỉ đường và chụp **ảnh bằng chứng giao xong (POD)** tự đồng bộ khi có sóng; đơn và cả 2 ảnh tự xóa sau 15 ngày, **giữ lại kho `saved_places`**.

### 1.2. Phạm vi Loại trừ (Out-of-Scope)
* **KHÔNG** chia chế độ Ngày thường / Ngày lễ riêng.
* **KHÔNG** làm báo ngập / OpenRouteService (Google Maps tự lo né kẹt xe).
* **KHÔNG** làm Web Admin, Super Admin, Multi-tenant, đối soát COD 2 chiều hay ẩn SĐT 24h.
* **KHÔNG** đưa lên Google Play Store và **KHÔNG** dùng `ACCESS_BACKGROUND_LOCATION`.

---

## 2. Chi tiết Use Cases, Acceptance Criteria & Edge Cases

### UC-01: Tạo đơn hoa nhanh & Đẩy thông báo cho người nhà
* **Acceptance Criteria:**
  * Chọn 1 trong 4 loại hoa (`Bông lẻ/Bó`, `Lẵng`, `Đôn`, `Vòng hoa lớn`), nhập `bannerText` (tùy chọn), chụp ảnh mẫu hoa (tùy chọn, nén `<= 250KB`), chọn giờ giao (`Giao ngay`, `+15p`, `+30p`, `Sáng sớm`, `Chọn giờ`), chọn thanh toán (`Đã CK` / `Thu tiền mặt`).
  * Định vị tọa độ qua: Share từ Zalo (`ACTION_SEND`), tìm tên đường/địa điểm Goong, hoặc chọn từ `saved_places`.
  * Lưu đơn kèm `expireAt = createdAt + 15 days` → Cloud Function `notifyNewOrder` bắn Push FCM kèm giờ giao, loại hoa và băng chữ.
* **Edge Cases:**
  * Link Zalo hỏng / khách gửi ảnh chụp bản đồ: giữ SĐT & ghi chú, mở bản đồ Goong cho người bán gõ tên đường hoặc chấm ghim tay.
  * Link ngoài allowlist Google Maps: chặn redirect, báo lỗi nhẹ trên UI.

### UC-02: Tích chọn đơn trong danh sách chờ & Sắp xếp Gần → Xa trên Goong Map
* **Acceptance Criteria:**
  * Danh sách chờ hiển thị chữ to (`>= 16sp`), sắp theo `scheduledAt ASC`, có ảnh thu nhỏ mẫu hoa, nhãn màu loại hoa, băng chữ và Checkbox.
  * Bấm **"Bắt đầu giao (Gần → Xa)"** chạy Firestore Transaction khóa đơn sang `DELIVERING`, lấy GPS hiện tại sắp thứ tự **Gần → Xa** bằng Nearest Neighbor và vẽ ghim `1, 2, 3...` trên nền **Goong Map**.
  * Khi tắt/mở lại app giữa chuyến, màn hình `delivery_map` tự tính lại **Gần → Xa** từ GPS mới nhất cho các đơn còn lại.
* **Edge Cases:**
  * **Mất mạng ngay lúc bấm "Bắt đầu giao":** Chặn và hiện thông báo *"Cần có mạng để nhận đơn, tránh giao trùng với người nhà"*.
  * **2 người cùng tích chọn 1 đơn:** Firestore Transaction chặn người bấm sau và báo tên người đã nhận.
  * **Lỡ tích nhầm / bận đột xuất:** Nút **"Trả lại danh sách chờ"** đưa đơn về `PENDING`, `assignedTo = null`.

### UC-03: Sửa băng chữ hoặc Hủy đơn khi Shipper đang đi giao (`DELIVERING`)
* **Acceptance Criteria:**
  * Người bán mở đơn đang `DELIVERING` có thể sửa `bannerText` / `addressText` / `scheduledAt` hoặc bấm **Hủy đơn** (nhập `cancelReason`).
  * Cloud Function `notifyOrderChangedWhileDelivering` bắn ngay Push FCM ưu tiên cao tới máy shipper đang giữ đơn.
  * Màn hình `delivery_map` của shipper hiện **banner cảnh báo đỏ nổi bật** trên thẻ đơn đó (nếu bị hủy thì gạch ngang đỏ kèm lý do và nút xác nhận đã biết để ẩn khỏi tuyến).

### UC-04: Chỉ đường Google Maps, Chụp ảnh POD & Hoạt động Offline
* **Acceptance Criteria:**
  * Nút **"Chỉ đường"** mở Google Maps truyền thẳng `lat,lng`.
  * Nút **"Đã giao xong"** cho chụp ảnh POD (nén `<= 250KB`) + checkbox tùy chọn *"Cập nhật tọa độ cửa nhà vào Kho địa điểm quen"*.
  * Mất sóng 4G vẫn xem được đơn, ảnh mẫu hoa, mở chỉ đường và bấm *Đã giao*; ảnh POD lưu vào hàng đợi cục bộ (`pending_upload_queue`) tự upload và cập nhật `podPhotoUrl` khi có mạng lại.

### UC-05: Tự động xóa sau 15 ngày & Giữ kho địa điểm quen
* **Acceptance Criteria:**
  * Firestore TTL Policy tự xóa `orders` theo `expireAt` (+15 ngày).
  * Firebase Storage Lifecycle Rule tự xóa toàn bộ ảnh dưới `orders/` sau 15 ngày.
  * `saved_places` được giữ lại lâu dài và cho phép tra cứu/sửa/xóa thủ công.
