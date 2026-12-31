import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

/// "Sky Horizon Split" (Varian F) Design System — KP-SPAMS Tirta Tama
/// Light: Header Biru Langit (#0959B8 → #0E7AE6 → #2595F2) • Kanvas #EEF3F8 • Kartu #FFFFFF • Border #D4E1EE
/// Dark:  Header Biru Malam (#0A2E5C → #0E4A8A → #1260B0) • Kanvas #09131F • Kartu #102033 • Border #1F3954
class M3Theme {
  M3Theme._();

  static const Color skyDeep = Color(0xFF0959B8);
  static const Color brandBlue = Color(0xFF0E7AE6);
  static const Color skyBright = Color(0xFF2595F2);
  static const Color waterAccent = Color(0xFF0E7AE6);
  static const Color waterLight = Color(0xFF4DA6FF);
  static const Color brandBlueSoft = Color(0xFFE0F0FF);
  static const Color successGreen = Color(0xFF047857);
  static const Color successSoft = Color(0xFFECFDF5);
  static const Color warningAmber = Color(0xFFB45309);
  static const Color warningSoft = Color(0xFFFEF3C7);
  static const Color dangerRed = Color(0xFFB91C1C);
  static const Color dangerSoft = Color(0xFFFEF2F2);

  static Color headerTopColor(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF0A2E5C)
          : skyDeep;

  static LinearGradient skyHeaderGradient(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark
        ? const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color(0xFF0A2E5C),
              Color(0xFF0E4A8A),
              Color(0xFF1260B0),
            ],
            stops: [0.0, 0.58, 1.0],
          )
        : const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              skyDeep,
              brandBlue,
              skyBright,
            ],
            stops: [0.0, 0.60, 1.0],
          );
  }

  static ThemeData light() => _buildTheme(Brightness.light);
  static ThemeData dark() => _buildTheme(Brightness.dark);

  static ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final baseScheme = ColorScheme.fromSeed(
      seedColor: brandBlue,
      brightness: brightness,
    );

    final scheme = isDark
        ? baseScheme.copyWith(
            primary: waterLight,
            onPrimary: const Color(0xFF06233F),
            primaryContainer: const Color(0xFF123659),
            onPrimaryContainer: const Color(0xFFCCE7FF),
            secondary: const Color(0xFF7DD3FC),
            onSecondary: const Color(0xFF06233F),
            secondaryContainer: const Color(0xFF142C45),
            onSecondaryContainer: const Color(0xFFE0F2FE),
            tertiary: const Color(0xFF34D399),
            onTertiary: const Color(0xFF064E3B),
            tertiaryContainer: const Color(0xFF083B2E),
            onTertiaryContainer: const Color(0xFFA7F3D0),
            error: const Color(0xFFF87171),
            onError: const Color(0xFF450A0A),
            errorContainer: const Color(0xFF6B1A1F),
            onErrorContainer: const Color(0xFFFECACA),
            surface: const Color(0xFF09131F),
            surfaceContainerLowest: const Color(0xFF050C15),
            surfaceContainerLow: const Color(0xFF102033),
            surfaceContainer: const Color(0xFF152A42),
            surfaceContainerHigh: const Color(0xFF1C3552),
            surfaceContainerHighest: const Color(0xFF234162),
            onSurface: const Color(0xFFEEF6FC),
            onSurfaceVariant: const Color(0xFF8AA8C5),
            outline: const Color(0xFF4A6B88),
            outlineVariant: const Color(0xFF1F3954),
            inverseSurface: const Color(0xFFEEF6FC),
            onInverseSurface: const Color(0xFF09131F),
          )
        : baseScheme.copyWith(
            primary: brandBlue,
            onPrimary: Colors.white,
            primaryContainer: brandBlueSoft,
            onPrimaryContainer: skyDeep,
            secondary: skyDeep,
            onSecondary: Colors.white,
            secondaryContainer: brandBlueSoft,
            onSecondaryContainer: skyDeep,
            tertiary: successGreen,
            onTertiary: Colors.white,
            tertiaryContainer: successSoft,
            onTertiaryContainer: successGreen,
            error: dangerRed,
            onError: Colors.white,
            errorContainer: dangerSoft,
            onErrorContainer: dangerRed,
            surface: const Color(0xFFEEF3F8),
            surfaceContainerLowest: Colors.white,
            surfaceContainerLow: Colors.white,
            surfaceContainer: const Color(0xFFE4EEF7),
            surfaceContainerHigh: const Color(0xFFD9E7F4),
            surfaceContainerHighest: const Color(0xFFCADCED),
            onSurface: const Color(0xFF0E2238),
            onSurfaceVariant: const Color(0xFF526C84),
            outline: const Color(0xFF88A3BC),
            outlineVariant: const Color(0xFFD4E1EE),
            inverseSurface: const Color(0xFF0E2238),
            onInverseSurface: const Color(0xFFEEF3F8),
          );

    final baseText = GoogleFonts.plusJakartaSansTextTheme(
      isDark ? ThemeData.dark().textTheme : ThemeData.light().textTheme,
    ).apply(
      bodyColor: scheme.onSurface,
      displayColor: scheme.onSurface,
    );

    final appBarBg = isDark ? const Color(0xFF0A2E5C) : skyDeep;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: scheme.surface,
      textTheme: baseText,
      iconTheme: IconThemeData(color: scheme.onSurface),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, thickness: 1),
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: appBarBg,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        systemOverlayStyle: SystemUiOverlayStyle.light,
        titleTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 16.5,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        margin: EdgeInsets.zero,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          textStyle: GoogleFonts.plusJakartaSans(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 46),
          foregroundColor: scheme.onSurface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: GoogleFonts.plusJakartaSans(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? scheme.surfaceContainer : Colors.white,
        hintStyle: GoogleFonts.plusJakartaSans(color: scheme.onSurfaceVariant, fontSize: 14),
        labelStyle: GoogleFonts.plusJakartaSans(color: scheme.onSurfaceVariant, fontSize: 14),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: scheme.primary, width: 1.8),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: isDark ? scheme.surfaceContainer : Colors.white,
        selectedColor: scheme.primaryContainer,
        checkmarkColor: scheme.onPrimaryContainer,
        shape: const StadiumBorder(),
        side: BorderSide(color: scheme.outlineVariant),
        labelStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
          color: scheme.onSurface,
        ),
        secondaryLabelStyle: GoogleFonts.plusJakartaSans(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: scheme.onPrimaryContainer,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        elevation: 0,
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primaryContainer,
        indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: scheme.primary, size: 22);
          }
          return IconThemeData(color: scheme.onSurfaceVariant, size: 22);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return GoogleFonts.plusJakartaSans(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: scheme.primary,
            );
          }
          return GoogleFonts.plusJakartaSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: scheme.onSurfaceVariant,
          );
        }),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: scheme.onSurface,
        ),
        contentTextStyle: GoogleFonts.plusJakartaSans(
          fontSize: 13.5,
          color: scheme.onSurfaceVariant,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: scheme.outline.withValues(alpha: 0.55),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: scheme.inverseSurface,
        contentTextStyle: GoogleFonts.plusJakartaSans(
          color: scheme.onInverseSurface,
          fontSize: 13,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }

  static Color warningBg(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF422006)
          : warningSoft;

  static Color warningFg(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFFFCD34D)
          : warningAmber;

  static TextStyle monoStyle(
    BuildContext context, {
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w600,
    Color? color,
  }) {
    return GoogleFonts.robotoMono(
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? Theme.of(context).colorScheme.onSurface,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}
