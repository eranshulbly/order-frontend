import 'package:intl/intl.dart';

/// Formatting helpers, mirroring the number/money/date presentation the old
/// HTML client used (Indian locale, ₹ currency).
class Fmt {
  static final NumberFormat _int = NumberFormat.decimalPattern('en_IN');
  static final NumberFormat _money = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 2,
  );
  static final NumberFormat _money0 = NumberFormat.currency(
    locale: 'en_IN',
    symbol: '₹',
    decimalDigits: 0,
  );
  static final DateFormat _date = DateFormat('d MMM yyyy');
  static final DateFormat _time = DateFormat('h:mm a');

  static String number(num? v) => v == null ? '—' : _int.format(v);

  static String money(num? v) => v == null ? '—' : _money.format(v);

  /// Whole rupees, e.g. "₹84,200" — for headline sales and target figures, where
  /// paise are noise against a five-figure number.
  static String rupees(num? v) => v == null ? '—' : _money0.format(v);

  static String date(DateTime? v) => v == null ? '—' : _date.format(v.toLocal());

  /// Local wall-clock time, e.g. "3:07 PM".
  static String time(DateTime? v) => v == null ? '—' : _time.format(v.toLocal());

  /// "partially_fulfilled" -> "partially fulfilled"
  static String label(String? s) => (s ?? '').replaceAll('_', ' ');
}
