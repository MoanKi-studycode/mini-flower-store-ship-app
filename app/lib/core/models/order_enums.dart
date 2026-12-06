/// Order lifecycle status matching `ARCHITECTURE.md` and `firestore.rules`.
enum OrderStatus {
  pending('PENDING', 'Chờ giao'),
  delivering('DELIVERING', 'Đang giao'),
  delivered('DELIVERED', 'Đã giao'),
  cancelled('CANCELLED', 'Đã hủy');

  const OrderStatus(this.firestoreValue, this.label);

  final String firestoreValue;
  final String label;

  static OrderStatus? tryFromFirestore(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final value in values) {
      if (value.firestoreValue == raw) {
        return value;
      }
    }
    return null;
  }

  static OrderStatus fromFirestore(Object? raw) {
    final parsed = tryFromFirestore(raw);
    if (parsed == null) {
      throw FormatException('Invalid OrderStatus value: $raw');
    }
    return parsed;
  }
}

/// Flower product types with Vietnamese display labels.
enum FlowerType {
  bouquet('BOUQUET', 'Bông lẻ/Bó'),
  basket('BASKET', 'Lẵng hoa'),
  stand('STAND', 'Đôn hoa'),
  wreath('WREATH', 'Vòng hoa lớn');

  const FlowerType(this.firestoreValue, this.label);

  final String firestoreValue;
  final String label;

  static FlowerType? tryFromFirestore(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final value in values) {
      if (value.firestoreValue == raw) {
        return value;
      }
    }
    return null;
  }

  static FlowerType fromFirestore(Object? raw) {
    final parsed = tryFromFirestore(raw);
    if (parsed == null) {
      throw FormatException('Invalid FlowerType value: $raw');
    }
    return parsed;
  }
}

/// Origin of coordinates recorded on an order or saved place.
enum CoordSource {
  zaloLink('ZALO_LINK'),
  mapSearch('MAP_SEARCH'),
  savedPlace('SAVED_PLACE'),
  shipperVerified('SHIPPER_VERIFIED'),
  manualPin('MANUAL_PIN');

  const CoordSource(this.firestoreValue);

  final String firestoreValue;

  static CoordSource? tryFromFirestore(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final value in values) {
      if (value.firestoreValue == raw) {
        return value;
      }
    }
    return null;
  }

  static CoordSource fromFirestore(Object? raw) {
    final parsed = tryFromFirestore(raw);
    if (parsed == null) {
      throw FormatException('Invalid CoordSource value: $raw');
    }
    return parsed;
  }
}

/// Quick delivery timing presets matching `ARCHITECTURE.md` and `PRD.md`.
enum DeliveryTimeMode {
  now('NOW', 'Giao ngay'),
  in15m('IN_15M', '+15p'),
  in30m('IN_30M', '+30p'),
  earlyMorning('EARLY_MORNING', 'Sáng sớm'),
  custom('CUSTOM', 'Chọn giờ');

  const DeliveryTimeMode(this.firestoreValue, this.label);

  final String firestoreValue;
  final String label;

  static DeliveryTimeMode? tryFromFirestore(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final value in values) {
      if (value.firestoreValue == raw) {
        return value;
      }
    }
    return null;
  }

  static DeliveryTimeMode fromFirestore(Object? raw) {
    final parsed = tryFromFirestore(raw);
    if (parsed == null) {
      throw FormatException('Invalid DeliveryTimeMode value: $raw');
    }
    return parsed;
  }
}

/// Payment status of an order.
enum PaymentStatus {
  paidTransfer('PAID_TRANSFER', 'Đã CK'),
  unpaid('UNPAID', 'Thu tiền mặt');

  const PaymentStatus(this.firestoreValue, this.label);

  final String firestoreValue;
  final String label;

  static PaymentStatus? tryFromFirestore(Object? raw) {
    if (raw is! String) {
      return null;
    }
    for (final value in values) {
      if (value.firestoreValue == raw) {
        return value;
      }
    }
    return null;
  }

  static PaymentStatus fromFirestore(Object? raw) {
    final parsed = tryFromFirestore(raw);
    if (parsed == null) {
      throw FormatException('Invalid PaymentStatus value: $raw');
    }
    return parsed;
  }
}
