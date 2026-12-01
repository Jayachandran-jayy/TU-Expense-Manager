import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/src/core/currency_prefs.dart';

void main() {
  test('a fresh install in Rwanda saves RWF', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    expect(await CurrencyPrefs.instance.codeOrDefault('RW'), 'RWF');
    expect(await CurrencyPrefs.instance.code(), 'RWF');
  });

  test('an icon pack alone still counts as a fresh install', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'theme.icon_pack': 'outlined',
    });

    expect(await CurrencyPrefs.instance.codeOrDefault('RW'), 'RWF');
  });

  test('an existing install without a currency keeps INR', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'theme.mode': 'dark',
    });

    expect(await CurrencyPrefs.instance.codeOrDefault('RW'), 'INR');
  });

  test('a fresh install with an unknown country uses INR', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    expect(await CurrencyPrefs.instance.codeOrDefault('ZZ'), 'INR');
  });

  test('a fresh install without a country uses INR', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    expect(await CurrencyPrefs.instance.codeOrDefault(null), 'INR');
  });

  test('the saved default survives a change in device country', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    expect(await CurrencyPrefs.instance.codeOrDefault('RW'), 'RWF');
    expect(await CurrencyPrefs.instance.codeOrDefault('IN'), 'RWF');
  });
}
