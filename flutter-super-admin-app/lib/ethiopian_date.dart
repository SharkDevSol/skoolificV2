import 'package:flutter/material.dart';

/// Gregorian <-> Ethiopian date helpers used by the report screens.
///
/// The app keeps using Gregorian dates for API calls (the attendance tables
/// are keyed by Gregorian week dates) but every date shown to the user is
/// formatted with the Ethiopian calendar.
class EthiopianDate {
  const EthiopianDate(this.year, this.month, this.day);

  final int year;
  final int month;
  final int day;

  static const List<String> monthNames = [
    'Meskerem',
    'Tikimt',
    'Hidar',
    'Tahsas',
    'Tir',
    'Yekatit',
    'Megabit',
    'Miazia',
    'Ginbot',
    'Sene',
    'Hamle',
    'Nehase',
    'Pagume',
  ];

  /// Meskerem 1 is Sep 12 in years where gregYear % 4 == 3 (2023, 2027,
  /// 2031...), otherwise Sep 11.
  static bool _newYearIs12(int gregYear) => gregYear % 4 == 3;

  static EthiopianDate fromGregorian(DateTime value) {
    final date = DateTime(value.year, value.month, value.day);
    final newYearDay = _newYearIs12(date.year) ? 12 : 11;
    late int ethYear;
    late DateTime newYear;

    if (date.month > 9 ||
        (date.month == 9 && date.day >= newYearDay)) {
      ethYear = date.year - 7;
      newYear = DateTime(date.year, 9, newYearDay);
    } else {
      ethYear = date.year - 8;
      newYear = DateTime(
        date.year - 1,
        9,
        _newYearIs12(date.year - 1) ? 12 : 11,
      );
    }

    final diff = date.difference(newYear).inDays;
    return EthiopianDate(ethYear, diff ~/ 30 + 1, diff % 30 + 1);
  }

  static DateTime toGregorian(int year, int month, int day) {
    final gregYear = year + 7;
    final newYear = DateTime(
      gregYear,
      9,
      _newYearIs12(gregYear) ? 12 : 11,
    );
    var offset = 0;
    for (var m = 1; m < month; m++) {
      offset += m == 13 ? 5 : 30;
    }
    offset += day - 1;
    return DateTime(
      newYear.year,
      newYear.month,
      newYear.day + offset,
    );
  }

  String get monthName =>
      month >= 1 && month <= monthNames.length ? monthNames[month - 1] : '';

  /// Example: 30 Tahsas 2019
  String get long => '$day $monthName $year';

  /// Example: 30 Tah
  String get short => '$day ${monthName.substring(0, 3)}';

  /// Example: Tahsas 2019
  String get monthYear => '$monthName $year';

  static String formatLong(Object? raw) {
    final date = DateTime.tryParse('${raw ?? ''}');
    if (date == null) return '${raw ?? ''}';
    return fromGregorian(date).long;
  }

  static String formatShort(Object? raw) {
    final date = DateTime.tryParse('${raw ?? ''}');
    if (date == null) return '${raw ?? ''}';
    return fromGregorian(date).short;
  }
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
                  value: year,
                  decoration: const InputDecoration(labelText: 'Year', isDense: true),
                  items: years
                      .map((y) => DropdownMenuItem(value: y, child: Text('$y')))
                      .toList(),
                  onChanged: (v) => setState(() => year = v ?? year),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  value: month,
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
                  value: day,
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
