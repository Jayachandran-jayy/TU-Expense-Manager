// VM only because the sample checker reads pack files from disk.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/core/sms_pack.dart';

import 'sms_packs_samples_test.dart' show packSampleFailures;

const _pack = {
  'id': 'rw_rules',
  'country': 'RW',
  'senders': ['M-Money'],
};
const _rule = {
  'id': 'sent',
  'direction': 'debit',
  'when': ['transferred to'],
  'defaultMerchant': 'Mobile Money',
};
const _momo =
    '*165*S*2200 RWF transferred to JOHN DOE (2507XXXXXXXX) from '
    '12345678 at 2026-11-18 09:41:15 .Fee was: 100 RWF. Balance: 12345 RWF. '
    'FT Id: 30000000001.*EN#';
const _equity =
    '200000.00 RWF has been successfully sent to JOHN DOE '
    '4********1234. Ref. A00000000001 on 06 Nov 2026 at 08:23 CAT. '
    'Balance: RWF 5000.75 Transaction charge RWF 200.00, '
    'SMS alert charge RWF 4.00';

SmsPack _load(Map<String, Object?> fields) =>
    SmsPack.parse(jsonEncode({..._pack, ...fields}));

void _register(Map<String, Object?> fields) {
  SmsParser.registerPacks([_load(fields)]);
  SmsParser.region = 'RW';
  SmsParser.currency = 'RWF';
}

void _registerTransferRules() {
  _register({
    'strip': [r'^\*16[45]\*S\*', r'\*EN#$'],
    'rules': [
      {
        ..._rule,
        'unless': ['*165*S*', '*EN#'],
        'merchant': ['transferred to {merchant} ('],
      },
      {
        ..._rule,
        'id': 'equity_sent',
        'when': ['successfully sent to'],
        'merchant': ['sent to {merchant} 4********1234.'],
      },
    ],
  });
}

void main() {
  tearDown(() {
    SmsParser.registerPacks(const []);
    SmsParser.region = 'IN';
    SmsParser.currency = 'INR';
  });

  test('validates a rules-only pack and names invalid rules', () {
    final missingWhen = {..._rule}..remove('when');
    final missingDirection = {..._rule}..remove('direction');
    final missingMerchant = {..._rule}..remove('defaultMerchant');
    for (final (rule, field) in [
      (missingWhen, 'when'),
      (
        {
          ..._rule,
          'when': ['  '],
        },
        'when',
      ),
      ({..._rule, 'kind': 'credit'}, 'kind'),
      (missingDirection, 'direction'),
      ({..._rule, 'kind': 'ignore', 'direction': 'wrong'}, 'direction'),
      (
        {
          ..._rule,
          'merchant': ['to JOHN DOE'],
        },
        'merchant',
      ),
      (
        {
          ..._rule,
          'merchant': ['to {merchant} {account}'],
        },
        'merchant',
      ),
      (
        {
          ..._rule,
          'merchant': ['{merchant} and {merchant}'],
        },
        'merchant',
      ),
      (missingMerchant, 'merchant'),
      ({..._rule, 'echo': 'yes'}, 'echo'),
      (
        {
          ..._rule,
          'samples': [
            {'text': 123},
          ],
        },
        'sample text',
      ),
      (
        {
          ..._rule,
          'negatives': [123],
        },
        'negatives',
      ),
    ]) {
      expect(
        () => _load({
          'rules': [rule],
        }),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            startsWith('SMS pack "rw_rules" rule "sent" $field'),
          ),
        ),
      );
    }
    for (final fields in [
      <String, Object?>{},
      {'templates': [], 'rules': []},
    ]) {
      expect(
        () => _load(fields),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            allOf(
              contains('rw_rules'),
              contains('templates'),
              contains('rules'),
            ),
          ),
        ),
      );
    }
    expect(
      _load({
        'rules': [_rule],
      }).templates,
      isEmpty,
    );
  });

  test('finds the first valid transaction amount with a currency spelling', () {
    _register({
      'rules': [
        {
          ..._rule,
          'when': ['transferred to', 'JOHN DOE'],
          'unless': ['failed'],
        },
      ],
    });

    const body =
        'Balance was: RWF 12345. Fee: 100 RWF. '
        'BRWF 9999. 9000 RWFExtra. 0 RWF. 1.234,56 RWF. '
        '2,200 frw TRANSFERRED TO John Doe';
    final parsed = SmsParser.parse(body);
    expect(parsed?.amount, 2200);
    expect(parsed?.currency, 'RWF');
    expect(parsed?.templateId, 'sent');
    expect(SmsParser.parse('FRW2200 transferred to JOHN DOE')?.amount, 2200);
    expect(SmsParser.parse('$body FAILED'), isNull);
    expect(SmsParser.parse('2200 RWF transferred to JANE DOE'), isNull);
    expect(SmsParser.parse('2200 transferred to JOHN DOE'), isNull);
  });

  test('uses the pack payment type on rule results when present', () {
    const body = '2200 RWF transferred to JOHN DOE';
    _register({
      'paymentType': 'Mobile Money',
      'rules': [_rule],
    });
    expect(SmsParser.parse(body)?.paymentType, 'Mobile Money');

    _register({
      'rules': [_rule],
    });
    expect(SmsParser.parse(body)?.paymentType, 'Unknown');
  });

  test('rejects a pack payment type that is not a non-empty string', () {
    for (final value in [123, null, '', ' \t ']) {
      expect(
        () => _load({
          'paymentType': value,
          'rules': [_rule],
        }),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'SMS pack "rw_rules" paymentType must be a non-empty string',
          ),
        ),
      );
    }
  });

  test('sums fees after recognized labels', () {
    _registerTransferRules();
    expect(SmsParser.parse(_momo)?.fee, 100);
    final equity = SmsParser.parse(_equity);
    expect(equity?.amount, 200000);
    expect(equity?.fee, 204);
    expect(
      SmsParser.parse(
        '2200 RWF transferred to JOHN DOE. Fees of 10. '
        'Withdraw charges: 20 RWF. Fees was 0.',
      )?.fee,
      30,
    );
    expect(SmsParser.parse('2200 RWF transferred to JOHN DOE')?.fee, isNull);
    expect(SmsParser.parse('2200 RWF transferred to JOHN DOE. Fee: 0')?.fee, 0);
    expect(
      SmsParser.parse(
        '2200 RWF transferred to JOHN DOE. '
        'Charges  RWF 20.00, SMS alert charge RWF 4.00',
      )?.fee,
      24,
    );
    expect(
      SmsParser.parse(
        '2200 RWF transferred to JOHN DOE. Charge RWF 0.00 Ref. 1',
      )?.fee,
      0,
    );
    expect(
      SmsParser.parse(
        '2200 RWF transferred to JOHN DOE. Fee paid: 350 RWF.',
      )?.fee,
      350,
    );
    expect(
      SmsParser.parse(
        '2200 RWF transferred to JOHN DOE. '
        'Transaction Charge: RWF 3.00. Notification Charge: RWF 0.00.',
      )?.fee,
      3,
    );
  });

  test('finds the first reference token with at least one digit', () {
    _registerTransferRules();
    const sent = '2200 RWF transferred to JOHN DOE';
    expect(SmsParser.parse(_momo)?.reference, '30000000001');
    expect(SmsParser.parse(_equity)?.reference, 'A00000000001');
    expect(
      SmsParser.parse(
        '$sent. Refund A12. Ref: ABC. Financial Transaction Id: T123. TxId: 456.',
      )?.reference,
      'T123',
    );
    expect(SmsParser.parse('$sent. TransactionId: ZX1A')?.reference, 'ZX1A');
    expect(SmsParser.parse('$sent. TxIdT900')?.reference, 'T900');
    expect(SmsParser.parse('$sent. REF 502')?.reference, '502');
    expect(SmsParser.parse('$sent. Refund A12')?.reference, '');
  });

  test('finds the first accepted date and preserves arrival when undated', () {
    _registerTransferRules();

    final momo = SmsParser.parse(_momo);
    expect(momo?.date, DateTime(2026, 11, 18, 9, 41, 15));
    expect(momo?.hasExplicitTime, isTrue);

    final equity = SmsParser.parse(_equity);
    expect(equity?.date, DateTime.utc(2026, 11, 6, 6, 23).toLocal());
    expect(equity?.hasExplicitTime, isTrue);

    const sent = '2200 RWF transferred to JOHN DOE';
    final arrival = DateTime(2026, 11, 18, 10, 15, 30, 123);
    final dateOnly = SmsParser.parse(
      '$sent. Invalid date 2026-13-01. Paid on 18-11.',
      receivedAt: arrival,
    );
    expect(dateOnly?.date, DateTime(2026, 11, 18, 10, 15, 30));
    expect(dateOnly?.hasExplicitTime, isFalse);

    final undated = SmsParser.parse(sent, receivedAt: arrival);
    expect(undated?.date, arrival);
    expect(undated?.hasExplicitTime, isFalse);
  });

  test('extracts merchants from ordered literal patterns with a default', () {
    _registerTransferRules();
    final momo = SmsParser.parse(_momo);
    expect(momo?.amount, 2200);
    expect(momo?.currency, 'RWF');
    expect(momo?.direction, TxnDirection.debit);
    expect(momo?.paymentType, 'Unknown');
    expect(momo?.merchant, 'JOHN DOE');
    expect(SmsParser.parse(_equity)?.merchant, 'JOHN DOE');

    _register({
      'rules': [
        {
          ..._rule,
          'merchant': [
            'Pay. {merchant} [',
            'Empty({merchant})',
            'Paid   at {merchant}',
            'transferred to {merchant} /',
          ],
        },
      ],
    });
    expect(
      SmsParser.parse(
        '2200 RWF transferred to JANE DOE / PayX WRONG [ '
        'Empty( ) PAID\nAT UPI_JOHN   DOE. \nAnother line',
      )?.merchant,
      'JOHN DOE',
    );
    expect(
      SmsParser.parse('2200 RWF transferred to an account')?.merchant,
      'Mobile Money',
    );
  });

  test('removes one trailing phone or masked account number', () {
    _register({
      'rules': [
        {
          ..._rule,
          'when': ['sent to'],
          'merchant': ['sent to {merchant}.'],
        },
      ],
    });

    for (final (capture, merchant) in [
      ('JOHN DOE 250700000000', 'JOHN DOE'),
      ('JOHN DOE 2507XXXXXXXX', 'JOHN DOE'),
      ('JOHN DOE 0*****0000', 'JOHN DOE'),
      ('JOHN DOE 0*****XXXX', 'JOHN DOE'),
      ('JOHN DOE 4********0000', 'JOHN DOE'),
      ('JOHN XXXXXXXXXX', 'JOHN XXXXXXXXXX'),
      ('ALICE 123456', 'ALICE 123456'),
      ('ALICE *********', 'ALICE'),
      ('ALICE 123456789', 'ALICE'),
      ('ALICE 123456789 250700000000', 'ALICE 123456789'),
      ('250700000000', '250700000000'),
    ]) {
      expect(SmsParser.parse('2200 RWF sent to $capture.')?.merchant, merchant);
    }
  });

  test('propagates kind and echo with defaults for ordinary expenses', () {
    _register({
      'rules': [
        {
          ..._rule,
          'id': 'out',
          'when': ['sent'],
          'kind': 'transfer_out',
          'echo': true,
        },
        {
          ..._rule,
          'id': 'in',
          'when': ['received'],
          'kind': 'transfer_in',
          'direction': 'credit',
        },
        _rule,
      ],
    });

    final outgoing = SmsParser.parse('Sent 2200 RWF to JOHN DOE')!;
    expect(outgoing.kind, TxnKind.transferOut);
    expect(outgoing.kind.id, 'transfer_out');
    expect(outgoing.echo, isTrue);

    final incoming = SmsParser.parse('Received 2200 RWF from JOHN DOE')!;
    expect(incoming.kind, TxnKind.transferIn);
    expect(incoming.direction, TxnDirection.credit);
    expect(incoming.echo, isFalse);

    final expense = SmsParser.parse('2200 RWF transferred to JOHN DOE')!;
    expect(expense.kind, TxnKind.expense);
    expect(expense.echo, isFalse);
  });

  test(
    'classifies the first successful rule and suppresses ignored messages',
    () {
      _register({
        'keywords': ['transferred to'],
        'rules': [
          {
            ..._rule,
            'id': 'posted',
            'when': ['confirmed'],
          },
          {
            'id': 'notice',
            'kind': 'ignore',
            'when': ['promo notice'],
          },
          _rule,
        ],
      });

      const ignored = 'PROMO NOTICE: paid 2200 RWF transferred to JOHN DOE';
      expect(SmsParser.parse(ignored), isNull);
      expect(SmsParser.classify(ignored), SmsClass.ignored);
      expect(SmsParser.looksLikeTransaction(ignored), isFalse);
      expect(
        SmsParser.classify('promo notice without an amount'),
        SmsClass.ignored,
      );

      const parsed = '2200 RWF transferred to JOHN DOE';
      expect(SmsParser.classify(parsed), SmsClass.parsed);
      expect(SmsParser.looksLikeTransaction(parsed), isTrue);
      expect(SmsParser.classify('$ignored confirmed'), SmsClass.parsed);
      expect(SmsParser.looksLikeTransaction('$ignored confirmed'), isTrue);
      expect(SmsParser.classify('hello JOHN DOE'), SmsClass.unknown);
      expect(SmsParser.looksLikeTransaction('hello JOHN DOE'), isFalse);

      SmsParser.region = 'IN';
      expect(SmsParser.classify(ignored), SmsClass.unknown);
      expect(SmsParser.looksLikeTransaction(ignored), isTrue);
    },
  );

  test(
    'tries all rules before pack templates and falls through failed rules',
    () {
      const body = '2200 RWF transferred to JOHN DOE';
      const template = {
        'id': 'template_sent',
        'direction': 'debit',
        'pattern': '{amount} {currency} transferred to {merchant}',
      };
      final early = _load({
        'id': 'rw_early',
        'templates': [template],
      });
      final late = _load({
        'id': 'rw_late',
        'rules': [
          _rule,
          {..._rule, 'id': 'second_rule'},
        ],
        'templates': [template],
      });

      SmsParser.region = 'RW';
      SmsParser.currency = 'RWF';
      SmsParser.registerPacks([late]);
      expect(SmsParser.parse(body)?.templateId, 'sent');
      SmsParser.registerPacks([early, late]);
      expect(SmsParser.parse(body)?.templateId, 'sent');

      final firstRules = _load({
        'id': 'rw_first_rules',
        'rules': [
          {
            'id': 'missing_merchant',
            'direction': 'debit',
            'when': ['transferred'],
            'merchant': ['at {merchant} /'],
          },
          {..._rule, 'id': 'first_pack_rule'},
        ],
      });
      SmsParser.registerPacks([early, firstRules, late]);
      expect(SmsParser.parse(body)?.templateId, 'first_pack_rule');

      final noAmount = _load({
        'id': 'rw_no_amount',
        'strip': ['^2200 RWF '],
        'rules': [
          {..._rule, 'id': 'missing_amount'},
        ],
      });
      SmsParser.registerPacks([noAmount, late]);
      expect(SmsParser.parse(body)?.templateId, 'sent');

      SmsParser.registerPacks([noAmount, early]);
      expect(SmsParser.parse(body)?.templateId, 'template_sent');
    },
  );

  test('classifies a foreign-currency rule match as unknown', () {
    _register({
      'keywords': ['transferred to'],
      'rules': [
        _rule,
        {
          'id': 'notice',
          'kind': 'ignore',
          'when': ['notice'],
        },
      ],
    });

    const body = '20 USD transferred to JOHN DOE. Notice.';
    expect(SmsParser.parse(body), isNull);
    expect(SmsParser.classify(body), SmsClass.unknown);
    expect(SmsParser.looksLikeTransaction(body), isTrue);

    SmsParser.currency = 'USD';
    expect(SmsParser.parse(body)?.currency, 'USD');
    expect(SmsParser.classify(body), SmsClass.parsed);
  });

  test('reports a broken sample and negative with the pack and rule named', () {
    final root = Directory.systemTemp.createTempSync('sms_rule_samples_');
    addTearDown(() => root.deleteSync(recursive: true));
    final file = File('${root.path}/rw_rules.json');
    file.writeAsStringSync(
      jsonEncode({
        ..._pack,
        'rules': [
          {
            ..._rule,
            'samples': [
              {
                'text': _momo,
                'expect': {'amount': 9999},
              },
            ],
            'negatives': [_momo],
          },
        ],
      }),
    );

    final failures = packSampleFailures(root);
    expect(failures, hasLength(2));
    expect(
      failures.first,
      allOf(
        startsWith('pack "rw_rules" rule "sent" sample 0:'),
        contains('amount expected 9999 but got 2200.0'),
      ),
    );
    expect(
      failures.last,
      startsWith('pack "rw_rules" rule "sent" negative 0:'),
    );
  });
}
