/// What the app remembers about the display currency.
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'currency.dart';

/// The stored preference for the display currency.
class CurrencyPrefs {
  const CurrencyPrefs();

  static const CurrencyPrefs instance = CurrencyPrefs();

  static const String _codeKey = 'currency.code';

  Future<String?> code() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(_codeKey);
  }

  Future<String> codeOrDefault(String? deviceCountry) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? savedCode = prefs.getString(_codeKey);
    if (savedCode != null) return savedCode;

    // Either preference can load first on a fresh install. ThemePrefs.iconPack()
    // may save 'theme.icon_pack' and likewise ignores 'currency.code'.
    final bool isFreshInstall = prefs.getKeys().difference(const <String>{
      'theme.icon_pack',
    }).isEmpty;
    final CurrencyProfile? localProfile =
        isFreshInstall && deviceCountry != null
        ? CurrencyProfile.byCountry(deviceCountry)
        : null;
    final String defaultCode = localProfile?.code ?? 'INR';
    await setCode(defaultCode);
    return defaultCode;
  }

  Future<void> setCode(String code) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_codeKey, code);
  }
}
