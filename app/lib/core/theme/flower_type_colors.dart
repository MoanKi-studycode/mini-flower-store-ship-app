import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:material_ui/material_ui.dart';

/// High-contrast color and icon tokens for a single [FlowerType].
@immutable
class FlowerTypePalette {
  const FlowerTypePalette({
    required this.background,
    required this.foreground,
    required this.border,
    required this.badge,
    required this.icon,
  });

  /// Soft surface fill for chips and cards.
  final Color background;

  /// High-contrast text/icon color on [background].
  final Color foreground;

  /// Distinct border color for quick scanning in bright outdoor sunlight.
  final Color border;

  /// Solid accent color for badges and active chips.
  final Color badge;

  /// Semantic icon differentiating bulky vs handheld flower products.
  final IconData icon;

  static FlowerTypePalette lerp(
    FlowerTypePalette a,
    FlowerTypePalette b,
    double t,
  ) {
    return FlowerTypePalette(
      background: Color.lerp(a.background, b.background, t) ?? a.background,
      foreground: Color.lerp(a.foreground, b.foreground, t) ?? a.foreground,
      border: Color.lerp(a.border, b.border, t) ?? a.border,
      badge: Color.lerp(a.badge, b.badge, t) ?? a.badge,
      icon: t < 0.5 ? a.icon : b.icon,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is FlowerTypePalette &&
            background == other.background &&
            foreground == other.foreground &&
            border == other.border &&
            badge == other.badge &&
            icon == other.icon;
  }

  @override
  int get hashCode => Object.hash(background, foreground, border, badge, icon);
}

/// High-contrast color tokens for order lifecycle statuses and urgent alerts.
@immutable
class StatusColorPair {
  const StatusColorPair({
    required this.background,
    required this.foreground,
    required this.border,
  });

  final Color background;
  final Color foreground;
  final Color border;
}

/// Canonical color palettes distinguishing all 4 [FlowerType] values,
/// order statuses, and urgent red delivery alerts (`AGENTS.md`, `PRD.md`).
abstract final class FlowerTypeColors {
  /// `BOUQUET` (Bông lẻ/Bó): Vivid rose-pink — easy handheld bouquet.
  static const FlowerTypePalette bouquet = FlowerTypePalette(
    background: Color(0xFFFCE4EC),
    foreground: Color(0xFF9C1048),
    border: Color(0xFFEC407A),
    badge: Color(0xFFC2185B),
    icon: Icons.local_florist_rounded,
  );

  /// `BASKET` (Lẵng hoa): Warm amber-orange — medium tabletop basket.
  static const FlowerTypePalette basket = FlowerTypePalette(
    background: Color(0xFFFFF3E0),
    foreground: Color(0xFFB33200),
    border: Color(0xFFFB8C00),
    badge: Color(0xFFE65100),
    icon: Icons.shopping_basket_rounded,
  );

  /// `STAND` (Đôn hoa): Deep teal-emerald — tall congratulatory flower stand.
  static const FlowerTypePalette stand = FlowerTypePalette(
    background: Color(0xFFE0F2F1),
    foreground: Color(0xFF005B4F),
    border: Color(0xFF26A69A),
    badge: Color(0xFF00796B),
    icon: Icons.park_rounded,
  );

  /// `WREATH` (Vòng hoa lớn): Deep royal indigo-purple — bulky funeral/large wreath.
  static const FlowerTypePalette wreath = FlowerTypePalette(
    background: Color(0xFFEDE7F6),
    foreground: Color(0xFF3E1F92),
    border: Color(0xFF7E57C2),
    badge: Color(0xFF512DA8),
    icon: Icons.donut_large_rounded,
  );

  /// Urgent red alert banner colors when an order is edited/cancelled mid-delivery.
  static const StatusColorPair urgentAlert = StatusColorPair(
    background: Color(0xFFB71C1C),
    foreground: Color(0xFFFFFFFF),
    border: Color(0xFF7F0000),
  );

  /// Soft urgent alert card background for cancelled orders.
  static const StatusColorPair urgentAlertSoft = StatusColorPair(
    background: Color(0xFFFFEBEE),
    foreground: Color(0xFFB71C1C),
    border: Color(0xFFE53935),
  );

  /// Returns the distinct high-contrast palette for [type].
  static FlowerTypePalette of(FlowerType type) {
    switch (type) {
      case FlowerType.bouquet:
        return bouquet;
      case FlowerType.basket:
        return basket;
      case FlowerType.stand:
        return stand;
      case FlowerType.wreath:
        return wreath;
    }
  }

  /// Returns the color pair for [status].
  static StatusColorPair forStatus(OrderStatus status) {
    switch (status) {
      case OrderStatus.pending:
        return const StatusColorPair(
          background: Color(0xFFFFF8E1),
          foreground: Color(0xFF8D4E00),
          border: Color(0xFFFFB300),
        );
      case OrderStatus.delivering:
        return const StatusColorPair(
          background: Color(0xFFE3F2FD),
          foreground: Color(0xFF0D47A1),
          border: Color(0xFF1E88E5),
        );
      case OrderStatus.delivered:
        return const StatusColorPair(
          background: Color(0xFFE8F5E9),
          foreground: Color(0xFF1B5E20),
          border: Color(0xFF43A047),
        );
      case OrderStatus.cancelled:
        return urgentAlertSoft;
    }
  }
}

/// [ThemeExtension] exposing the 4 distinct [FlowerTypePalette] tokens on [ThemeData].
@immutable
class FlowerTypeTheme extends ThemeExtension<FlowerTypeTheme> {
  const FlowerTypeTheme({
    required this.bouquet,
    required this.basket,
    required this.stand,
    required this.wreath,
  });

  static const FlowerTypeTheme light = FlowerTypeTheme(
    bouquet: FlowerTypeColors.bouquet,
    basket: FlowerTypeColors.basket,
    stand: FlowerTypeColors.stand,
    wreath: FlowerTypeColors.wreath,
  );

  final FlowerTypePalette bouquet;
  final FlowerTypePalette basket;
  final FlowerTypePalette stand;
  final FlowerTypePalette wreath;

  FlowerTypePalette paletteFor(FlowerType type) {
    switch (type) {
      case FlowerType.bouquet:
        return bouquet;
      case FlowerType.basket:
        return basket;
      case FlowerType.stand:
        return stand;
      case FlowerType.wreath:
        return wreath;
    }
  }

  @override
  FlowerTypeTheme copyWith({
    FlowerTypePalette? bouquet,
    FlowerTypePalette? basket,
    FlowerTypePalette? stand,
    FlowerTypePalette? wreath,
  }) {
    return FlowerTypeTheme(
      bouquet: bouquet ?? this.bouquet,
      basket: basket ?? this.basket,
      stand: stand ?? this.stand,
      wreath: wreath ?? this.wreath,
    );
  }

  @override
  FlowerTypeTheme lerp(ThemeExtension<FlowerTypeTheme>? other, double t) {
    if (other is! FlowerTypeTheme) {
      return this;
    }
    return FlowerTypeTheme(
      bouquet: FlowerTypePalette.lerp(bouquet, other.bouquet, t),
      basket: FlowerTypePalette.lerp(basket, other.basket, t),
      stand: FlowerTypePalette.lerp(stand, other.stand, t),
      wreath: FlowerTypePalette.lerp(wreath, other.wreath, t),
    );
  }
}

/// Convenience extension on [BuildContext] for reading [FlowerTypePalette].
extension FlowerTypeThemeContextX on BuildContext {
  FlowerTypeTheme get flowerTypeTheme =>
      Theme.of(this).extension<FlowerTypeTheme>() ?? FlowerTypeTheme.light;

  FlowerTypePalette flowerTypePalette(FlowerType type) =>
      flowerTypeTheme.paletteFor(type);
}
