const List<String> ethiopianMonths = [
  'Meskerem', 'Tikimt', 'Hidar', 'Tahsas', 'Tir', 'Yekatit',
  'Megabit', 'Miazia', 'Ginbot', 'Sene', 'Hamle', 'Nehase', 'Pagume',
];

class EthiopianDate {
  final int year;
  final int month;
  final int day;
  const EthiopianDate(this.year, this.month, this.day);

  String get monthName => ethiopianMonths[(month - 1).clamp(0, 12)];
  String get iso => '$year-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  String get isoMonth => '$year-${month.toString().padLeft(2, '0')}';
  String get label => '$monthName $day, $year';
}

int daysInEthMonth(int month, int year) => month == 13 ? (year % 4 == 3 ? 6 : 5) : 30;

bool _isGregLeap(int y) => (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0);

EthiopianDate toEthiopian(DateTime date) {
  final g = DateTime(date.year, date.month, date.day);
  final newYearDay = _isGregLeap(g.year) ? 12 : 11;
  final afterNewYear = g.month > 9 || (g.month == 9 && g.day >= newYearDay);
  var ethYear = afterNewYear ? g.year - 7 : g.year - 8;
  DateTime start;
  if (afterNewYear) {
    start = DateTime(g.year, 9, newYearDay);
  } else {
    final prevDay = _isGregLeap(g.year - 1) ? 12 : 11;
    start = DateTime(g.year - 1, 9, prevDay);
  }
  var remaining = g.difference(start).inDays;
  if (remaining < 0) remaining = 0;
  for (var m = 1; m <= 13; m++) {
    final dim = daysInEthMonth(m, ethYear);
    if (remaining < dim) return EthiopianDate(ethYear, m, remaining + 1);
    remaining -= dim;
  }
  return EthiopianDate(ethYear, 13, 5);
}

EthiopianDate currentEthiopianDate() => toEthiopian(DateTime.now());
