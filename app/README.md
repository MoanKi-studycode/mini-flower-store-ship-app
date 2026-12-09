# flower_ship_app (Flutter Android)

Ứng dụng Android quản lý và giao đơn hoa gia đình chạy trên **Firebase Serverless (Blaze Free Tier)** và nền bản đồ **Goong Map**. Xem tài liệu đầy đủ, sơ đồ kiến trúc và checklist triển khai tại [`../README.md`](../README.md).

## Kiểm tra cục bộ

```bash
flutter pub get
flutter analyze
flutter test
```

## Build `.apk` cài trực tiếp cho gia đình

Không commit `GOONG_API_KEY` hay `google-services.json` vào Git; truyền key qua `--dart-define`:

```bash
flutter build apk --release --dart-define=GOONG_API_KEY=your_goong_key_here
```
