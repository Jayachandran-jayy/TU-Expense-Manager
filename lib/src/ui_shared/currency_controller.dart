/// Manages and persists the active display currency across the app.
library;

import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../core/currency.dart';
import '../core/currency_prefs.dart';

class CurrencyController extends ChangeNotifier {
  CurrencyController({CurrencyPrefs? prefs})
      : _prefs = prefs ?? CurrencyPrefs.instance;

  static final CurrencyController instance = CurrencyController();
  static final CurrencyProfile _defaultProfile = CurrencyProfile.byCode('INR')!;

  final CurrencyPrefs _prefs;
  CurrencyProfile _profile = _defaultProfile;

  CurrencyProfile get profile => _profile;

  /// Loads or saves the display currency on startup.
  Future<void> load() async {
    final String code = await _prefs.codeOrDefault(
      PlatformDispatcher.instance.locale.countryCode,
    );
    _profile = CurrencyProfile.byCode(code) ?? _defaultProfile;
    notifyListeners();
  }

  /// Sets and persists the display currency.
  Future<void> setCurrency(CurrencyProfile profile) async {
    if (_profile.code == profile.code) return;
    _profile = profile;
    notifyListeners();
    await _prefs.setCode(profile.code);
  }
}
