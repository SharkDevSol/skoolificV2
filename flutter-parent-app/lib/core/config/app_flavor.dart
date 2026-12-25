/// Compile-time parent-app flavours.
///   IQRA Parent     (com.skoolific.guardian)      -> --flavor iqra  --dart-define=IQRA_ONLY=true
///   Noble Parent    (com.skoolific.nobleparent)   -> --flavor noble --dart-define=NOBLE=true
///   HADRAAWI Parent (com.skoolific.hadraawiparent)-> --flavor hadraawi --dart-define=HADRAAWI=true
const bool kIqraOnly = bool.fromEnvironment('IQRA_ONLY', defaultValue: false);
const bool kNoble = bool.fromEnvironment('NOBLE', defaultValue: false);
const bool kHadraawi = bool.fromEnvironment('HADRAAWI', defaultValue: false);
const bool kFixedBranch = kNoble || kHadraawi;

const String kAppName = kHadraawi
    ? 'HADRAAWI Parent'
    : (kNoble ? 'Noble Parent' : 'IQRA Parent');
const String kDefaultBranch = kHadraawi
    ? 'HADRAAWI'
    : (kNoble ? 'NOBLE' : 'IQRA1');
const List<String> kBranchOptions = kHadraawi
    ? ['HADRAAWI']
    : (kNoble ? ['NOBLE'] : ['IQRA1', 'IQRA2', 'IQRA3', 'IQRA4', 'IQRA5']);
