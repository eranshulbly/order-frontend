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
  static final DateFormat _date = DateFormat('d MMM yyyy');

  static String number(num? v) => v == null ? '—' : _int.format(v);

  static String money(num? v) => v == null ? '—' : _money.format(v);

  static String date(DateTime? v) => v == null ? '—' : _date.format(v.toLocal());

  /// "partially_fulfilled" -> "partially fulfilled"
  static String label(String? s) => (s ?? '').replaceAll('_', ' ');
}
