import 'package:flutter/material.dart';

/// Visual identity carried over from the original web client: indigo primary
/// (#4338CA) on a soft grey canvas, rounded cards, restrained density.
class AppTheme {
  static const Color primary = Color(0xFF4338CA);
  static const Color canvas = Color(0xFFF4F5F8);

  /// Shared content padding so text fields, dropdowns and the date box all end
  /// up the same height.
  static const EdgeInsets fieldPadding =
      EdgeInsets.symmetric(horizontal: 12, vertical: 14);

  // Status accent colors (badges).
  static const Color green = Color(0xFF128A5B);
  static const Color amber = Color(0xFFB7791F);
  static const Color red = Color(0xFFC0392B);

  static ThemeData build() {
    final scheme = ColorScheme.fromSeed(
      seedColor: primary,
      primary: primary,
      brightness: Brightness.light,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.white,
        foregroundColor: Color(0xFF1A1F36),
        elevation: 0,
        scrolledUnderElevation: 1,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE6E8EC)),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xFFE6E8EC)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(9),
          borderSide: const BorderSide(color: Color(0xFFE6E8EC)),
        ),
        isDense: true,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
      ),
    );
  }

  /// Background/foreground pair for an order/line/txn status badge.
  static (Color bg, Color fg) statusColors(String status) {
    switch (status) {
      case 'approved':
      case 'fulfilled':
      case 'completed':
      case 'active':
      case 'receipt':
        return (const Color(0xFFE3F5EC), green);
      case 'submitted':
      case 'pending':
      case 'partially_fulfilled':
      case 'in_fulfillment':
      case 'adjustment':
        return (const Color(0xFFFDF3E0), amber);
      case 'rejected':
      case 'short':
      case 'pick':
        return (const Color(0xFFFCECEB), red);
      case 'cancelled':
      case 'inactive':
      default:
        return (const Color(0xFFECEEF1), const Color(0xFF6B7280));
    }
  }
}
