import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/core/pii_sanitizer.dart';

void main() {
  group('PiiSanitizer', () {
    const sanitizer = PiiSanitizer();

    test('masks bank account numbers and card numbers', () {
      const sms = 'Alert: Rs 500 debited from A/c 54321 on 12-Oct. Card ending 8174 used.';
      final result = sanitizer.sanitize(sms);

      expect(result.hasRedactions, isTrue);
      expect(result.sanitizedText, contains('A/c *XXXX'));
      expect(result.sanitizedText, contains('Card ending *XXXX'));
      expect(result.sanitizedText, contains('Rs 500 debited'));
      expect(result.detectedEntities, contains('Account / Card Number'));
    });

    test('masks balances while keeping transaction amount intact', () {
      const sms = 'Txn of Rs.1,250.00 at SWIGGY. Avail Bal: Rs 45,210.50. Ref: 428192847192.';
      final result = sanitizer.sanitize(sms);

      expect(result.hasRedactions, isTrue);
      expect(result.sanitizedText, contains('Rs.1,250.00 at SWIGGY'));
      expect(result.sanitizedText, contains('Avail Bal: Rs [MASKED]'));
      expect(result.sanitizedText, contains('Ref: [MASKED]'));
      expect(result.detectedEntities, contains('Account Balance'));
      expect(result.detectedEntities, contains('Reference / UTR / RRN'));
    });

    test('masks phone numbers, OTPs, and emails', () {
      const sms = 'Your OTP is 482910 for txn of Rs 90. Contact 9876543210 or help@bank.com for query.';
      final result = sanitizer.sanitize(sms);

      expect(result.sanitizedText, contains('[OTP]'));
      expect(result.sanitizedText, contains('[PHONE]'));
      expect(result.sanitizedText, contains('[EMAIL]'));
      expect(result.sanitizedText, isNot(contains('482910')));
      expect(result.sanitizedText, isNot(contains('9876543210')));
      expect(result.sanitizedText, isNot(contains('help@bank.com')));
    });

    test('masks UPI IDs, PAN, and Australian BSB and account numbers', () {
      const sms = 'Paid Rs 200 to shop@okhdfcbank. PAN ABCDE1234F. BSB 062-000 Acc 12345678.';
      final result = sanitizer.sanitize(sms);

      expect(result.sanitizedText, contains('[UPI_ID]'));
      expect(result.sanitizedText, contains('[PAN]'));
      expect(result.sanitizedText, contains('[BSB]'));
      expect(result.sanitizedText, contains('Acc *XXXX'));
      expect(result.sanitizedText, isNot(contains('shop@okhdfcbank')));
      expect(result.sanitizedText, isNot(contains('ABCDE1234F')));
      expect(result.sanitizedText, isNot(contains('062-000')));
      expect(result.sanitizedText, contains('Rs 200'));
      expect(result.detectedEntities, containsAll(<String>['UPI ID', 'PAN', 'BSB']));
    });

    test('sanitized output has nothing left to redact', () {
      const sms = 'Your OTP is 482910. A/c 54321 debited Rs 500. Bal: Rs 12,000. Mail help@bank.com';
      final once = sanitizer.sanitize(sms);
      final twice = sanitizer.sanitize(once.sanitizedText);

      expect(twice.hasRedactions, isFalse);
      expect(twice.sanitizedText, once.sanitizedText);
    });

    test('masks balances written with any registry spelling, before or after the number', () {
      for (final String sms in <String>[
        'Received 70000 RWF. Balance:50000 RWF. FT Id: 1.',
        'Sent 200.00 RWF. Balance: RWF 5000.75 Transaction charge RWF 200.00',
        'Received RWF 205000.00. Your new balance is RWF 205081.75',
        'Paid 2200 RWF. Balance: 12345RWF.',
        'Paid 2,200 RWF.  Balance: 50,000 RWF. Fee 0 RWF.',
        'Paid 1000 KES. Bal KSh 7,500.50',
      ]) {
        final result = sanitizer.sanitize(sms);
        for (final String balance in <String>['50000', '5000.75', '205081.75', '12345', '50,000', '7,500.50']) {
          expect(result.sanitizedText, isNot(contains(balance)), reason: sms);
        }
        expect(result.detectedEntities, contains('Account Balance'), reason: sms);
      }
      expect(sanitizer.sanitize('Sent 200.00 RWF. Balance: RWF 5000.75').sanitizedText,
          'Sent 200.00 RWF. Balance: RWF [MASKED]');
    });

    test('masks Rwandan phone numbers in every written form', () {
      const sms = 'Call 250788123456, +250738123456 or 0788123456. Ref (*********123).';
      final result = sanitizer.sanitize(sms);

      expect(result.sanitizedText, isNot(contains('788123456')));
      expect(result.sanitizedText, isNot(contains('738123456')));
      expect(result.sanitizedText, isNot(contains('*********123')));
      expect(result.detectedEntities, contains('Phone Number'));
    });

    test('labels a partly starred number as an account or card', () {
      const sms =
          '200000.00 RWF has been successfully sent to JOHN DOE 4********1234.';
      final result = sanitizer.sanitize(sms);

      expect(result.detectedEntities, contains('Account / Card Number'));
      expect(result.detectedEntities, isNot(contains('Phone Number')));
    });

    test('masks AcctId values and names after from, to, Sender: and Dear', () {
      const sms = 'Dear JOHN, received from JANE DOE (0788123456). Sender:MARY ANN,AcctId:1234567890123456,FSPId:015. '
          'Sent to PETER PAN at Airtel.';
      final result = sanitizer.sanitize(sms);

      for (final String name in <String>['JOHN', 'JANE', 'DOE', 'MARY', 'ANN', 'PETER', 'PAN', '1234567890123456']) {
        expect(result.sanitizedText, isNot(contains(name)));
      }
      expect(result.sanitizedText, contains('FSPId:015'));
      expect(result.sanitizedText, contains('Airtel'));
      expect(result.detectedEntities, containsAll(<String>['Name', 'Account ID']));
    });

    test('keeps single-word bank and merchant names after from and to', () {
      const sms = 'Rs 500 debited from ICICI Bank Credit Card, paid to SWIGGY.';
      final result = sanitizer.sanitize(sms);

      expect(result.sanitizedText, contains('from ICICI Bank'));
      expect(sanitizer.sanitize('Rs 90 debited from HDFC BANK on 12-Oct.').sanitizedText,
          contains('from HDFC BANK'));
      expect(result.sanitizedText, contains('to SWIGGY'));
    });

    group('Rwanda samples from #19', () {
      const m2 = 'You have received 70000 RWF from JANE DOE (*********123) at 2026-11-15 17:28:02. '
          'Message from sender: Sender:JANE DOE,AcctId:4000123412341234,FSPId:015,FSP:AccessBank. '
          'Balance:50000 RWF. FT Id: 30000000001.';
      const e2 = '200000.00 RWF has been successfully sent to JOHN DOE 4********1234. Ref. A00000000000 '
          'on 06 Nov 2026 at 08:23 CAT. Balance: RWF 5000.75 Transaction charge RWF 200.00, '
          'SMS alert charge RWF 4.00';

      test('M2 keeps the amount and loses balance, phone, account ID and name', () {
        final String out = sanitizer.sanitize(m2).sanitizedText;
        expect(out, contains('received 70000 RWF from'));
        for (final String pii in <String>['JANE', 'DOE', '*********123', '4000123412341234', '50000 RWF']) {
          expect(out, isNot(contains(pii)));
        }
      });

      test('E2 keeps the amount and charges and loses balance, account and name', () {
        final String out = sanitizer.sanitize(e2).sanitizedText;
        expect(out, startsWith('200000.00 RWF has been successfully sent to'));
        expect(out, contains('Transaction charge RWF 200.00'));
        for (final String pii in <String>['JOHN', 'DOE', '4********1234', '5000.75']) {
          expect(out, isNot(contains(pii)));
        }
      });

      test('sanitized samples have nothing left to redact', () {
        for (final String sms in <String>[m2, e2]) {
          final once = sanitizer.sanitize(sms).sanitizedText;
          expect(sanitizer.sanitize(once).hasRedactions, isFalse, reason: once);
        }
      });
    });

    group('mixed-case names in MoMo and Equity shapes', () {
      final Map<String, List<String>> cases = <String, List<String>>{
        '*165*S*2200 RWF transferred to Marie UWASE (250788123456) at 2026-11-18 09:41:15 .Fee: 100RWF.':
            <String>['Marie', 'UWASE', '788123456'],
        'You have received 70000 RWF from Eric Mugisha (*********123) at 2026-11-15 17:28:02. '
                'Message from sender: Sender:Eric Mugisha,AcctId:X,FSPId:015.':
            <String>['Eric', 'Mugisha', '*********123'],
        'TransactionId: 30000000004 Your payment of 1000 RWF to Claude NIYONZIMA at Airtel with token':
            <String>['Claude', 'NIYONZIMA'],
        'TxId:30000000003*S*Your payment of 2,200 RWF to Grace 1234567 was completed at 2026-11-11 00:01:01.':
            <String>['Grace', '1234567'],
        '200000.00 RWF has been successfully sent to Jean Paul HABIMANA 4********1234. Ref. A00000000000':
            <String>['Jean', 'Paul', 'HABIMANA', '4********1234'],
        'Customer Care: +250788190000/ +25073736000': <String>['788190000', '73736000'],
      };

      test('leave no name, merchant code or phone behind', () {
        cases.forEach((String sms, List<String> pii) {
          final String out = sanitizer.sanitize(sms).sanitizedText;
          for (final String value in pii) {
            expect(out, isNot(contains(value)), reason: out);
          }
          expect(sanitizer.sanitize(out).hasRedactions, isFalse, reason: out);
        });
      });

      test('keep the amount, fee, reference and date', () {
        final String out = sanitizer.sanitize(cases.keys.elementAt(3)).sanitizedText;
        expect(out, contains('TxId:30000000003*S*Your payment of 2,200 RWF to [NAME]'));
        expect(out, contains('was completed at 2026-11-11 00:01:01.'));
      });
    });

    test('handles empty input gracefully', () {
      final result = sanitizer.sanitize('   ');
      expect(result.hasRedactions, isFalse);
      expect(result.maskedCount, 0);
    });
  });
}
