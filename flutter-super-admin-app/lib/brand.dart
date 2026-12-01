/// Compile-time school variant for the Super Admin app.
///
/// IQRA:  default build, https://iqra.skoolific.com/api
/// Noble: --dart-define=NOBLE=true, https://noble.skoolific.com/api
const bool kNoble = bool.fromEnvironment('NOBLE', defaultValue: false);

const String appBrand = kNoble ? 'Noble' : 'IQRA';
const String appTitle = kNoble ? 'Noble Super Admin' : 'IQRA Super Admin';
const String logoSchool = kNoble ? 'assets/images/noble_logo.png' : '';
