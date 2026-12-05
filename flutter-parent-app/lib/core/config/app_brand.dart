import 'app_flavor.dart';

/// Per-school names, logo and report-card headings.
class AppBrand {
  static const String logo =
      kNoble ? 'assets/images/noble_logo.png' : 'assets/images/logo.png';

  static const String schoolName = kNoble ? 'NOBLE ACADEMY' : 'IQRA ACADEMY';
  static const String reportTitle =
      kNoble ? 'Student Grade Report' : "STUDENT'S REPORT CARD";
  static const String reportSubtitleAmharic = kNoble
      ? 'ኖብል አካዳሚ የተማሪ ውጤት መግለጫ'
      : 'የኢቅራ አካዳሚ የተማሪ ውጤት መግለጫ';
  static const String reportLocation =
      kNoble ? 'Jigjiga ጅጅጋ' : 'Jigjiga-Ethiopia';
  static const String reportSubtitle = kNoble
      ? 'Jigjiga, Ethiopia'
      : 'Iqra Kindergarten, Primary, Intermediate and Secondary School';
}
