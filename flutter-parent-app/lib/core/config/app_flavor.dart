/// Compile-time parent-app flavours.
///   IQRA Parent  (com.skoolific.guardian)   -> --flavor iqra  --dart-define=IQRA_ONLY=true
///   Noble Parent (com.skoolific.nobleparent)-> --flavor noble --dart-define=NOBLE=true
const bool kIqraOnly = bool.fromEnvironment('IQRA_ONLY', defaultValue: false);
const bool kNoble = bool.fromEnvironment('NOBLE', defaultValue: false);

const String kAppName = kNoble ? 'Noble Parent' : 'IQRA Parent';
const String kDefaultBranch = kNoble ? 'NOBLE' : 'IQRA1';
const List<String> kBranchOptions = kNoble
    ? ['NOBLE']
    : ['IQRA1', 'IQRA2', 'IQRA3', 'IQRA4', 'IQRA5'];
