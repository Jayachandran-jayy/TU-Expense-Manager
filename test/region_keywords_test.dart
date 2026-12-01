import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/core/sms_pack.dart';

// Masked samples from issue #19.
const momoReceived = 'You have received 70000 RWF from JANE DOE (*********123) '
    'at 2026-11-15 17:28:02. Message from sender: Sender:JANE DOE,'
    'AcctId:XXXXXXXXXXXXXXXX,FSPId:015,FSP:AccessBank. Balance:50000 RWF. '
    'FT Id: 30000000001.';
const momoAirtime = "*164*S*Y'ello, A transaction of 50 RWF by Voice Pack MTN "
    'was completed at 2026-11-11 09:32:45. Balance:20000 RWF. Fee  0 RWF. '
    'FT Id: 30000000002. ET  Id: 10000000000000001.*EN#';
const momoMerchant = 'TxId:30000000003*S*Your payment of 2,200 RWF to ALICE '
    '1234567 was completed at 2026-11-11 00:01:01.  Balance: 50,000 RWF. '
    'Fee 0 RWF.*EN#';
const equitySent = '200000.00 RWF has been successfully sent to JOHN DOE '
    '4********1234. Ref. A00000000000 on 06 Nov 2026 at 08:23 CAT. Balance: '
    'RWF 5000.75 Transaction charge RWF 200.00, SMS alert charge RWF 4.00';
const equityReceived = 'You have just received RWF 205000.00 4000000000000, '
    'REF  S0000000 06 Nov 2026 on eKash. Your new balance is RWF 205081.75';

const otp = 'Your OTP is 123456';
const promo = 'Dial *182*7*1# to buy Internet bundles and enjoy more!';

SmsPack rwPack({Object? keywords = const [
  'received',
  'transferred',
  'payment of',
  'successfully sent',
  'FT Id',
  'TxId',
  'Auth for card',
  'débité',
]}) {
  final json = <String, Object?>{
    'id': 'rw_keywords_test',
    'country': 'RW',
    'senders': ['M-Money'],
    'keywords': ?keywords,
    'templates': [
      {
        'id': 't',
        'direction': 'debit',
        'pattern': r'{amount} RWF to {merchant}\..*',
      },
    ],
  };
  return SmsPack.parse(jsonEncode(json));
}

void useRw() {
  SmsParser.registerPacks([rwPack()]);
  SmsParser.region = 'RW';
}

void main() {
  tearDown(() {
    SmsParser.registerPacks(const []);
    SmsParser.region = 'IN';
    SmsParser.currency = 'INR';
  });

  group('SmsPack keywords', () {
    test('reads the optional keywords list', () {
      expect(rwPack(keywords: ['FT Id', 'TxId']).keywords, ['FT Id', 'TxId']);
      expect(rwPack(keywords: null).keywords, isEmpty);
    });

    test('rejects keywords that are not a list of strings', () {
      expect(() => rwPack(keywords: 'FT Id'), throwsFormatException);
      expect(() => rwPack(keywords: [1]), throwsFormatException);
    });
  });

  group('looksLikeTransaction with region keywords', () {
    test('flags the MoMo and Equity samples once an RW pack is registered', () {
      useRw();
      for (final sms in [
        momoReceived,
        momoAirtime,
        momoMerchant,
        equitySent,
        equityReceived,
      ]) {
        expect(SmsParser.looksLikeTransaction(sms), isTrue, reason: sms);
      }
    });

    test('a region keyword counts only for packs of the active region', () {
      const sms = 'FT Id: 30000000001 is complete';
      expect(SmsParser.looksLikeTransaction(sms), isFalse);
      SmsParser.registerPacks([rwPack()]);
      expect(SmsParser.looksLikeTransaction(sms), isFalse); // region still IN
      SmsParser.region = 'RW';
      expect(SmsParser.looksLikeTransaction(sms), isTrue);
    });

    test('a currency next to a number does not flag on its own', () {
      const messages = [
        'You have sent 5000 RWF to JOHN DOE (2507XXXXXXXX).',
        'R 250 at the till',
        'Card \$20.00 at SHOP',
        'Dial *182*7*1# to buy a 1000 RWF bundle and get 20% bonus!',
      ];

      SmsParser.region = 'IN';
      for (final region in ['IN', 'RW']) {
        if (region == 'RW') useRw();
        for (final sms in messages) {
          expect(
            SmsParser.looksLikeTransaction(sms),
            isFalse,
            reason: '$region: $sms',
          );
        }
      }
    });

    test('flags a French débité message through a pack keyword', () {
      useRw();
      expect(
        SmsParser.looksLikeTransaction(
            'Votre compte a été débité de 5 000 FCFA le 12/11/2026.'),
        isTrue,
      );
    });

    test('OTP and promo messages are not flagged', () {
      for (final region in ['IN', 'RW']) {
        SmsParser.registerPacks([rwPack()]);
        SmsParser.region = region;
        expect(SmsParser.looksLikeTransaction(otp), isFalse, reason: region);
        expect(SmsParser.looksLikeTransaction(promo), isFalse, reason: region);
      }
    });

    test('Indian behaviour is unchanged', () {
      expect(
        SmsParser.looksLikeTransaction(
            'Amt Deducted! Rs.11500 from your HDFC Bank A/c XX0444'),
        isTrue,
      );
      expect(SmsParser.looksLikeTransaction('₹53 spent at SWIGGY'), isTrue);
      expect(SmsParser.looksLikeTransaction('Hey, how are you?'), isFalse);
    });
  });
}
