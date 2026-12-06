import 'package:flower_ship_app/core/models/order_enums.dart';
import 'package:flower_ship_app/core/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('AppTheme elder-friendly constraints', () {
    final theme = AppTheme.light();

    test('enforces >= 16sp typography on primary body, title, and label styles', () {
      expect(theme.useMaterial3, isTrue);

      final textTheme = theme.textTheme;
      expect(textTheme.bodyLarge?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.bodyMedium?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.bodySmall?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.titleLarge?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.titleMedium?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.titleSmall?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.labelLarge?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
      expect(textTheme.labelMedium?.fontSize, greaterThanOrEqualTo(kMinBodyFontSize));
    });

    test('enforces >= 48dp minimum touch targets on all button themes', () {
      Size? resolveMinSize(ButtonStyle? style) =>
          style?.minimumSize?.resolve(const <WidgetState>{});

      TextStyle? resolveTextStyle(ButtonStyle? style) =>
          style?.textStyle?.resolve(const <WidgetState>{});

      final buttonStyles = <ButtonStyle?>[
        theme.filledButtonTheme.style,
        theme.elevatedButtonTheme.style,
        theme.outlinedButtonTheme.style,
        theme.textButtonTheme.style,
      ];

      for (final style in buttonStyles) {
        final minSize = resolveMinSize(style);
        expect(minSize, isNotNull);
        expect(minSize!.width, greaterThanOrEqualTo(kMinTouchTargetSize));
        expect(minSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));

        final textStyle = resolveTextStyle(style);
        expect(
          textStyle?.fontSize,
          greaterThanOrEqualTo(kMinBodyFontSize),
        );
      }

      final iconMinSize = resolveMinSize(theme.iconButtonTheme.style);
      expect(iconMinSize, isNotNull);
      expect(iconMinSize!.width, greaterThanOrEqualTo(kMinTouchTargetSize));
      expect(iconMinSize.height, greaterThanOrEqualTo(kMinTouchTargetSize));
    });

    test('registers distinct FlowerTypeTheme palettes for all 4 flower types', () {
      final ext = theme.extension<FlowerTypeTheme>();
      expect(ext, isNotNull);

      final palettes = FlowerType.values
          .map((type) => ext!.paletteFor(type))
          .toList(growable: false);

      expect(palettes.map((p) => p.background).toSet(), hasLength(4));
      expect(palettes.map((p) => p.foreground).toSet(), hasLength(4));
      expect(palettes.map((p) => p.border).toSet(), hasLength(4));
      expect(palettes.map((p) => p.badge).toSet(), hasLength(4));
      expect(palettes.map((p) => p.icon).toSet(), hasLength(4));

      for (final type in FlowerType.values) {
        expect(ext!.paletteFor(type), FlowerTypeColors.of(type));
      }
    });

    test('provides distinct status color pairs and supports ThemeExtension lerp/copyWith', () {
      final statusPairs = OrderStatus.values
          .map(FlowerTypeColors.forStatus)
          .toList(growable: false);
      expect(statusPairs.map((pair) => pair.background).toSet(), hasLength(4));

      const base = FlowerTypeTheme.light;
      final copied = base.copyWith(bouquet: FlowerTypeColors.wreath);
      expect(copied.bouquet, FlowerTypeColors.wreath);
      expect(copied.basket, base.basket);

      final mid = base.lerp(copied, 0.5);
      expect(mid.basket, base.basket);
    });
  });
}
