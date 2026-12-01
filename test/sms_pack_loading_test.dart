@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/mobile/sms_pack_loader.dart';
import 'package:tu_expense_tracker/src/ui_shared/currency_controller.dart';

const _momoSent =
    '*165*S*2200 RWF transferred to JOHN DOE (2507XXXXXXXX) at '
    '2026-11-18 09:41:15 .Fee: 100RWF.Balance: 12345RWF.*EN#';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    SmsParser.registerPacks(const []);
    SmsParser.region = 'IN';
    SmsParser.currency = 'INR';
  });

  test('startup loading registers the bundled RW packs', () async {
    await loadSmsPacks();
    SmsParser.region = 'RW';
    SmsParser.currency = 'RWF';

    final parsed = SmsParser.parse(_momoSent);
    expect(parsed?.amount, 2200);
    expect(parsed?.merchant, 'JOHN DOE');
  });

  test('the parser region follows the app currency', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = CurrencyController();
    addTearDown(controller.dispose);
    bindSmsRegion(controller);
    expect(SmsParser.region, 'IN');
    expect(SmsParser.currency, 'INR');

    await controller.setCurrency(CurrencyProfile.byCode('RWF')!);
    expect(SmsParser.region, 'RW');
    expect(SmsParser.currency, 'RWF');

    await controller.setCurrency(CurrencyProfile.byCode('EUR')!);
    expect(SmsParser.region, isNull, reason: 'EUR has no country');
    expect(SmsParser.currency, 'EUR');
  });
}
