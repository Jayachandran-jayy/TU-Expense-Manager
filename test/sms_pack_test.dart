import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/core/sms_pack.dart';

// Masked samples from issue #19.
const String m1 = '*165*S*2200 RWF transferred to JOHN DOE (2507XXXXXXXX) at '
    '2026-11-18 09:41:15 .Fee: 100RWF.Balance: 12345RWF.Dial *182*1*3# and '
    'send money abroad *EN#';
const String e1 = 'Dear JOHN, Auth for card 4XXX..XXXX Date:2026-11-16 16:26:41 '
    'Amt: USD 20.00 Details:OPENAI *CHATGPT SUBSCR . Customer Care: '
    '+250788190000/ +25073736000';

Map<String, Object?> rwPack({List<String>? strip, String? m1Pattern}) => {
      'id': 'rw_test',
      'country': 'RW',
      'senders': ['M-Money', 'EQUITYBANK'],
      'strip': strip ?? [r'^\*16[45]\*S\*', r'\*EN#$'],
      'templates': [
        {
          'id': 'momo_sent',
          'direction': 'debit',
          'pattern': m1Pattern ??
              r'{amount}\s*{currency} transferred to {merchant} \(.*?\) at '
                  r'{date}\s*\.Fee:\s*{fee}\s*RWF\..*',
          'samples': [
            {
              'text': m1,
              'expect': {'amount': 2200, 'fee': 100},
            },
          ],
          'negatives': ['Your OTP is 123456'],
        },
        {
          'id': 'equity_card',
          'direction': 'debit',
          'pattern': r'Dear .+?, Auth for card {instrument} Date:{date} '
              r'Amt: {currency} {amount} Details:{merchant} \. Customer Care:.*',
        },
      ],
    };

SmsPack load(Map<String, Object?> json) => SmsPack.parse(jsonEncode(json));

void main() {
  tearDown(() {
    SmsParser.registerPacks(const []);
    SmsParser.region = 'IN';
    SmsParser.currency = 'INR';
  });

  group('SmsPack.parse', () {
    test('reads the pack fields', () {
      final pack = load(rwPack());
      expect(pack.id, 'rw_test');
      expect(pack.country, 'RW');
      expect(pack.senders, ['M-Money', 'EQUITYBANK']);
      expect(pack.templates.map((t) => t.template.id),
          ['momo_sent', 'equity_card']);
      expect(pack.templates.first.template.direction, TxnDirection.debit);
      expect(pack.templates.first.samples.single.text, m1);
      expect(pack.templates.first.samples.single.expect['fee'], 100);
      expect(pack.templates.first.negatives, ['Your OTP is 123456']);
    });

    test('expands placeholders into named groups', () {
      final pattern = load(rwPack()).templates.first.template.pattern;
      expect(pattern.pattern, isNot(contains('{amount}')));
      final match = pattern.firstMatch(
          '2,200 Frw transferred to JANE (x) at 2026-11-18 09:41:15 .Fee: 0 RWF. ok');
      expect(match, isNotNull);
      expect(match!.namedGroup('amount'), '2,200');
      expect(match.namedGroup('currency'), 'Frw');
      expect(match.namedGroup('merchant'), 'JANE');
      expect(match.namedGroup('date'), startsWith('2026-11-18 09:41:15'));
      expect(match.namedGroup('fee'), '0');
    });

    test('{amount} captures a wide run so a foreign grouping is rejected, not truncated', () {
      SmsParser.registerPacks([load(rwPack())]);
      SmsParser.region = 'RW';
      SmsParser.currency = 'RWF';
      const body = '1.234,56 RWF transferred to JANE (x) at 2026-11-18 09:41:15 '
          '.Fee: 0 RWF. ok';
      expect(SmsParser.parse(body), isNull);
    });

    test('an unknown placeholder is a bad pack', () {
      expect(
        () => load(rwPack(m1Pattern: '{amount} to {merchant} {balance}')),
        throwsA(isA<FormatException>().having(
            (e) => e.message, 'message', contains('balance'))),
      );
    });

    test('bad packs throw', () {
      expect(() => SmsPack.parse('not json'), throwsFormatException);
      expect(() => load({...rwPack(), 'templates': []}), throwsFormatException);
      expect(() => load({...rwPack(), 'country': 'XX'}), throwsFormatException);
      final badDirection = rwPack();
      (badDirection['templates'] as List).first['direction'] = 'sideways';
      expect(() => load(badDirection), throwsFormatException);
      expect(() => load(rwPack(m1Pattern: '{amount} ( {merchant}')),
          throwsFormatException);
      expect(() => load(rwPack(m1Pattern: 'paid {amount} to nobody')),
          throwsFormatException);
    });

    test('loadAll surfaces a bad pack in debug and tests', () {
      expect(
        () => SmsPack.loadAll([jsonEncode(rwPack()), '{"id": "broken"}']),
        throwsFormatException,
      );
      expect(SmsPack.loadAll([jsonEncode(rwPack())]).single.id, 'rw_test');
    });
  });

  group('SmsParser with packs', () {
    setUp(() {
      SmsParser.registerPacks([load(rwPack())]);
      SmsParser.region = 'RW';
      SmsParser.currency = 'RWF';
    });

    test('matches M1 end to end after stripping the USSD wrappers', () {
      final parsed = SmsParser.parse(m1)!;
      expect(parsed.amount, 2200);
      expect(parsed.direction, TxnDirection.debit);
      expect(parsed.merchant, 'JOHN DOE');
      expect(parsed.date, DateTime(2026, 11, 18, 9, 41, 15));
      expect(parsed.reference, '');
      expect(parsed.fee, 100);
      expect(parsed.currency, 'RWF');
      expect(parsed.templateId, 'momo_sent');
    });

    test('without the strip list the wrapped message does not match', () {
      SmsParser.registerPacks([load(rwPack(strip: []))]);
      expect(SmsParser.parse(m1), isNull);
    });

    test('the pattern is anchored at both ends', () {
      expect(SmsParser.parse('Hello $m1'), isNull);
      final strict = rwPack(
          m1Pattern: r'{amount}\s*{currency} transferred to {merchant} \(');
      SmsParser.registerPacks([load(strict)]);
      expect(SmsParser.parse(m1), isNull);
    });

    test('a USD message is not recorded in RWF (#17)', () {
      expect(SmsParser.parse(e1), isNull);
    });

    test('negatives give null', () {
      expect(SmsParser.parse('Your OTP is 123456'), isNull);
    });
  });

  group('region selection', () {
    setUp(() => SmsParser.registerPacks([load(rwPack())]));

    test('IN runs only the Dart templates', () {
      SmsParser.region = 'IN';
      expect(SmsParser.parse(m1), isNull);
      final parsed = SmsParser.parse(kSampleSms)!;
      expect(parsed.amount, 204);
      expect(parsed.currency, isNull);
      expect(parsed.fee, isNull);
    });

    test('RW runs only the RW packs', () {
      SmsParser.region = 'RW';
      SmsParser.currency = 'RWF';
      expect(SmsParser.parse(kSampleSms), isNull);
      expect(SmsParser.parse(m1), isNotNull);
    });

    test('a region with no packs parses nothing', () {
      SmsParser.region = 'KE';
      expect(SmsParser.parse(m1), isNull);
      expect(SmsParser.parse(kSampleSms), isNull);
    });
  });
}
