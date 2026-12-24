/// Compile-time app flavour flags.
///
/// The staff code base is shared; each school ships a separate app:
///   IQRA Staff (com.skoolific.staff)              -> --flavor iqra --dart-define=IQRA_ONLY=true
///   Bilal Staff (com.skoolific.bilalstaff)        -> --flavor bilal --dart-define=BILAL=true
///   Noble Staff (com.skoolific.noblestaff)        -> --flavor noble --dart-define=NOBLE=true
///   HADRAAWI Staff (com.skoolific.hadraawistaff)  -> --flavor hadraawi --dart-define=HADRAAWI=true
const bool kIqraOnly = bool.fromEnvironment('IQRA_ONLY', defaultValue: false);
const bool kBilal = bool.fromEnvironment('BILAL', defaultValue: false);
const bool kNoble = bool.fromEnvironment('NOBLE', defaultValue: false);
const bool kHadraawi = bool.fromEnvironment('HADRAAWI', defaultValue: false);
const bool kFixedSchool = kBilal || kNoble || kHadraawi;

const String kAppName = kHadraawi
    ? 'HADRAAWI Staff'
    : (kNoble ? 'Noble Staff' : (kBilal ? 'Bilal Staff' : 'IQRA Staff'));
const String kDefaultBranch = kHadraawi
    ? 'HADRAAWI'
    : (kNoble ? 'NOBLE' : (kBilal ? 'BILAL' : 'IQRA1'));
