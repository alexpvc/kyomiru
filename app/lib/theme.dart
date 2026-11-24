import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart';

/// The app's look: neutral graphite surfaces so the cover art is the color on
/// screen, and the accent only marks what matters (selection, progress).
class AppTheme {
  AppTheme._();

  static const _ease = Cubic(0.22, 1, 0.36, 1);

  /// Shared easing curve for every animation in the app.
  static const ease = _ease;

  static ThemeData build(
    Color accent,
    Brightness brightness, {
    bool pureBlack = false,
  }) {
    final dark = brightness == Brightness.dark;

    // Neutral ramp (graphite). Surfaces never take the accent's tint.
    final bg = dark
        ? (pureBlack ? Colors.black : const Color(0xFF141415))
        : const Color(0xFFFAFAFA);
    final low = dark
        ? (pureBlack ? const Color(0xFF0A0A0A) : const Color(0xFF19191B))
        : Colors.white;
    final mid = dark
        ? (pureBlack ? const Color(0xFF121213) : const Color(0xFF1E1E20))
        : const Color(0xFFF4F4F5);
    final high = dark
        ? (pureBlack ? const Color(0xFF1A1A1B) : const Color(0xFF232325))
        : const Color(0xFFEDEDEF);
    final highest = dark
        ? (pureBlack ? const Color(0xFF222224) : const Color(0xFF2A2A2D))
        : const Color(0xFFE4E4E7);
    final text = dark ? const Color(0xFFEDEDED) : const Color(0xFF171717);
    final text2 = dark ? const Color(0xFFA1A1A6) : const Color(0xFF525252);
    final text3 = dark ? const Color(0xFF85858B) : const Color(0xFF737373);
    final hairline = text.withValues(alpha: 0.08);

    // On light screens a bright accent needs a darker shade to stay readable.
    final primary = dark ? accent : Color.lerp(accent, Colors.black, 0.3)!;
    final onPrimary = primary.computeLuminance() > 0.4
        ? const Color(0xFF141415)
        : Colors.white;

    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
        ).copyWith(
          primary: primary,
          onPrimary: onPrimary,
          // "Container" colors are neutral steps, not accent tints.
          primaryContainer: high,
          onPrimaryContainer: text,
          secondary: text2,
          onSecondary: bg,
          secondaryContainer: high,
          onSecondaryContainer: text,
          surface: bg,
          onSurface: text,
          onSurfaceVariant: text2,
          surfaceContainerLowest: bg,
          surfaceContainerLow: low,
          surfaceContainer: mid,
          surfaceContainerHigh: high,
          surfaceContainerHighest: highest,
          outline: text3,
          outlineVariant: hairline,
          surfaceTint: Colors.transparent,
        );

    final base = ThemeData(colorScheme: scheme, brightness: brightness);
    final textTheme = GoogleFonts.interTextTheme(base.textTheme)
        .apply(bodyColor: text, displayColor: text);
    RoundedRectangleBorder r(double v) =>
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(v));

    return base.copyWith(
      textTheme: textTheme,
      scaffoldBackgroundColor: bg,
      dividerTheme: DividerThemeData(color: hairline, space: 1, thickness: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      // Primary button: off-white on dark, near-black on light. The accent
      // stays for selection and progress instead.
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: text,
          foregroundColor: bg,
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          shape: r(10),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            fontSize: 15,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          side: BorderSide(color: text.withValues(alpha: 0.14)),
          minimumSize: const Size(64, 48),
          shape: r(10),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: text, shape: r(8)),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: text2),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(r(10)),
          side: WidgetStatePropertyAll(BorderSide(color: hairline)),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? highest : low,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? text : text2,
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: text,
        unselectedLabelColor: text2,
        indicatorColor: primary,
        dividerColor: hairline,
        labelStyle: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w500),
        unselectedLabelStyle: textTheme.titleSmall,
      ),
      searchBarTheme: SearchBarThemeData(
        elevation: const WidgetStatePropertyAll(0),
        backgroundColor: WidgetStatePropertyAll(high),
        shape: WidgetStatePropertyAll(r(12)),
        side: WidgetStatePropertyAll(BorderSide(color: hairline)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: low,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: low,
        surfaceTintColor: Colors.transparent,
        shape: r(16),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: highest,
        contentTextStyle: textTheme.bodyMedium,
        shape: r(10),
      ),
      listTileTheme: ListTileThemeData(iconColor: text3),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: highest,
      ),
      pageTransitionsTheme: base.pageTransitionsTheme,
    );
  }
}
