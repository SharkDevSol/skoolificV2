import 'package:flutter/material.dart';

/// Ethiopian calendar helpers + a compact Ethiopian date picker used by the
/// permission request page. The app still sends Gregorian YYYY-MM-DD to the
/// API; only the labels and the picker are Ethiopian.
class EthDate {
  const EthDate(this.year, this.month, this.day);
  final int year;
  final int month;
  final int day;

  String get monthName =>
      month >= 1 && month <= ethMonthNames.length ? ethMonthNames[month - 1] : '';

  String get label => '$monthName $day, $year';
}

const List<String> ethMonthNames = [
  'Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit',
  'Megabit', 'Miazia', 'Ginbot', 'Sene', 'Hamle', 'Nehase', 'Pagume',
];

bool _ethNewYearIs12(int gregYear) => gregYear % 4 == 3;

EthDate ethFromGregorian(DateTime value) {
  final date = DateTime(value.year, value.month, value.day);
  final newYearDay = _ethNewYearIs12(date.year) ? 12 : 11;
  late int ethYear;
  late DateTime newYear;
  if (date.month > 9 || (date.month == 9 && date.day >= newYearDay)) {
    ethYear = date.year - 7;
    newYear = DateTime(date.year, 9, newYearDay);
  } else {
    ethYear = date.year - 8;
    newYear = DateTime(
      date.year - 1,
      9,
      _ethNewYearIs12(date.year - 1) ? 12 : 11,
    );
  }
  final diff = date.difference(newYear).inDays;
  return EthDate(ethYear, diff ~/ 30 + 1, diff % 30 + 1);
}

DateTime ethToGregorian(int year, int month, int day) {
  final gregYear = year + 7;
  final newYear = DateTime(gregYear, 9, _ethNewYearIs12(gregYear) ? 12 : 11);
  var offset = 0;
  for (var m = 1; m < month; m++) {
    offset += m == 13 ? 5 : 30;
  }
  offset += day - 1;
  return DateTime(newYear.year, newYear.month, newYear.day + offset);
}

String ethFormatLong(DateTime? value) {
  if (value == null) return '—';
  final eth = ethFromGregorian(value);
  return '${eth.day} ${eth.monthName} ${eth.year}';
}

/// Returns the chosen date as a Gregorian DateTime.
Future<DateTime?> showEthiopianDatePicker(
  BuildContext context, {
  DateTime? initialDate,
}) {
  final start = ethFromGregorian(initialDate ?? DateTime.now());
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
          final years = List<int>.generate(41, (i) => start.year - 20 + i);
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
                            child: Text(ethMonthNames[m - 1]),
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
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  Navigator.of(ctx).pop(ethToGregorian(year, month, day));
                },
                child: const Text('Select'),
              ),
            ],
          );
        },
      );
    },
  );
}
