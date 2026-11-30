/// Compile-time app flavour flags.
///
/// The staff code base is shared; each school ships a separate app:
///   IQRA Staff  (com.skoolific.staff)      -> --flavor iqra  --dart-define=IQRA_ONLY=true
///   Noble Staff (com.skoolific.noblestaff) -> --flavor noble --dart-define=NOBLE=true
///
/// (Bilal Staff still builds from its own project.)
const bool kIqraOnly = bool.fromEnvironment('IQRA_ONLY', defaultValue: false);
const bool kNoble = bool.fromEnvironment('NOBLE', defaultValue: false);

const String kAppName = kNoble ? 'Noble Staff' : 'IQRA Staff';
const String kDefaultBranch = kNoble ? 'NOBLE' : 'IQRA1';
