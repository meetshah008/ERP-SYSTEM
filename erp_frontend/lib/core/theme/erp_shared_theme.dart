import 'package:flutter/material.dart';

/// ============================================================================
/// ERP SHARED THEME (Standalone Single-File Design System)
/// ============================================================================
/// Copy this single file into any Flutter ERP module to share the exact same
/// colors, typography, card radii, dialogs, buttons, and Bento surfaces.
///
/// Quick Usage:
///   MaterialApp(
///     theme: ErpTheme.light(),
///   )
///
/// Or use helpers directly inside widgets:
///   Container(decoration: ErpTheme.cardDecoration())
///   ElevatedButton(style: ErpTheme.primaryButtonStyle(), ...)
/// ============================================================================

abstract final class ErpColors {
  // Core Brand & Accent
  static const Color emerald = Color(0xFF059669);
  static const Color emeraldDeep = Color(0xFF047857);
  static const Color teal = Color(0xFF0F766E);
  static const Color mint = Color(0xFF34D399);
  static const Color emeraldSoft = Color(0xFFDFF3EA);
  static const Color emeraldBorder = Color(0xFFA7F3D0);
  static const Color lime = Color(0xFFDCF58A);

  // Light Surfaces & Text
  static const Color background = Color(0xFFF1F5F9);
  static const Color canvas = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color softSurface = Color(0xFFF3F4F1);
  static const Color border = Color(0xFFCBD5E1);
  static const Color borderWarm = Color(0xFFCBD5E1);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color ink = Color(0xFF101714);
  static const Color textSecondary = Color(0xFF64748B);
  static const Color textMuted = Color(0xFF94A3B8);

  // Dark Sidebar
  static const Color sidebar = Color(0xFF13241B);

  // Semantic Status Colors
  static const Color blue = Color(0xFF2563EB);
  static const Color sky = Color(0xFF0284C7);
  static const Color skySoft = Color(0xFFE0F2FE);

  static const Color amber = Color(0xFFD97706);
  static const Color amberBright = Color(0xFFF0A021);
  static const Color amberSoft = Color(0xFFFDF0D6);

  static const Color violet = Color(0xFF7C3AED);
  static const Color violetSoft = Color(0xFFEFEBFD);

  static const Color red = Color(0xFFE5483B);
  static const Color redSoft = Color(0xFFFDEBE8);
}

abstract final class ErpRadius {
  static const double sm = 10;
  static const double md = 14;
  static const double dialog = 16;
  static const double tile = 18;
  static const double card = 22;
  static const double bento = 26;
  static const double pill = 999;
}

class ErpTheme {
  ErpTheme._();

  static ThemeData light() {
    const bg = ErpColors.background;
    const surface = ErpColors.surface;
    const titleColor = ErpColors.textPrimary;
    const bodyColor = ErpColors.textSecondary;
    const borderColor = ErpColors.border;

    final scheme = ColorScheme.fromSeed(
      seedColor: ErpColors.emerald,
      brightness: Brightness.light,
    ).copyWith(
      primary: ErpColors.teal,
      onPrimary: Colors.white,
      secondary: ErpColors.emerald,
      onSecondary: Colors.white,
      tertiary: ErpColors.violet,
      surface: surface,
      onSurface: titleColor,
      outline: borderColor,
      outlineVariant: Color(0xFFE2E8F0),
      error: ErpColors.red,
    );

    OutlineInputBorder fieldBorder(Color color, [double width = 1]) =>
        OutlineInputBorder(
          borderRadius: BorderRadius.circular(ErpRadius.md),
          borderSide: BorderSide(color: color, width: width),
        );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      appBarTheme: const AppBarTheme(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: titleColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: titleColor,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ErpRadius.card),
          side: const BorderSide(color: borderColor, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ErpRadius.dialog),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: primaryButtonStyle(),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: titleColor,
          side: const BorderSide(color: borderColor),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ErpRadius.pill),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        hintStyle: const TextStyle(color: bodyColor, fontSize: 13),
        border: fieldBorder(borderColor),
        enabledBorder: fieldBorder(borderColor),
        focusedBorder: fieldBorder(ErpColors.teal, 1.5),
        errorBorder: fieldBorder(ErpColors.red),
      ),
      dividerTheme: const DividerThemeData(color: borderColor, thickness: 1),
      dataTableTheme: DataTableThemeData(
        headingRowColor: const WidgetStatePropertyAll(ErpColors.background),
        dataRowColor: const WidgetStatePropertyAll(ErpColors.surface),
        dividerThickness: 1,
        headingTextStyle: const TextStyle(
          color: ErpColors.textSecondary,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return null;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return ErpColors.teal;
          return null;
        }),
      ),
    );
  }

  /// Standard 22px rounded white card with 1px border & soft shadow.
  static BoxDecoration cardDecoration({
    double radius = ErpRadius.card,
  }) {
    return BoxDecoration(
      color: ErpColors.surface,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: ErpColors.border, width: 1),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.04),
          blurRadius: 16,
          offset: const Offset(0, 4),
        ),
      ],
    );
  }

  /// Soft inner Bento tile (with optional lime highlight for hover/selected).
  static BoxDecoration softTileDecoration({
    bool highlighted = false,
    double radius = ErpRadius.tile,
  }) {
    return BoxDecoration(
      color: highlighted ? ErpColors.lime : ErpColors.softSurface,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
        color: highlighted
            ? ErpColors.ink.withValues(alpha: 0.25)
            : Colors.transparent,
        width: 1.5,
      ),
    );
  }

  /// Primary Teal/Emerald CTA button style.
  static ButtonStyle primaryButtonStyle() {
    return ElevatedButton.styleFrom(
      backgroundColor: ErpColors.teal,
      foregroundColor: Colors.white,
      elevation: 0,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ErpRadius.md),
      ),
      textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
    );
  }

  /// Clean pill badge widget for statuses, roles, and counts.
  static Widget pillBadge(
    String label, {
    Color background = ErpColors.lime,
    Color textColor = ErpColors.ink,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(ErpRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: textColor,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
