import 'package:flutter/material.dart';

/// T5: shared Ethiopian calendar helpers — ONE source of truth for the
/// Ethiopian date used by the Attendance tab, Student Details and Profile.
///
/// Conversion validated against timeanddate.com's Enkutatash table
/// (2003-2036): Meskerem 1 falls on Sep 11, or Sep 12 when the Gregorian
/// year is divisible by 4 leaving remainder 3 (2023, 2027, 2031, 2035...).
/// Ethiopian leap years (6-day Pagume) are those with year % 4 == 3.
class EthiopianDate {
  static const List<String> monthNames = [
    'Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit',
    'Megabit', 'Miazia', 'Ginbot', 'Sene', 'Hamle', 'Nehase', 'Pagume',
  ];

  /// Gregorian → Ethiopian (year, month 1-13, day).
  static EthDate fromGregorian(DateTime g) {
    final date = DateTime(g.year, g.month, g.day);
    final ny = _newYear(g.year);
    if (!date.isBefore(ny)) {
      final diff = date.difference(ny).inDays;
      return _fromDiff(g.year - 7, diff);
    }
    final nyPrev = _newYear(g.year - 1);
    final diff = date.difference(nyPrev).inDays;
    return _fromDiff(g.year - 8, diff);
  }

  /// Ethiopian → Gregorian date.
  static DateTime toGregorian(int year, int month, int day) {
    final newYear = _newYear(year + 7);
    var offset = 0;
    for (var m = 1; m < month; m++) {
      offset += m == 13 ? 5 : 30;
    }
    offset += day - 1;
    return DateTime(newYear.year, newYear.month, newYear.day + offset);
  }

  /// Meskerem 1 of the given Gregorian year.
  static DateTime _newYear(int gregYear) =>
      DateTime(gregYear, 9, gregYear % 4 == 3 ? 12 : 11);

  static EthDate _fromDiff(int ethYear, int diff) {
    final month = diff ~/ 30 + 1; // 1..13 (diff <= 365)
    final day = diff - (month - 1) * 30 + 1;
    return EthDate(ethYear, month, day);
  }

  /// Short label like "Meskerem 18" for a Gregorian date.
  static String short(DateTime g) {
    final e = fromGregorian(g);
    return '${monthNames[e.month - 1]} ${e.day}';
  }

  /// Full label like "18 Meskerem 2019" for a Gregorian date or ISO string.
  static String formatLong(Object? raw) {
    final date = raw is DateTime
        ? raw
        : DateTime.tryParse('${raw ?? ''}');
    if (date == null) return '${raw ?? ''}';
    final e = fromGregorian(date);
    return '${e.day} ${e.monthName} ${e.year}';
  }

  /// Short label like "18 Mes" for a Gregorian date or ISO string.
  static String formatShort(Object? raw) {
    final date = raw is DateTime
        ? raw
        : DateTime.tryParse('${raw ?? ''}');
    if (date == null) return '${raw ?? ''}';
    final e = fromGregorian(date);
    return '${e.day} ${e.monthName.substring(0, 3)}';
  }

  /// "Meskerem 2019"
  static String formatMonthYear(Object? raw) {
    final date = raw is DateTime
        ? raw
        : DateTime.tryParse('${raw ?? ''}');
    if (date == null) return '${raw ?? ''}';
    return fromGregorian(date).monthYear;
  }

  /// Current Ethiopian year. New year starts Sep 11.
  static int get year => fromGregorian(DateTime.now()).year;

  /// Current Ethiopian month (1-13).
  static int get month => fromGregorian(DateTime.now()).month;
}

/// Plain value object: Ethiopian calendar date.
class EthDate {
  const EthDate(this.year, this.month, this.day);

  final int year;
  final int month; // 1..13
  final int day;

  String get monthName => EthiopianDate.monthNames[month - 1];

  /// "Meskerem 22, 2019"
  String get label => '$monthName $day, $year';

  /// "22 Meskerem 2019"
  String get long => '$day $monthName $year';

  /// "22 Mes"
  String get short => '$day ${monthName.substring(0, 3)}';

  /// "Meskerem 2019"
  String get monthYear => '$monthName $year';
}

/// A compact Ethiopian date picker. Returns the picked date as a Gregorian
/// [DateTime] so it can still be sent to the existing API.
Future<DateTime?> showEthiopianDatePicker(
  BuildContext context, {
  DateTime? initialDate,
}) {
  final start = EthiopianDate.fromGregorian(initialDate ?? DateTime.now());
  var year = start.year;
  var month = start.month;
  var day = start.day;

  return showDialog<DateTime>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setState) {
          final maxDay = month == 13 ? 6 : 30;
          if (day > maxDay) day = maxDay;
          final years = List<int>.generate(21, (i) => start.year - 10 + i);
          return AlertDialog(
            title: const Text('Ethiopian date'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<int>(
                  initialValue: year,
                  decoration: const InputDecoration(labelText: 'Year', isDense: true),
                  items: years
                      .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                      .toList(),
                  onChanged: (v) => setState(() => year = v ?? year),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: month,
                  decoration: const InputDecoration(labelText: 'Month', isDense: true),
                  items: List<int>.generate(13, (i) => i + 1)
                      .map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(EthiopianDate.monthNames[m - 1]),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() => month = v ?? month),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: day,
                  decoration: const InputDecoration(labelText: 'Day', isDense: true),
                  items: List<int>.generate(maxDay, (i) => i + 1)
                      .map((d) => DropdownMenuItem(value: d, child: Text('$d')))
                      .toList(),
                  onChanged: (v) => setState(() => day = v ?? day),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  ctx,
                  EthiopianDate.toGregorian(year, month, day),
                ),
                child: const Text('OK'),
              ),
            ],
          );
        },
      );
    },
  );
}
