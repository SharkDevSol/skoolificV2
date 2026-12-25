/// Compile-time school variant.
/// IQRA:     default build                  -> https://iqra.skoolific.com
/// Noble:    --dart-define=NOBLE=true       -> https://noble.skoolific.com
/// HADRAAWI: --dart-define=HADRAAWI=true    -> https://hadraawi.skoolific.com
const bool kNoble = bool.fromEnvironment('NOBLE', defaultValue: false);
const bool kHadraawi = bool.fromEnvironment('HADRAAWI', defaultValue: false);

const String appBrand = kHadraawi ? 'HADRAAWI' : (kNoble ? 'Noble' : 'IQRA');
const String appTitle = kHadraawi ? 'HADRAAWI Finance' : (kNoble ? 'Noble Finance' : 'IQRA Finance');
const String appSchoolLine = kHadraawi ? 'HADRAAWI Academy' : (kNoble ? 'Noble Academy' : 'IQRA Schools');
const String siteBase = kHadraawi
    ? 'https://hadraawi.skoolific.com'
    : (kNoble ? 'https://noble.skoolific.com' : 'https://iqra.skoolific.com');
const String apiBase = '$siteBase/api';
const String logoSchool = kHadraawi
    ? 'assets/images/hadraawi_logo.png'
    : (kNoble ? 'assets/images/noble_logo.png' : 'assets/images/iqra_logo.png');

/// Keep these in sync with pubspec.yaml version when building releases.
const String appVersion = '1.0.13';
const int appVersionCode = 14;
const String appPackageId = kHadraawi
    ? 'com.skoolific.hadraawifinance'
    : (kNoble ? 'com.skoolific.noblefinance' : 'com.skoolific.finance');
const String iosBundleId = appPackageId;
