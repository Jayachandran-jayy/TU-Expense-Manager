// Money is spelled in the app currency, and an install with nothing saved keeps
// the rupee format it always had.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/ui_shared/currency_controller.dart';
import 'package:tu_expense_tracker/src/ui_shared/formats.dart';

void main() {
  final CurrencyProfile inr = CurrencyProfile.byCode('INR')!;
  final CurrencyProfile rwf = CurrencyProfile.byCode('RWF')!;

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));
  tearDown(() => CurrencyController.instance.setCurrency(inr));

  test('an existing install with no currency saved keeps rupees', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{'theme.mode': 'dark'});
    await CurrencyController.instance.load();

    expect(CurrencyController.instance.profile.code, 'INR');
    expect(appMoneyFormat().format(1234.5), '₹1,234.50');
    expect(appMoneyFormat().format(123456), '₹1,23,456.00',
        reason: 'lakh grouping');
  });

  test('RWF shows no decimals', () async {
    await CurrencyController.instance.setCurrency(rwf);

    expect(appMoneyFormat().format(1234.5), 'RWF 1,235');
  });

  test('INR compact amounts use rupees, thousands, and lakhs', () async {
    await CurrencyController.instance.setCurrency(inr);

    expect(appCompactMoney(950), '₹950');
    expect(appCompactMoney(4500), '₹4.5k');
    expect(appCompactMoney(120000), '₹1.2L');
  });

  test('INR can show whole rupees with Indian grouping', () async {
    await CurrencyController.instance.setCurrency(inr);

    expect(appMoneyFormat(decimalDigits: 0).format(123456.4), '₹1,23,456');
  });

  test('RWF rounds to a whole franc with zero decimal digits', () async {
    await CurrencyController.instance.setCurrency(rwf);

    expect(appMoneyFormat(decimalDigits: 0).format(1234.5), 'RWF 1,235');
  });

  test('the chosen currency is saved and loaded back', () async {
    await CurrencyController.instance.setCurrency(rwf);
    final CurrencyController fresh = CurrencyController();

    await fresh.load();

    expect(fresh.profile.code, 'RWF');
  });

  test('an unknown saved code falls back to INR', () async {
    SharedPreferences.setMockInitialValues(
        <String, Object>{'currency.code': 'XYZ'});
    final CurrencyController fresh = CurrencyController();

    await fresh.load();

    expect(fresh.profile.code, 'INR');
  });

  test('switching currency notifies listeners', () async {
    final CurrencyController controller = CurrencyController();
    int calls = 0;
    controller.addListener(() => calls++);

    await controller.setCurrency(rwf);

    expect(calls, 1);
  });
}
