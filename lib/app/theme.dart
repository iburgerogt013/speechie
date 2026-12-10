import 'package:material_ui/material_ui.dart';

/// Calm, modern editorial theme for Speechie:
/// warm neutral paper/ink tones with a single subtle terracotta accent.
class SpeechieTheme {
  static const Color _accentLight = Color(0xFFA84A28);
  static const Color _accentDark = Color(0xFFE08E6D);

  static const Color _lightBg = Color(0xFFFAF8F4);
  static const Color _lightSurface = Color(0xFFFFFFFF);
  static const Color _lightSurfaceVariant = Color(0xFFF2EDE4);
  static const Color _lightBorder = Color(0xFFE4DDD1);
  static const Color _lightInk = Color(0xFF1E1C1A);
  static const Color _lightInkMuted = Color(0xFF6B655D);

  static const Color _darkBg = Color(0xFF151412);
  static const Color _darkSurface = Color(0xFF1F1D1A);
  static const Color _darkSurfaceVariant = Color(0xFF2A2723);
  static const Color _darkBorder = Color(0xFF3A352F);
  static const Color _darkInk = Color(0xFFF3EFE8);
  static const Color _darkInkMuted = Color(0xFFA79F94);

  /// Distinct, muted editorial hues for speakers (`Spreker 1`, `Spreker 2`, …).
  static const List<Color> speakerPaletteLight = [
    Color(0xFFA84A28), // Terracotta
    Color(0xFF2D6A6A), // Deep teal
    Color(0xFF5D5386), // Muted slate violet
    Color(0xFF6F7D3B), // Olive
    Color(0xFF9C6615), // Ochre
    Color(0xFF3B6488), // Steel blue
  ];

  static const List<Color> speakerPaletteDark = [
    Color(0xFFE08E6D),
    Color(0xFF72B5B5),
    Color(0xFFA89ED4),
    Color(0xFFB5C47C),
    Color(0xFFE0B26B),
    Color(0xFF83B1D6),
  ];

  static Color speakerColor(int index, Brightness brightness) {
    final palette = brightness == Brightness.dark
        ? speakerPaletteDark
        : speakerPaletteLight;
    return palette[index.abs() % palette.length];
  }

  static ThemeData light() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _accentLight,
      brightness: Brightness.light,
      primary: _accentLight,
      onPrimary: Colors.white,
      surface: _lightSurface,
      onSurface: _lightInk,
      surfaceContainerHighest: _lightSurfaceVariant,
      outlineVariant: _lightBorder,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: _lightBg,
      dividerColor: _lightBorder,
      appBarTheme: const AppBarTheme(
        backgroundColor: _lightBg,
        foregroundColor: _lightInk,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: _lightSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _lightBorder),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: _lightSurface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _lightBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _lightBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _accentLight, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: _lightSurfaceVariant,
        selectedColor: _accentLight.withValues(alpha: 0.14),
        side: const BorderSide(color: _lightBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: const TextStyle(color: _lightInk, fontSize: 13),
      ),
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.5,
          color: _lightInk,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: _lightInk,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: _lightInk,
        ),
        bodyLarge: TextStyle(fontSize: 15, height: 1.55, color: _lightInk),
        bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: _lightInk),
        bodySmall: TextStyle(fontSize: 12.5, color: _lightInkMuted),
      ),
    );
  }

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _accentDark,
      brightness: Brightness.dark,
      primary: _accentDark,
      onPrimary: const Color(0xFF1F120C),
      surface: _darkSurface,
      onSurface: _darkInk,
      surfaceContainerHighest: _darkSurfaceVariant,
      outlineVariant: _darkBorder,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: _darkBg,
      dividerColor: _darkBorder,
      appBarTheme: const AppBarTheme(
        backgroundColor: _darkBg,
        foregroundColor: _darkInk,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: _darkSurface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _darkBorder),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: _darkSurface,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _darkBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _darkBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: _accentDark, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: _darkSurfaceVariant,
        selectedColor: _accentDark.withValues(alpha: 0.2),
        side: const BorderSide(color: _darkBorder),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        labelStyle: const TextStyle(color: _darkInk, fontSize: 13),
      ),
      textTheme: const TextTheme(
        headlineMedium: TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.5,
          color: _darkInk,
        ),
        titleLarge: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: _darkInk,
        ),
        titleMedium: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: _darkInk,
        ),
        bodyLarge: TextStyle(fontSize: 15, height: 1.55, color: _darkInk),
        bodyMedium: TextStyle(fontSize: 14, height: 1.5, color: _darkInk),
        bodySmall: TextStyle(fontSize: 12.5, color: _darkInkMuted),
      ),
    );
  }
}
