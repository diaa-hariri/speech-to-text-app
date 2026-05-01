import 'package:flutter/material.dart';

import 'app_radii.dart';
import 'app_semantic.dart';

/// Centralized theme. Two builders, one shared seed; every screen reads
/// tokens via `Theme.of(context)` and `AppSemantic.of(context)` so toggling
/// dark/light is automatic.
class AppTheme {
  AppTheme._();

  /// Source-of-truth seed color. Modern indigo — productivity-coded but warm.
  static const Color seed = Color(0xFF5B5BFF);

  static const Color _lightBg = Color(0xFFFAFAF7);
  static const Color _darkBg = Color(0xFF0B0C0F);
  static const Color _lightSurface = Color(0xFFFFFFFF);
  // Slightly lifted from the dark scaffold so cards feel layered, not flat.
  static const Color _darkSurface = Color(0xFF15171C);
  static const Color _lightSubtle = Color(0xFFF4F4EE);
  static const Color _darkSubtle = Color(0xFF1C1F26);

  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final isDark = b == Brightness.dark;
    final cs = ColorScheme.fromSeed(seedColor: seed, brightness: b);

    final base = ThemeData(useMaterial3: true, colorScheme: cs);

    return base.copyWith(
      scaffoldBackgroundColor: isDark ? _darkBg : _lightBg,
      appBarTheme: AppBarTheme(
        elevation: 0,
        // Subtle tint when content scrolls under — lifts the AppBar without
        // a hard line. Stronger in dark to compensate for low contrast.
        scrolledUnderElevation: isDark ? 1.5 : 1.0,
        surfaceTintColor: cs.surfaceTint,
        backgroundColor: isDark ? _darkBg : _lightBg,
        foregroundColor: cs.onSurface,
        centerTitle: true,
        titleTextStyle: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: isDark ? _darkSurface : _lightSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.md),
          // Borders are barely visible in dark mode — surface step does the
          // separation. In light mode the hairline is the primary divider.
          side: BorderSide(
            color: cs.outlineVariant.withValues(alpha: isDark ? 0.18 : 0.5),
            width: 1,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          textStyle: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.md),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.sm),
          ),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: cs.outlineVariant.withValues(alpha: isDark ? 0.22 : 0.5),
        thickness: 1,
        space: 1,
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: cs.primary,
        linearMinHeight: 3,
      ),
      extensions: [
        AppSemantic(
          recordingAccent: const Color(0xFFFF6A4D),
          successAccent: isDark
              ? const Color(0xFF4ADE80)
              : const Color(0xFF2E9D6E),
          processingAccent: cs.primary,
          subtleSurface: isDark ? _darkSubtle : _lightSubtle,
        ),
      ],
    );
  }
}
