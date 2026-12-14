import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// DODO Universe Design System — Clean Black & White Primary + Semantic Status Palette.
///
/// Primary Interface Palette:
/// - White: #FFFFFF (dominant backgrounds, cards, headers, inputs, dialogs)
/// - Black: #000000 (typography, icons, borders, dividers, primary buttons, selected states)
///
/// Semantic Status Palette (functional status & validation feedback only):
/// - Success / Approved / Active: Green (#15803D / #ECFDF5 / #86EFAC)
/// - Warning / Pending / Waiting: Amber (#B45309 / #FFFBEB / #FCD34D)
/// - Error / Rejected / Failed: Red (#DC2626 / #FEF2F2 / #FCA5A5)
/// - Info / In Progress / Notice: Blue (#0369A1 / #F0F9FF / #7DD3FC)
class AppTheme {
  static const Color white = Color(0xFFFFFFFF);
  static const Color black = Color(0xFF000000);

  // Primary UI aliases mapped to Black & White
  static const Color primaryGreen = black;
  static const Color primaryColor = black;
  static const Color primaryGreenDark = black;
  static const Color primaryGreenLight = white;

  static const Color accentOrange = black;
  static const Color accentOrangeDark = black;
  static const Color accentOrangeLight = white;

  static const Color backgroundLight = Color(0xFFF9FAFB);
  static const Color surfaceWhite = white;
  static const Color surfaceMuted = Color(0xFFF3F4F6);

  static const Color textPrimary = Color(0xFF111827);
  static const Color textSecondary = Color(0xFF6B7280);
  static const Color textMuted = Color(0xFF9CA3AF);

  static const Color borderSubtle = Color(0xFFE5E7EB);
  static const Color borderFocused = Color(0xFF111827);

  // Dark navigation / hero tokens (used in Vendor Portal drawer & welcome card)
  static const Color drawerDark = Color(0xFF121212);
  static const Color drawerSelected = Color(0xFF262626);
  static const Color drawerBorder = Color(0xFF3F3F46);
  static const Color drawerTextMuted = Color(0xFFA1A1AA);

  // Semantic Status Tokens
  static const Color successGreen = Color(0xFF16A34A);
  static const Color successBg = Color(0xFFECFDF5);
  static const Color successBorder = Color(0xFFBBF7D0);

  static const Color warningAmber = Color(0xFFD97706);
  static const Color warningBg = Color(0xFFFFFBEB);
  static const Color warningBorder = Color(0xFFFDE68A);

  static const Color errorRed = Color(0xFFDC2626);
  static const Color errorBg = Color(0xFFFEF2F2);
  static const Color errorBorder = Color(0xFFFECACA);

  static const Color infoBlue = Color(0xFF2563EB);
  static const Color infoBg = Color(0xFFEFF6FF);
  static const Color infoBorder = Color(0xFFBFDBFE);

  // Accent / Category Pastel Tokens (for KPI & Service Category Icons)
  static const Color purpleAccent = Color(0xFF7C3AED);
  static const Color purpleBg = Color(0xFFF5F3FF);
  static const Color tealAccent = Color(0xFF0D9488);
  static const Color tealBg = Color(0xFFF0FDFA);
  static const Color orangeAccent = Color(0xFFEA580C);
  static const Color orangeBg = Color(0xFFFFF7ED);

  // Border Radii
  static const double radiusSmall = 8.0;
  static const double radiusMedium = 12.0;
  static const double radiusLarge = 16.0;

  /// Builds the pure Black & White theme configuration for DODO Universe
  static ThemeData get lightTheme {
    final baseTextTheme = Typography.material2021().black;
    final textTheme =
        GoogleFonts.plusJakartaSansTextTheme(baseTextTheme).copyWith(
      displayLarge: GoogleFonts.plusJakartaSans(
        color: black,
        fontWeight: FontWeight.bold,
        fontSize: 32,
      ),
      headlineMedium: GoogleFonts.plusJakartaSans(
        color: black,
        fontWeight: FontWeight.bold,
        fontSize: 24,
      ),
      titleLarge: GoogleFonts.plusJakartaSans(
        color: black,
        fontWeight: FontWeight.w700,
        fontSize: 20,
      ),
      titleMedium: GoogleFonts.plusJakartaSans(
        color: black,
        fontWeight: FontWeight.w600,
        fontSize: 16,
      ),
      bodyLarge: GoogleFonts.plusJakartaSans(
        color: black,
        fontSize: 16,
        fontWeight: FontWeight.normal,
      ),
      bodyMedium: GoogleFonts.plusJakartaSans(
        color: black,
        fontSize: 14,
        fontWeight: FontWeight.normal,
      ),
      labelLarge: GoogleFonts.plusJakartaSans(
        color: black,
        fontWeight: FontWeight.w600,
        fontSize: 15,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: backgroundLight,
      canvasColor: white,
      dividerColor: borderSubtle,
      splashFactory: NoSplash.splashFactory,
      colorScheme: const ColorScheme(
        brightness: Brightness.light,
        primary: black,
        onPrimary: white,
        primaryContainer: black,
        onPrimaryContainer: white,
        secondary: black,
        onSecondary: white,
        secondaryContainer: surfaceMuted,
        onSecondaryContainer: textPrimary,
        error: errorRed,
        onError: white,
        surface: white,
        onSurface: textPrimary,
        surfaceContainerLowest: white,
        surfaceContainerLow: backgroundLight,
        surfaceContainer: surfaceMuted,
        surfaceContainerHigh: surfaceMuted,
        surfaceContainerHighest: borderSubtle,
        outline: borderSubtle,
        outlineVariant: borderSubtle,
      ),
      textTheme: textTheme,
      iconTheme: const IconThemeData(color: textPrimary),
      dividerTheme: const DividerThemeData(color: borderSubtle, thickness: 1),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: black,
        linearTrackColor: borderSubtle,
        circularTrackColor: borderSubtle,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle: textTheme.bodyMedium?.copyWith(color: textSecondary),
        hintStyle: textTheme.bodyMedium?.copyWith(color: textMuted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: borderSubtle, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: borderSubtle, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: borderFocused, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: errorRed, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(radiusMedium),
          borderSide: const BorderSide(color: errorRed, width: 2.0),
        ),
        errorStyle: const TextStyle(
          color: errorRed,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: black,
          foregroundColor: white,
          disabledBackgroundColor: white,
          disabledForegroundColor: black,
          elevation: 0,
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium),
            side: const BorderSide(color: black, width: 1.0),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: white,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: white,
          foregroundColor: black,
          disabledForegroundColor: black,
          minimumSize: const Size(64, 48),
          side: const BorderSide(color: black, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMedium),
          ),
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: black,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: black,
          textStyle: textTheme.labelLarge?.copyWith(
            fontWeight: FontWeight.w600,
            color: black,
          ),
        ),
      ),
      cardTheme: CardThemeData(
        color: white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLarge),
          side: const BorderSide(color: borderSubtle, width: 1.0),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusLarge),
          side: const BorderSide(color: borderSubtle, width: 1.0),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: white,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
          side: BorderSide(color: borderSubtle, width: 1.0),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: white,
        selectedColor: black,
        disabledColor: surfaceMuted,
        surfaceTintColor: Colors.transparent,
        checkmarkColor: white,
        labelStyle:
            const TextStyle(color: textPrimary, fontWeight: FontWeight.w500),
        secondaryLabelStyle:
            const TextStyle(color: white, fontWeight: FontWeight.w700),
        side: const BorderSide(color: borderSubtle, width: 1.0),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.all(white),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? successGreen
              : borderSubtle,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? successGreen
              : borderSubtle,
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
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: white,
        selectedItemColor: black,
        unselectedItemColor: textSecondary,
        elevation: 0,
        type: BottomNavigationBarType.fixed,
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: white,
        indicatorColor: black,
        selectedIconTheme: IconThemeData(color: white),
        unselectedIconTheme: IconThemeData(color: textSecondary),
        selectedLabelTextStyle: TextStyle(
          color: textPrimary,
          fontWeight: FontWeight.w700,
          fontSize: 12,
        ),
        unselectedLabelTextStyle: TextStyle(
          color: textSecondary,
          fontWeight: FontWeight.w500,
          fontSize: 12,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: white,
        foregroundColor: textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        shape: const Border(bottom: BorderSide(color: borderSubtle, width: 1)),
        iconTheme: const IconThemeData(color: textPrimary),
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: textPrimary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
