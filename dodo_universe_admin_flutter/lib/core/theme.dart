import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// DODO Universe Admin Panel — Clean Black & White Primary + Semantic Status Palette.
///
/// Primary UI uses White (#FFFFFF) and Black (#000000);
/// functional statuses use semantic Green, Amber, Red, and Blue.
class AdminTheme {
  static const Color white = Color(0xFFFFFFFF);
  static const Color black = Color(0xFF000000);

  // Primary tokens mapped to #000000 / #FFFFFF
  static const Color primary = black;
  static const Color pine700 = black;
  static const Color pine600 = black;
  static const Color pine800 = black;
  static const Color pine900 = black;
  static const Color pine50 = white;
  static const Color pine100 = white;

  // Background and Canvas (refined neutral hierarchy)
  static const Color background = Color(0xFFF9FAFB);
  static const Color surface = white;
  static const Color surfaceAlt = Color(0xFFF3F4F6);
  static const Color border = Color(0xFFE5E7EB);
  static const Color borderLight = Color(0xFFF3F4F6);

  // Typography Neutrals
  static const Color textPrimary = Color(0xFF111827);
  static const Color textSecondary = Color(0xFF6B7280);
  static const Color textMuted = Color(0xFF9CA3AF);

  // Semantic Status Tokens (functional statuses & validation)
  static const Color success = Color(0xFF16A34A);
  static const Color successBg = Color(0xFFECFDF5);
  static const Color successBorder = Color(0xFFBBF7D0);
  static const Color warning = Color(0xFFD97706);
  static const Color warningBg = Color(0xFFFFFBEB);
  static const Color warningBorder = Color(0xFFFDE68A);
  static const Color error = Color(0xFFDC2626);
  static const Color errorLight = Color(0xFFFEE2E2);
  static const Color errorBg = Color(0xFFFEF2F2);
  static const Color errorBorder = Color(0xFFFECACA);
  static const Color info = Color(0xFF2563EB);
  static const Color infoBg = Color(0xFFEFF6FF);
  static const Color infoBorder = Color(0xFFBFDBFE);

  // Pastel KPI & Category Accent Tokens
  static const Color purple = Color(0xFF7C3AED);
  static const Color purpleBg = Color(0xFFF5F3FF);
  static const Color teal = Color(0xFF0D9488);
  static const Color tealBg = Color(0xFFF0FDFA);
  static const Color orange = Color(0xFFEA580C);
  static const Color orangeBg = Color(0xFFFFF7ED);

  static ThemeData get lightTheme => themeData;

  static ThemeData get themeData {
    final textTheme = GoogleFonts.plusJakartaSansTextTheme().apply(
      bodyColor: black,
      displayColor: black,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: background,
      canvasColor: white,
      dividerColor: border,
      splashFactory: NoSplash.splashFactory,
      colorScheme: const ColorScheme(
        brightness: Brightness.light,
        primary: black,
        onPrimary: white,
        primaryContainer: black,
        onPrimaryContainer: white,
        secondary: black,
        onSecondary: white,
        secondaryContainer: surfaceAlt,
        onSecondaryContainer: textPrimary,
        error: error,
        onError: white,
        surface: white,
        onSurface: textPrimary,
        surfaceContainerLowest: white,
        surfaceContainerLow: background,
        surfaceContainer: surfaceAlt,
        surfaceContainerHigh: surfaceAlt,
        surfaceContainerHighest: border,
        outline: border,
        outlineVariant: border,
      ),
      textTheme: textTheme,
      iconTheme: const IconThemeData(color: textPrimary),
      dividerTheme: const DividerThemeData(color: border, thickness: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: black,
        linearTrackColor: border,
        circularTrackColor: border,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: white,
        foregroundColor: black,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        iconTheme: const IconThemeData(color: black),
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: black,
          fontWeight: FontWeight.w700,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: black,
          foregroundColor: white,
          disabledBackgroundColor: white,
          disabledForegroundColor: black,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: black, width: 1.0),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: white,
          foregroundColor: black,
          side: const BorderSide(color: black, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: black),
      ),
      cardTheme: CardThemeData(
        color: white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border, width: 1.0),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: border, width: 1.0),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: white,
        selectedColor: black,
        surfaceTintColor: Colors.transparent,
        checkmarkColor: white,
        labelStyle:
            const TextStyle(color: textPrimary, fontWeight: FontWeight.w500),
        secondaryLabelStyle:
            const TextStyle(color: white, fontWeight: FontWeight.w700),
        side: const BorderSide(color: border, width: 1.0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(white),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? success : border,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? success : border,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? black : white,
        ),
        checkColor: WidgetStateProperty.all(white),
        side: const BorderSide(color: textSecondary, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.all(black),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: black,
        contentTextStyle: TextStyle(color: white, fontWeight: FontWeight.w600),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: white,
        labelStyle: const TextStyle(color: textSecondary),
        hintStyle: const TextStyle(color: textMuted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: textPrimary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: error, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: error, width: 2.0),
        ),
        errorStyle: const TextStyle(
          color: error,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }
}
