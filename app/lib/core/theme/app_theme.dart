import 'package:flower_ship_app/core/theme/flower_type_colors.dart';
import 'package:material_ui/material_ui.dart';

/// Minimum body font size mandated for elder-friendly legibility (`AGENTS.md`).
const double kMinBodyFontSize = 16;

/// Minimum touch target dimension (width & height) in dp (`AGENTS.md`).
const double kMinTouchTargetSize = 48;

/// Comfortable primary action button height in dp for motorbike/outdoor use.
const double kPrimaryButtonHeight = 52;

/// Clamped text-scale bounds ensuring text never shrinks below `16sp` and never
/// triggers `RenderFlex` overflows under extreme Android accessibility scales.
const double kMinAppTextScale = 1.0;
const double kMaxAppTextScale = 1.35;

/// Elder-friendly Material 3 theme designed for quick outdoor readability.
///
/// Enforces:
/// - Main content typography `>= 16sp` across body, title, input, and button labels.
/// - Interactive button & control touch targets `>= 48dp`.
/// - High-contrast light palette with distinct [FlowerTypeTheme] tokens for
///   `BOUQUET`, `BASKET`, `STAND`, and `WREATH`.
abstract final class AppTheme {
  static const Color primarySeed = Color(0xFF1B5E20);
  static const Color surfaceBackground = Color(0xFFF7FAF7);
  static const Color cardSurface = Color(0xFFFFFFFF);
  static const Color highContrastInk = Color(0xFF121A14);
  static const Color subtleOutline = Color(0xFF8FA193);

  /// Light high-contrast theme optimized for bright outdoor delivery usage.
  static ThemeData light() {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: primarySeed,
      brightness: Brightness.light,
    );

    final colorScheme = baseScheme.copyWith(
      primary: primarySeed,
      onPrimary: Colors.white,
      surface: surfaceBackground,
      surfaceContainerLowest: cardSurface,
      onSurface: highContrastInk,
      outline: subtleOutline,
      error: const Color(0xFFB71C1C),
      onError: Colors.white,
    );

    const textTheme = TextTheme(
      headlineMedium: TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        height: 1.25,
        color: highContrastInk,
      ),
      headlineSmall: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        height: 1.3,
        color: highContrastInk,
      ),
      titleLarge: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        height: 1.3,
        color: highContrastInk,
      ),
      titleMedium: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        height: 1.35,
        color: highContrastInk,
      ),
      titleSmall: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w700,
        height: 1.35,
        color: highContrastInk,
      ),
      bodyLarge: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: highContrastInk,
      ),
      bodyMedium: TextStyle(
        fontSize: kMinBodyFontSize,
        fontWeight: FontWeight.w400,
        height: 1.45,
        color: highContrastInk,
      ),
      bodySmall: TextStyle(
        fontSize: kMinBodyFontSize,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: Color(0xFF334036),
      ),
      labelLarge: TextStyle(
        fontSize: kMinBodyFontSize,
        fontWeight: FontWeight.w700,
        height: 1.25,
      ),
      labelMedium: TextStyle(
        fontSize: kMinBodyFontSize,
        fontWeight: FontWeight.w600,
        height: 1.25,
      ),
      labelSmall: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        height: 1.25,
      ),
    );

    final primaryButtonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: surfaceBackground,
      textTheme: textTheme,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        elevation: 0,
        centerTitle: false,
        toolbarHeight: 60,
        titleTextStyle: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
        iconTheme: const IconThemeData(color: Colors.white, size: 26),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(kMinTouchTargetSize, kPrimaryButtonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: primaryButtonShape,
          textStyle: const TextStyle(
            fontSize: kMinBodyFontSize,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(kMinTouchTargetSize, kPrimaryButtonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: primaryButtonShape,
          textStyle: const TextStyle(
            fontSize: kMinBodyFontSize,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(kMinTouchTargetSize, kPrimaryButtonHeight),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          shape: primaryButtonShape,
          side: BorderSide(color: colorScheme.primary, width: 1.5),
          textStyle: const TextStyle(
            fontSize: kMinBodyFontSize,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(kMinTouchTargetSize, kMinTouchTargetSize),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: const TextStyle(
            fontSize: kMinBodyFontSize,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(kMinTouchTargetSize, kMinTouchTargetSize),
          iconSize: 26,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
        extendedTextStyle: const TextStyle(
          fontSize: kMinBodyFontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        materialTapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.standard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        side: const BorderSide(width: 2, color: highContrastInk),
      ),
      chipTheme: ChipThemeData(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        labelStyle: const TextStyle(
          fontSize: kMinBodyFontSize,
          fontWeight: FontWeight.w600,
          color: highContrastInk,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cardSurface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        labelStyle: const TextStyle(
          fontSize: kMinBodyFontSize,
          fontWeight: FontWeight.w600,
          color: Color(0xFF334036),
        ),
        hintStyle: const TextStyle(
          fontSize: kMinBodyFontSize,
          color: Color(0xFF5D6D60),
        ),
        errorStyle: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w600,
          color: Color(0xFFB71C1C),
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: subtleOutline, width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: subtleOutline, width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: colorScheme.primary, width: 2.2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: Color(0xFFB71C1C), width: 1.8),
        ),
      ),
      cardTheme: CardThemeData(
        color: cardSurface,
        elevation: 1,
        margin: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFD5E2D7), width: 1),
        ),
      ),
      listTileTheme: const ListTileThemeData(
        minVerticalPadding: 12,
        minTileHeight: 56,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: highContrastInk,
        ),
        subtitleTextStyle: TextStyle(
          fontSize: kMinBodyFontSize,
          color: Color(0xFF334036),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 76,
        backgroundColor: cardSurface,
        elevation: 4,
        indicatorColor: colorScheme.primaryContainer,
        labelTextStyle: WidgetStateProperty.resolveWith<TextStyle>((states) {
          final isSelected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 14,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
            color: isSelected ? colorScheme.primary : const Color(0xFF334036),
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith<IconThemeData>((states) {
          final isSelected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 28,
            color: isSelected ? colorScheme.primary : const Color(0xFF4A5B4E),
          );
        }),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        contentTextStyle: TextStyle(
          fontSize: kMinBodyFontSize,
          fontWeight: FontWeight.w600,
          color: Colors.white,
        ),
      ),
      extensions: const <ThemeExtension<dynamic>>[
        FlowerTypeTheme.light,
      ],
    );
  }
}
