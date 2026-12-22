import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart';

import '../app.dart';
import '../models/models.dart';
import 'lang_as.dart';
import 'lang_bn.dart';
import 'lang_en.dart';
import 'lang_gu.dart';
import 'lang_hi.dart';
import 'lang_kn.dart';
import 'lang_ml.dart';
import 'lang_mr.dart';
import 'lang_or.dart';
import 'lang_pa.dart';
import 'lang_ta.dart';
import 'lang_te.dart';

class AppLanguage {
  /// ISO 639 code, also the key in [_tables].
  final String code;

  /// Name in its own script, and in English.
  final String native, english;
  final bool rtl;
  const AppLanguage(this.code, this.native, this.english, {this.rtl = false});
}

/// English plus 12 Indian languages, in the order shown in the picker.
const appLanguages = <AppLanguage>[
  AppLanguage('en', 'English', 'English'),
  AppLanguage('hi', 'हिन्दी', 'Hindi'),
  AppLanguage('bn', 'বাংলা', 'Bengali'),
  AppLanguage('mr', 'मराठी', 'Marathi'),
  AppLanguage('te', 'తెలుగు', 'Telugu'),
  AppLanguage('ta', 'தமிழ்', 'Tamil'),
  AppLanguage('gu', 'ગુજરાતી', 'Gujarati'),
  AppLanguage('kn', 'ಕನ್ನಡ', 'Kannada'),
  AppLanguage('ml', 'മലയാളം', 'Malayalam'),
  AppLanguage('or', 'ଓଡ଼ିଆ', 'Odia'),
  AppLanguage('pa', 'ਪੰਜਾਬੀ', 'Punjabi'),
  AppLanguage('as', 'অসমীয়া', 'Assamese'),
];

const Map<String, Map<String, String>> _tables = {
  'en': langEn, 'hi': langHi, 'bn': langBn, 'mr': langMr, 'te': langTe,
  'ta': langTa, 'gu': langGu, 'kn': langKn, 'ml': langMl, 'or': langOr,
  'pa': langPa, 'as': langAs,
};

AppLanguage languageFor(String code) =>
    appLanguages.firstWhere((l) => l.code == code, orElse: () => appLanguages.first);

/// Picks an app language from the device locale, falling back to English.
String languageFromDevice(Locale device) =>
    _tables.containsKey(device.languageCode) ? device.languageCode : 'en';

/// Locale for Flutter's own widgets (date picker, tooltips): the app language
/// when Flutter ships translations for it, otherwise English.
Locale materialLocaleFor(String code) {
  final l = Locale(code);
  return GlobalMaterialLocalizations.delegate.isSupported(l) ? l : const Locale('en');
}

/// Looks up [key] in [lang], falling back to English, and fills `{name}` slots.
String translate(String lang, String key, [Map<String, Object?> args = const {}]) {
  var s = _tables[lang]?[key] ?? langEn[key] ?? key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', '$v'));
  return s;
}

extension L10nX on BuildContext {
  String get lang => RepoScope.of(this).language;
  String t(String key, [Map<String, Object?> args = const {}]) => translate(lang, key, args);

  /// "Wed, 23 Dec" in the current language where the date library knows it.
  String date(DateTime d) {
    final code = lang;
    final loc = DateFormat.localeExists(code) ? code : 'en';
    return DateFormat('EEE, d MMM', loc).format(d);
  }

  /// Day and month only, e.g. "19 Dec".
  String shortDate(DateTime d) =>
      DateFormat('d MMM', DateFormat.localeExists(lang) ? lang : 'en').format(d);

  /// Short weekday name, e.g. "Mon".
  String weekday(DateTime d) {
    final code = lang;
    return DateFormat('EEE', DateFormat.localeExists(code) ? code : 'en').format(d);
  }

  String runDays(Train t) {
    if (!t.daysKnown) {
      final w = t.perWeek;
      if (w == null) return this.t('days_na');
      return w == 1 ? this.t('weekly') : this.t('n_per_week', {'n': w});
    }
    if (t.days!.isEmpty || t.days!.length == 7) return this.t('daily');
    return t.runDaysLabel;
  }

  String exceptionLabel(ExceptionKind k) => t(switch (k) {
        ExceptionKind.cancelled => 'exc_cancelled',
        ExceptionKind.rescheduled => 'exc_rescheduled',
        ExceptionKind.diverted => 'exc_diverted',
        ExceptionKind.shortTerminated => 'exc_short',
      });
}
