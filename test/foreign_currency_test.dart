@TestOn('vm')
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/core/sms_pack.dart';
import 'package:tu_expense_tracker/src/mobile/services/local_llm_service.dart';
import 'package:tu_expense_tracker/src/mobile/services/local_rag_retriever.dart';
import 'package:tu_expense_tracker/src/mobile/sms_pack_loader.dart';
import 'package:tu_expense_tracker/src/ui_shared/currency_controller.dart';

// Masked samples from issue #19.
const _e1 = 'Dear JOHN, Auth for card 4XXX..XXXX Date:2026-11-16 16:26:41 '
    'Amt: USD 20.00 Details:OPENAI *CHATGPT SUBSCR . Customer Care: '
    '+250788190000/ +25073736000';
const _m1 = '*165*S*2200 RWF transferred to JOHN DOE (2507XXXXXXXX) at '
    '2026-11-18 09:41:15 .Fee: 100RWF.Balance: 12345RWF.*EN#';
const _e2 = '200000.00 RWF has been successfully sent to JOHN DOE '
    '4********1234. Ref. A00000000000 on 06 Nov 2026 at 08:23 CAT. Balance: '
    'RWF 5000.75 Transaction charge RWF 200.00, SMS alert charge RWF 4.00';

String _llmAnswer(String currencyLine) => '{"is_transaction": true, '
    '"type": "debit", "amount": 20.0, $currencyLine'
    '"merchant": "OPENAI", "account": null, "reference": null, "date": null}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    SmsParser.registerPacks(const []);
    SmsParser.region = 'IN';
    SmsParser.currency = 'INR';
  });

  group('SMS with RWF as the app currency', () {
    setUp(() async {
      await loadSmsPacks();
      SmsParser.region = 'RW';
      SmsParser.currency = 'RWF';
    });

    test('the USD card alert is not recorded and goes to Unadded SMS', () {
      expect(SmsParser.parse(_e1), isNull);
      expect(SmsParser.looksLikeTransaction(_e1), isTrue);
    });

    test('RWF messages are still recorded', () {
      expect(SmsParser.parse(_m1)?.amount, 2200);
      expect(SmsParser.parse(_e2)?.amount, 200000);
    });

    test('a message naming no currency is taken as the app currency', () {
      SmsParser.registerPacks([
        SmsPack.parse(jsonEncode({
          'id': 'rw_no_currency',
          'country': 'RW',
          'senders': ['Bank'],
          'templates': [
            {
              'id': 'paid',
              'direction': 'debit',
              'pattern': r'Paid {amount} to {merchant}\..*',
            },
          ],
        })),
      ]);
      final parsed = SmsParser.parse('Paid 5000 to JOHN DOE. Thanks');
      expect(parsed?.amount, 5000);
      expect(parsed?.currency, isNull);
    });
  });

  test('India templates are unaffected', () {
    expect(SmsParser.parse(kSampleSms)?.amount, 204);
  });

  test('EUR active: an Indian INR SMS is not recorded', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = CurrencyController();
    addTearDown(controller.dispose);
    await loadSmsPacks();
    bindSmsRegion(controller);

    const sms = 'Acct XX456 has been debited with INR 299.00 on 12-Oct-26 '
        'for UPI-SWIGGY. Bal: INR 8,210.50. Call 18002662 for dispute.';
    expect(SmsParser.parse(sms)?.amount, 299);

    await controller.setCurrency(CurrencyProfile.byCode('EUR')!);
    expect(SmsParser.parse(sms), isNull);
  });

  test('KES active: nothing parses, but the message is still flagged', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = CurrencyController();
    addTearDown(controller.dispose);
    await loadSmsPacks();
    bindSmsRegion(controller);
    await controller.setCurrency(CurrencyProfile.byCode('KES')!);

    const sms = 'Confirmed. Ksh1,000.00 paid to JAVA HOUSE on 12/11/26 at 1:15 PM.';
    expect(SmsParser.parse(sms), isNull);
    expect(SmsParser.looksLikeTransaction(sms), isTrue);
    expect(SmsParser.parse(_m1), isNull);
  });

  group('AI fallback with RWF as the app currency', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({'theme.mode': 'light'});
      await CurrencyController.instance
          .setCurrency(CurrencyProfile.byCode('RWF')!);
    });
    tearDown(() => CurrencyController.instance
        .setCurrency(CurrencyProfile.byCode('INR')!));

    test('a USD answer is rejected', () {
      expect(LocalLlmService.parseRawJson(_llmAnswer('"currency": "USD", ')),
          isNull);
    });

    test('an RWF answer or one without a currency is kept', () {
      expect(LocalLlmService.parseRawJson(_llmAnswer('"currency": "RWF", ')),
          isNotNull);
      expect(LocalLlmService.parseRawJson(_llmAnswer('')), isNotNull);
    });

    test('the prompt names the app currency, not INR', () {
      expect(LocalRagRetriever.baseSystemInstructions, contains('"RWF"'));
      expect(LocalRagRetriever.baseSystemInstructions, isNot(contains('INR')));
    });
  });
}
