import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Visual identity: a paper-and-ink field tool. Warm off-white canvas, near-black
/// text, hairline rules instead of shadows, and IBM Plex — Sans for prose and
/// labels, Mono for every figure.
///
/// Numbers are the point of this app, so they are set in mono at a consistent
/// size: columns of money and quantity line up down the screen without tables.
///
/// The legacy names ([primary], [green], [amber], [red], [canvas]) are kept and
/// remapped onto the new palette so the whole app moves together.
class AppTheme {
  // ── Surfaces ──────────────────────────────────────────────────────────────
  /// Page background.
  static const Color paper = Color(0xFFEFEDE7);

  /// A slightly lighter paper for zebra/total rows sitting inside a card.
  static const Color paperSoft = Color(0xFFF5F3ED);

  /// Card / list background.
  static const Color card = Color(0xFFFFFFFF);

  /// Text on an ink-filled surface (primary buttons, snackbars).
  static const Color onInk = Color(0xFFFBFAF7);

  // ── Ink ───────────────────────────────────────────────────────────────────
  static const Color ink = Color(0xFF191B1A); // headings, primary figures
  static const Color ink2 = Color(0xFF4A4D48); // body copy
  static const Color muted = Color(0xFF76796F); // labels, captions
  static const Color faint = Color(0xFF9A9C92); // secondary captions
  static const Color chevron = Color(0xFFB6B3AA); // affordance glyphs

  // ── Rules ─────────────────────────────────────────────────────────────────
  static const Color rule = Color(0xFFDCD9D0); // card borders, tab underline
  static const Color ruleSoft = Color(0xFFEBE8E1); // row dividers, track backing

  // ── Accents, each with a tint for filled chips and banners ────────────────
  static const Color teal = Color(0xFF0B5D66);
  static const Color tealBg = Color(0xFFE3EEEF);
  static const Color ok = Color(0xFF2F6B3D);
  static const Color okBg = Color(0xFFE8F0E8);
  static const Color watch = Color(0xFF8A5A00);
  static const Color watchBg = Color(0xFFF7EEDC);
  static const Color bad = Color(0xFFA32B1F);
  static const Color badBg = Color(0xFFF8E9E6);

  // ── Legacy aliases ────────────────────────────────────────────────────────
  static const Color primary = teal;
  static const Color canvas = paper;
  static const Color green = ok;
  static const Color amber = watch;
  static const Color red = bad;

  /// Shared content padding so text fields, dropdowns and the date box all end
  /// up the same height.
  static const EdgeInsets fieldPadding =
      EdgeInsets.symmetric(horizontal: 12, vertical: 14);

  // ── Type ──────────────────────────────────────────────────────────────────
  /// Figures — money, quantities, percentages, clock times. Always mono, so a
  /// column of numbers reads as a column.
  static TextStyle mono({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color? color,
    double tracking = -0.01,
  }) =>
      GoogleFonts.ibmPlexMono(
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: tracking * size,
      );

  /// Small uppercase section labels (BY CATEGORY, TARGETS, …). Wide tracking at
  /// a small size is what makes these read as labels rather than headings.
  /// (The mock's IBM Plex Sans Condensed isn't in `google_fonts`, so this is the
  /// regular width; at 11px uppercase the difference is marginal.)
  static TextStyle eyebrow({double size = 11, Color color = muted}) =>
      GoogleFonts.ibmPlexSans(
        fontSize: size,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.13 * size,
        color: color,
      );

  /// Achievement colouring, shared by every progress figure, bar and row in the
  /// app: under 60% of target is a problem, 60–89% needs watching, 90%+ is fine.
  /// A null percentage (no target set) stays neutral rather than alarming.
  static Color pctColor(double? pct) {
    if (pct == null) return faint;
    if (pct >= 90) return ok;
    if (pct >= 60) return watch;
    return bad;
  }

  static ThemeData build() {
    final scheme = ColorScheme.fromSeed(
      seedColor: teal,
      primary: teal,
      surface: card,
      brightness: Brightness.light,
    );
    final base = ThemeData(useMaterial3: true, colorScheme: scheme);
    final text = GoogleFonts.ibmPlexSansTextTheme(base.textTheme)
        .apply(bodyColor: ink, displayColor: ink);

    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: paper,
      dividerTheme: const DividerThemeData(color: ruleSoft, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: paper,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: eyebrow(),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: card,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: rule),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: card,
        border: _fieldBorder(rule),
        enabledBorder: _fieldBorder(rule),
        focusedBorder: _fieldBorder(teal),
        labelStyle: const TextStyle(color: muted),
        isDense: true,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ink,
          foregroundColor: onInk,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ink,
          backgroundColor: card,
          side: const BorderSide(color: rule),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(foregroundColor: teal),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: card,
          foregroundColor: ink2,
          selectedBackgroundColor: ink,
          selectedForegroundColor: onInk,
          side: const BorderSide(color: rule),
          textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: ink,
        unselectedLabelColor: muted,
        indicatorColor: ink,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: rule,
        labelStyle: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
        unselectedLabelStyle: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: ink,
        linearTrackColor: ruleSoft,
        circularTrackColor: ruleSoft,
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: ink,
        contentTextStyle: TextStyle(color: onInk, fontSize: 12.5),
        behavior: SnackBarBehavior.floating,
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: card,
        surfaceTintColor: Colors.transparent,
      ),
    );
  }

  static OutlineInputBorder _fieldBorder(Color c) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide(color: c),
      );

  /// Background/foreground pair for an order/line/txn status badge.
  static (Color bg, Color fg) statusColors(String status) {
    switch (status) {
      case 'approved':
      case 'fulfilled':
      case 'completed':
      case 'active':
      case 'receipt':
        return (okBg, ok);
      case 'submitted':
      case 'pending':
      case 'partially_fulfilled':
      case 'in_fulfillment':
      case 'adjustment':
        return (watchBg, watch);
      case 'rejected':
      case 'short':
      case 'pick':
        return (badBg, bad);
      case 'cancelled':
      case 'inactive':
      default:
        return (const Color(0xFFECEAE3), muted);
    }
  }
}
