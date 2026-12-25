import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'l10n_data.dart';

/// Languages supported by the Finance app.
enum AppLanguage {
  english('en', 'English', 'English'),
  arabic('ar', 'العربية', 'Arabic'),
  amharic('am', 'አማርኛ', 'Amharic'),
  somali('so', 'Soomaali', 'Somali'),
  oromo('om', 'Afaan Oromoo', 'Afaan Oromoo');

  final String code;
  final String nativeName;
  final String englishName;
  const AppLanguage(this.code, this.nativeName, this.englishName);

  bool get isRtl => this == AppLanguage.arabic;
  bool get isEnglish => this == AppLanguage.english;

  /// Locale used by Material widgets. Built-in Material translations exist for
  /// English, Arabic and Amharic. Somali and Afaan Oromoo use English for
  /// Material date/calendar widgets while all app text is translated by [tr].
  Locale get materialLocale {
    switch (this) {
      case AppLanguage.arabic:
        return const Locale('ar');
      case AppLanguage.amharic:
        return const Locale('am');
      case AppLanguage.english:
      case AppLanguage.somali:
      case AppLanguage.oromo:
        return const Locale('en', 'US');
    }
  }

  static AppLanguage fromCode(String? code) {
    final c = (code ?? 'en').toLowerCase();
    for (final l in AppLanguage.values) {
      if (l.code == c) return l;
    }
    return AppLanguage.english;
  }
}

/// Global language controller persisted on the device.
class AppLanguageStore {
  static const String _prefKey = 'finance_app_language';
  static final ValueNotifier<AppLanguage> notifier = ValueNotifier<AppLanguage>(AppLanguage.english);

  static AppLanguage get current => notifier.value;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      notifier.value = AppLanguage.fromCode(p.getString(_prefKey));
    } catch (_) {
      notifier.value = AppLanguage.english;
    }
  }

  static Future<void> setLanguage(AppLanguage lang) async {
    if (notifier.value == lang) return;
    notifier.value = lang;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefKey, lang.code);
    } catch (_) {}
  }
}

class _CompiledTemplate {
  final String prefix;
  final RegExp regex;
  final String replacement;
  const _CompiledTemplate(this.prefix, this.regex, this.replacement);
}

final Map<AppLanguage, Map<String, String>> _runtimeCache = {};
List<_CompiledTemplate>? _compiledAr;
List<_CompiledTemplate>? _compiledAm;
List<_CompiledTemplate>? _compiledSo;
List<_CompiledTemplate>? _compiledOm;

const Map<AppLanguage, Map<String, String>> _manualOverrides = {
  AppLanguage.arabic: {
    'Auto / Super Finance': 'تلقائي / Super Finance',
    'Share Invoice': 'مشاركة الفاتورة',
    'Invoice / Receipt': 'الفاتورة / الإيصال',
  },
  AppLanguage.amharic: {
    'Auto / Super Finance': 'ራስ-ሰር / Super Finance',
    'Invoice / Receipt': 'ደረሰኝ / ደረሰኝ',
  },
  AppLanguage.somali: {
    'Auto / Super Finance': 'Auto / Super Finance',
  },
  AppLanguage.oromo: {
    'Auto / Super Finance': 'Ofumaan / Super Finance',
    'Share Invoice': 'Waraqaa Kaffaltii Qooddii',
  },
};

Map<String, String> _staticMap(AppLanguage lang) {
  switch (lang) {
    case AppLanguage.arabic:
      return kL10nAr;
    case AppLanguage.amharic:
      return kL10nAm;
    case AppLanguage.somali:
      return kL10nSo;
    case AppLanguage.oromo:
      return kL10nOm;
    case AppLanguage.english:
      return const <String, String>{};
  }
}

List<L10nTplData> _templateData(AppLanguage lang) {
  switch (lang) {
    case AppLanguage.arabic:
      return kL10nTplAr;
    case AppLanguage.amharic:
      return kL10nTplAm;
    case AppLanguage.somali:
      return kL10nTplSo;
    case AppLanguage.oromo:
      return kL10nTplOm;
    case AppLanguage.english:
      return const <L10nTplData>[];
  }
}

List<_CompiledTemplate> _compiled(AppLanguage lang) {
  switch (lang) {
    case AppLanguage.arabic:
      return _compiledAr ??= _compile(_templateData(lang));
    case AppLanguage.amharic:
      return _compiledAm ??= _compile(_templateData(lang));
    case AppLanguage.somali:
      return _compiledSo ??= _compile(_templateData(lang));
    case AppLanguage.oromo:
      return _compiledOm ??= _compile(_templateData(lang));
    case AppLanguage.english:
      return const <_CompiledTemplate>[];
  }
}

List<_CompiledTemplate> _compile(List<L10nTplData> data) {
  final list = <_CompiledTemplate>[];
  for (final t in data) {
    try {
      list.add(_CompiledTemplate(t.prefix, RegExp(t.regex, dotAll: true), t.replacement));
    } catch (_) {}
  }
  list.sort((a, b) => b.prefix.length.compareTo(a.prefix.length));
  return list;
}

final RegExp _placeholderRe = RegExp(r'\{(\d+)\}');

/// Translate a runtime string (static label or interpolated template).
String trFor(AppLanguage lang, String input) {
  if (lang == AppLanguage.english || input.isEmpty) return input;
  final override = _manualOverrides[lang]?[input];
  if (override != null) return override;
  final staticMap = _staticMap(lang);
  final exact = staticMap[input];
  if (exact != null) return exact;
  // Handle labels rendered with .toUpperCase() (e.g. status chips/sections):
  // look up the title-case version of the same word(s).
  if (input.length > 1 && input == input.toUpperCase() && RegExp(r'^[A-Z0-9 &/_-]+$').hasMatch(input)) {
    final titleCase = input[0] + input.substring(1).toLowerCase();
    final alt = staticMap[titleCase];
    if (alt != null) return alt;
    final lower = staticMap[input.toLowerCase()];
    if (lower != null) return lower;
  }
  final cache = _runtimeCache.putIfAbsent(lang, () => <String, String>{});
  final cached = cache[input];
  if (cached != null) return cached;
  for (final t in _compiled(lang)) {
    if (t.prefix.isNotEmpty && !input.startsWith(t.prefix)) continue;
    final m = t.regex.firstMatch(input);
    if (m == null) continue;
    final out = t.replacement.replaceAllMapped(_placeholderRe, (mm) {
      final idx = int.tryParse(mm.group(1) ?? '') ?? -1;
      if (idx < 0 || idx >= m.groupCount) return mm.group(0) ?? '';
      final value = m.group(idx + 1) ?? '';
      // Translate enum/status/month values that were interpolated inside the
      // dynamic text (e.g. "Status: ${paid ? 'Paid' : 'Unpaid'}").
      final direct = staticMap[value];
      if (direct != null) return direct;
      if (value.length > 1 && value == value.toUpperCase() && RegExp(r'^[A-Z0-9 &/_-]+$').hasMatch(value)) {
        final title = value[0] + value.substring(1).toLowerCase();
        return staticMap[title] ?? staticMap[value.toLowerCase()] ?? value;
      }
      return value;
    });
    if (cache.length > 3000) cache.clear();
    cache[input] = out;
    return out;
  }
  return input;
}

String tr(String input) => trFor(AppLanguageStore.current, input);

/// Drop-in translated replacement for Flutter's [Text] widget.
/// All existing pages use `T(...)` (renamed from `Text(...)`) so changing the
/// language in Settings rebuilds every visible text automatically.
class T extends StatelessWidget {
  final String data;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign? textAlign;
  final TextDirection? textDirection;
  final Locale? locale;
  final bool? softWrap;
  final TextOverflow? overflow;
  final TextScaler? textScaler;
  final int? maxLines;
  final String? semanticsLabel;
  final TextWidthBasis? textWidthBasis;
  final TextHeightBehavior? textHeightBehavior;
  final Color? selectionColor;

  const T(
    this.data, {
    super.key,
    this.style,
    this.strutStyle,
    this.textAlign,
    this.textDirection,
    this.locale,
    this.softWrap,
    this.overflow,
    this.textScaler,
    this.maxLines,
    this.semanticsLabel,
    this.textWidthBasis,
    this.textHeightBehavior,
    this.selectionColor,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLanguage>(
      valueListenable: AppLanguageStore.notifier,
      builder: (context, lang, _) => Text(
        trFor(lang, data),
        style: style,
        strutStyle: strutStyle,
        textAlign: textAlign,
        textDirection: textDirection,
        locale: locale,
        softWrap: softWrap,
        overflow: overflow,
        textScaler: textScaler,
        maxLines: maxLines,
        semanticsLabel: semanticsLabel,
        textWidthBasis: textWidthBasis,
        textHeightBehavior: textHeightBehavior,
        selectionColor: selectionColor,
      ),
    );
  }
}
