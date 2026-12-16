import 'package:material_ui/material_ui.dart';

/// Semantic surface and ink tokens for Speechie's crisp, modern desktop & mobile
/// design system (inspired by Linear, Notion, and Granola).
@immutable
class SpeechieColors extends ThemeExtension<SpeechieColors> {
  const SpeechieColors({
    required this.canvas,
    required this.sidebarBg,
    required this.listPaneBg,
    required this.surface,
    required this.surfaceSubtle,
    required this.surfaceHover,
    required this.border,
    required this.borderStrong,
    required this.inkPrimary,
    required this.inkSecondary,
    required this.inkMuted,
    required this.accent,
    required this.accentSoft,
    required this.success,
    required this.successSoft,
    required this.warning,
    required this.warningSoft,
    required this.danger,
    required this.dangerSoft,
  });

  final Color canvas;
  final Color sidebarBg;
  final Color listPaneBg;
  final Color surface;
  final Color surfaceSubtle;
  final Color surfaceHover;
  final Color border;
  final Color borderStrong;
  final Color inkPrimary;
  final Color inkSecondary;
  final Color inkMuted;
  final Color accent;
  final Color accentSoft;
  final Color success;
  final Color successSoft;
  final Color warning;
  final Color warningSoft;
  final Color danger;
  final Color dangerSoft;

  static const light = SpeechieColors(
    canvas: Color(0xFFF8FAFC),
    sidebarBg: Color(0xFFF1F5F9),
    listPaneBg: Color(0xFFF8FAFC),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFF1F5F9),
    surfaceHover: Color(0xFFE2E8F0),
    border: Color(0xFFE2E8F0),
    borderStrong: Color(0xFFCBD5E1),
    inkPrimary: Color(0xFF0F172A),
    inkSecondary: Color(0xFF475569),
    inkMuted: Color(0xFF64748B),
    accent: Color(0xFF4F46E5),
    accentSoft: Color(0xFFEEF2FF),
    success: Color(0xFF059669),
    successSoft: Color(0xFFECFDF5),
    warning: Color(0xFFD97706),
    warningSoft: Color(0xFFFFFBEB),
    danger: Color(0xFFE11D48),
    dangerSoft: Color(0xFFFFF1F2),
  );

  static const dark = SpeechieColors(
    canvas: Color(0xFF0B0E14),
    sidebarBg: Color(0xFF0F131B),
    listPaneBg: Color(0xFF11151E),
    surface: Color(0xFF161B26),
    surfaceSubtle: Color(0xFF1C2230),
    surfaceHover: Color(0xFF252D3F),
    border: Color(0xFF232A3B),
    borderStrong: Color(0xFF333D54),
    inkPrimary: Color(0xFFF1F5F9),
    inkSecondary: Color(0xFFA0AEC0),
    inkMuted: Color(0xFF7B879B),
    accent: Color(0xFF818CF8),
    accentSoft: Color(0xFF1E2244),
    success: Color(0xFF34D399),
    successSoft: Color(0xFF102A22),
    warning: Color(0xFFFBBF24),
    warningSoft: Color(0xFF2E2411),
    danger: Color(0xFFFB7185),
    dangerSoft: Color(0xFF2F151E),
  );

  static SpeechieColors of(BuildContext context) {
    return Theme.of(context).extension<SpeechieColors>() ??
        (Theme.of(context).brightness == Brightness.dark ? dark : light);
  }

  @override
  SpeechieColors copyWith({
    Color? canvas,
    Color? sidebarBg,
    Color? listPaneBg,
    Color? surface,
    Color? surfaceSubtle,
    Color? surfaceHover,
    Color? border,
    Color? borderStrong,
    Color? inkPrimary,
    Color? inkSecondary,
    Color? inkMuted,
    Color? accent,
    Color? accentSoft,
    Color? success,
    Color? successSoft,
    Color? warning,
    Color? warningSoft,
    Color? danger,
    Color? dangerSoft,
  }) {
    return SpeechieColors(
      canvas: canvas ?? this.canvas,
      sidebarBg: sidebarBg ?? this.sidebarBg,
      listPaneBg: listPaneBg ?? this.listPaneBg,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      surfaceHover: surfaceHover ?? this.surfaceHover,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      inkPrimary: inkPrimary ?? this.inkPrimary,
      inkSecondary: inkSecondary ?? this.inkSecondary,
      inkMuted: inkMuted ?? this.inkMuted,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      success: success ?? this.success,
      successSoft: successSoft ?? this.successSoft,
      warning: warning ?? this.warning,
      warningSoft: warningSoft ?? this.warningSoft,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
    );
  }

  @override
  SpeechieColors lerp(ThemeExtension<SpeechieColors>? other, double t) {
    if (other is! SpeechieColors) return this;
    return SpeechieColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      sidebarBg: Color.lerp(sidebarBg, other.sidebarBg, t)!,
      listPaneBg: Color.lerp(listPaneBg, other.listPaneBg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      inkPrimary: Color.lerp(inkPrimary, other.inkPrimary, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      success: Color.lerp(success, other.success, t)!,
      successSoft: Color.lerp(successSoft, other.successSoft, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      warningSoft: Color.lerp(warningSoft, other.warningSoft, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
    );
  }
}

/// Crisp, modern cross-platform theme for Speechie:
/// cool slate neutrals, deep obsidian dark mode, and refined indigo accents.
class SpeechieTheme {
  /// Harmonious modern speaker hues (`Spreker 1`, `Spreker 2`, …).
  static const List<Color> speakerPaletteLight = [
    Color(0xFF4F46E5), // Indigo
    Color(0xFF0D9488), // Teal
    Color(0xFF7C3AED), // Violet
    Color(0xFF0284C7), // Sky blue
    Color(0xFFD97706), // Amber
    Color(0xFFDB2777), // Rose
  ];

  static const List<Color> speakerPaletteDark = [
    Color(0xFF818CF8), // Indigo light
    Color(0xFF2DD4BF), // Teal light
    Color(0xFFA78BFA), // Violet light
    Color(0xFF38BDF8), // Sky light
    Color(0xFFFBBF24), // Amber light
    Color(0xFFF472B6), // Rose light
  ];

  static Color speakerColor(int index, Brightness brightness) {
    final palette = brightness == Brightness.dark
        ? speakerPaletteDark
        : speakerPaletteLight;
    return palette[index.abs() % palette.length];
  }

  static ThemeData light() => _buildTheme(
        brightness: Brightness.light,
        tokens: SpeechieColors.light,
        onPrimary: Colors.white,
      );

  static ThemeData dark() => _buildTheme(
        brightness: Brightness.dark,
        tokens: SpeechieColors.dark,
        onPrimary: const Color(0xFF0B0E14),
      );

  static ThemeData _buildTheme({
    required Brightness brightness,
    required SpeechieColors tokens,
    required Color onPrimary,
  }) {
    final isDark = brightness == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: tokens.accent,
      brightness: brightness,
      primary: tokens.accent,
      onPrimary: onPrimary,
      surface: tokens.surface,
      onSurface: tokens.inkPrimary,
      surfaceContainerHighest: tokens.surfaceSubtle,
      outline: tokens.borderStrong,
      outlineVariant: tokens.border,
      error: tokens.danger,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: tokens.canvas,
      dividerColor: tokens.border,
      extensions: [tokens],
      visualDensity: VisualDensity.standard,
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.canvas,
        foregroundColor: tokens.inkPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
          color: tokens.inkPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: tokens.border),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: tokens.border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.surface,
        surfaceTintColor: Colors.transparent,
        elevation: isDark ? 8 : 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: tokens.border),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? const Color(0xFF232A3B) : const Color(0xFF0F172A),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.accent,
          foregroundColor: onPrimary,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.inkPrimary,
          side: BorderSide(color: tokens.borderStrong),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tokens.accent,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          textStyle: const TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: tokens.inkSecondary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(9),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.surface,
        isDense: true,
        hintStyle: TextStyle(color: tokens.inkMuted, fontSize: 13.5),
        labelStyle: TextStyle(color: tokens.inkSecondary, fontSize: 13.5),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tokens.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tokens.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: tokens.accent, width: 1.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: tokens.surfaceSubtle,
        selectedColor: tokens.accentSoft,
        side: BorderSide(color: tokens.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        labelStyle: TextStyle(
          color: tokens.inkPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.border,
        thickness: 1,
        space: 1,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return tokens.inkMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return tokens.accent;
          return tokens.surfaceHover;
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
        activeTrackColor: tokens.accent,
        inactiveTrackColor: tokens.borderStrong,
        thumbColor: tokens.accent,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: tokens.accentSoft,
        height: 64,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected ? tokens.accent : tokens.inkMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 21,
            color: selected ? tokens.accent : tokens.inkSecondary,
          );
        }),
      ),
      textTheme: TextTheme(
        headlineLarge: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.7,
          height: 1.2,
          color: tokens.inkPrimary,
        ),
        headlineMedium: TextStyle(
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          height: 1.25,
          color: tokens.inkPrimary,
        ),
        titleLarge: TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.35,
          color: tokens.inkPrimary,
        ),
        titleMedium: TextStyle(
          fontSize: 14.5,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.15,
          color: tokens.inkPrimary,
        ),
        titleSmall: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: tokens.inkPrimary,
        ),
        bodyLarge: TextStyle(
          fontSize: 14.5,
          height: 1.6,
          color: tokens.inkPrimary,
        ),
        bodyMedium: TextStyle(
          fontSize: 13.5,
          height: 1.5,
          color: tokens.inkPrimary,
        ),
        bodySmall: TextStyle(
          fontSize: 12,
          height: 1.4,
          color: tokens.inkMuted,
        ),
        labelMedium: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
          color: tokens.inkSecondary,
        ),
        labelSmall: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
          color: tokens.inkMuted,
        ),
      ),
    );
  }
}
