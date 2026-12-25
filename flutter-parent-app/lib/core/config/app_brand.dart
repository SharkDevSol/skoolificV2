import 'app_flavor.dart';

/// Per-school names, logo and report-card headings.
class AppBrand {
  static const String logo = kHadraawi
      ? 'assets/images/hadraawi_logo.png'
      : (kNoble ? 'assets/images/noble_logo.png' : 'assets/images/logo.png');

  static const String schoolName = kHadraawi
      ? 'HADRAAWI ACADEMY'
      : (kNoble ? 'NOBLE ACADEMY' : 'IQRA ACADEMY');
  static const String reportTitle =
      (kNoble || kHadraawi) ? 'Student Grade Report' : "STUDENT'S REPORT CARD";
  static const String reportSubtitleAmharic = kHadraawi
      ? 'HADRAAWI ACADEMY'
      : (kNoble
          ? '?S-?%??^? ?S??S??<3?^s ?<"?%??^>?^? ?<??O?%? ?^~?O??^^?O?'
          : '?<"?S??%.?^? ?S??S??<3?^s ?<"?%??^>?^? ?<??O?%? ?^~?O??^^?O?');
  static const String reportLocation = kHadraawi
      ? 'Jigjiga, Ethiopia'
      : (kNoble ? 'Jigjiga ?O.?O.?O<' : 'Jigjiga-Ethiopia');
  static const String reportSubtitle = kHadraawi
      ? 'Jigjiga, Ethiopia'
      : (kNoble
          ? 'Jigjiga, Ethiopia'
          : 'Iqra Kindergarten, Primary, Intermediate and Secondary School');
}
