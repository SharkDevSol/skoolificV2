/// Parses numbers typed by teachers on any keyboard.
///
/// Handles:
///  - Western digits (0-9)
///  - Arabic-Indic digits (٠١٢٣٤٥٦٧٨٩)
///  - Eastern Arabic / Persian digits (۰۱۲۳۴۵۶۷۸۹)
///  - Decimal comma "7,5" and Arabic decimal separator "٧٫٥"
///  - Spaces and Arabic thousands separator "٬"
///
/// Before this helper, `double.tryParse('٧')` returned null, so the mark was
/// saved as 0 (which the table shows as an empty cell) while the app still
/// reported "saved".
double? parseMarkInput(Object? input) {
  if (input == null) return null;
  var s = input.toString().trim();
  if (s.isEmpty) return null;

  const arabicIndic = '٠١٢٣٤٥٦٧٨٩';
  const easternArabic = '۰۱۲۳۴۵۶۷۸۹';
  final buf = StringBuffer();
  for (final rune in s.runes) {
    final ch = String.fromCharCode(rune);
    var digit = arabicIndic.indexOf(ch);
    if (digit < 0) digit = easternArabic.indexOf(ch);
    buf.write(digit >= 0 ? '$digit' : ch);
  }

  s = buf
      .toString()
      .replaceAll('٫', '.') // Arabic decimal separator
      .replaceAll('٬', '') // Arabic thousands separator
      .replaceAll(',', '.')
      .replaceAll(' ', '')
      .replaceAll('\u00A0', '');

  // If more than one dot slipped in, keep the first one.
  final firstDot = s.indexOf('.');
  if (firstDot >= 0) {
    s = s.substring(0, firstDot + 1) + s.substring(firstDot + 1).replaceAll('.', '');
  }
  return double.tryParse(s);
}
