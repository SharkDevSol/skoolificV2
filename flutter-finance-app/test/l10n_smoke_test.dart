import 'package:flutter_test/flutter_test.dart';
import 'package:finance_portal_app/l10n.dart';

void main() {
  test('static labels translate in all languages', () {
    for (final lang in [AppLanguage.arabic, AppLanguage.amharic, AppLanguage.somali, AppLanguage.oromo]) {
      expect(trFor(lang, 'Monthly Payments'), isNot('Monthly Payments'), reason: lang.code);
      expect(trFor(lang, 'Settings'), isNot('Settings'), reason: lang.code);
      expect(trFor(lang, 'Family Payment'), isNot('Family Payment'), reason: lang.code);
      expect(trFor(lang, 'Change Password'), isNot('Change Password'), reason: lang.code);
    }
    expect(trFor(AppLanguage.english, 'Monthly Payments'), 'Monthly Payments');
  });

  test('dynamic templates keep values and translate surrounding text', () {
    const input = 'Branch: IQRA3 · 5 classes · tap a class to view students and record payments';
    final out = trFor(AppLanguage.arabic, input);
    expect(out, contains('IQRA3'));
    expect(out, contains('5'));
    expect(out, isNot(input));
    expect(trFor(AppLanguage.arabic, 'Paid'), isNot('Paid'));
  });
}
