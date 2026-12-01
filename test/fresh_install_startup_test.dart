import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/src/ui_shared/currency_controller.dart';
import 'package:tu_expense_tracker/src/ui_shared/theme_controller.dart';
import 'package:tu_expense_tracker/src/ui_shared/theme_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Under flutter_test the device locale is en_US, so the device currency is USD.
  for (final bool currencyFirst in <bool>[true, false]) {
    test('a fresh install gets the outlined pack and the device currency '
        '(currency loaded ${currencyFirst ? 'first' : 'second'})', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final ThemeController theme = ThemeController();
      final CurrencyController currency = CurrencyController();

      if (currencyFirst) {
        await currency.load();
        await theme.load();
      } else {
        await theme.load();
        await currency.load();
      }

      expect(theme.appIconPack, AppIconPack.outlined);
      expect(currency.profile.code, 'USD');
    });
  }

  test('loading both at once on a fresh install', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final ThemeController theme = ThemeController();
    final CurrencyController currency = CurrencyController();

    await Future.wait(<Future<void>>[theme.load(), currency.load()]);

    expect(theme.appIconPack, AppIconPack.outlined);
    expect(currency.profile.code, 'USD');
  });
}
