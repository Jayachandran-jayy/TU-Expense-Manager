// VM only because this test reads pack files with dart:io.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/core/sms_pack.dart';

List<SmsPack> _loadPacks(Directory root) {
  final files = root
      .listSync(recursive: true)
      .whereType<File>()
      .where(
        (file) =>
            file.path.endsWith('.json') &&
            p.basename(file.path) != 'keywords.json',
      )
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  final packs = <SmsPack>[];
  for (final file in files) {
    try {
      packs.add(SmsPack.parse(file.readAsStringSync()));
    } on FormatException catch (e) {
      throw FormatException('${file.path}: ${e.message}');
    }
  }
  return packs;
}

List<String> packSampleFailures(Directory root) {
  if (!root.existsSync()) return [];

  final packs = _loadPacks(root);
  SmsParser.registerPacks(packs);

  final failures = <String>[];
  for (final pack in packs) {
    SmsParser.region = pack.country;
    SmsParser.currency = CurrencyProfile.byCountry(pack.country)!.code;
    for (final entry in pack.templates) {
      final templateId = entry.template.id;
      final label = 'pack "${pack.id}" template "$templateId"';
      for (final (i, sample) in entry.samples.indexed) {
        failures.addAll(
          _sampleFailures('$label sample $i: ${sample.text}', templateId, sample),
        );
      }
      for (final (i, text) in entry.negatives.indexed) {
        final parsed = SmsParser.parse(text);
        if (parsed != null) {
          failures.add(
            '$label negative $i: $text: '
            'parsed as ${parsed.templateId} ${parsed.amount}',
          );
        }
      }
    }
    for (final rule in pack.rules) {
      final label = 'pack "${pack.id}" rule "${rule.id}"';
      for (final (i, sample) in rule.samples.indexed) {
        final sampleLabel = '$label sample $i: ${sample.text}';
        if (rule.ignore) {
          if (SmsParser.classify(sample.text) != SmsClass.ignored) {
            failures.add('$sampleLabel: expected ignored');
          }
        } else {
          failures.addAll(_sampleFailures(sampleLabel, rule.id, sample));
        }
      }
      for (final (i, text) in rule.negatives.indexed) {
        if (rule.ignore) {
          if (SmsParser.classify(text) == SmsClass.ignored) {
            failures.add('$label negative $i: $text: unexpectedly ignored');
          }
        } else {
          final parsed = SmsParser.parse(text);
          if (parsed != null && parsed.templateId == rule.id) {
            failures.add(
              '$label negative $i: $text: parsed as ${rule.id} ${parsed.amount}',
            );
          }
        }
      }
    }
  }
  return failures;
}

List<String> _sampleFailures(
  String label,
  String matchId,
  ({String text, Map<String, Object?> expect}) sample,
) {
  final parsed = SmsParser.parse(sample.text);
  // #17: a sample in another currency must stay out of the ledger.
  final currency = sample.expect['currency'];
  if (currency != null && currency != SmsParser.currency) {
    return parsed == null ? [] : ['$label: foreign currency was recorded'];
  }
  if (parsed == null) return ['$label: did not parse'];

  final failures = <String>[];
  if (parsed.templateId != matchId) {
    failures.add('$label: matched "${parsed.templateId}" instead');
  }
  for (final MapEntry(key: key, value: value) in sample.expect.entries) {
    final comparison = switch (key) {
      'amount' => (parsed.amount, (value as num).toDouble()),
      'fee' => (parsed.fee, (value as num?)?.toDouble()),
      'merchant' => (parsed.merchant, value),
      'ref' => (parsed.reference, value),
      'currency' => (parsed.currency, value),
      'direction' => (parsed.direction.name, value),
      'date' => (parsed.date, _expectedDate(sample.text, value as String)),
      'kind' => (parsed.kind.id, value),
      'echo' => (parsed.echo, value),
      _ => null,
    };
    if (comparison == null) {
      failures.add('$label: unknown expect key $key');
      continue;
    }
    final (actual, expected) = comparison;
    if (actual != expected) {
      failures.add('$label: $key expected $value but got $actual');
    }
  }
  return failures;
}

/// An `expect.date` is the wall-clock time written in the message. When the
/// message names its zone (`CAT`, or an offset like `+02:00`), the parser turns
/// it into the device's local time, so the expected value is read in that zone
/// too; otherwise the test would only pass on a machine set to Rwanda time.
DateTime _expectedDate(String text, String value) {
  final offset = RegExp(r'[+-]\d{2}:\d{2}\b').firstMatch(text)?.group(0) ??
      (RegExp(r'\bCAT\b').hasMatch(text) ? '+02:00' : null);
  return offset == null
      ? DateTime.parse(value)
      : DateTime.parse('$value$offset').toLocal();
}

const _sampleText =
    '*165*S*2200 RWF transferred to JOHN DOE (2507XXXXXXXX) at '
    '2026-11-18 09:41:15 .Fee: 100RWF.Balance: 12345RWF.*EN#';

Map<String, Object?> _rwPack({
  required int amount,
  List<String> negatives = const [],
}) => {
  'id': 'rw_broken',
  'country': 'RW',
  'senders': ['M-Money'],
  'strip': [r'^\*16[45]\*S\*', r'\*EN#$'],
  'templates': [
    {
      'id': 'momo_sent',
      'direction': 'debit',
      'pattern':
          r'{amount}\s*{currency} transferred to {merchant} \(.*?\) at '
          r'{date}\s*\.Fee:\s*{fee}\s*RWF\..*',
      'samples': [
        {
          'text': _sampleText,
          'expect': {
            'amount': amount,
            'merchant': 'JOHN DOE',
            'direction': 'debit',
            'date': '2026-11-18T09:41:15',
            'fee': 100,
            'currency': 'RWF',
            'ref': '',
          },
        },
      ],
      'negatives': negatives,
    },
  ],
};

Directory _tempDirectory() {
  final root = Directory.systemTemp.createTempSync('sms_pack_samples_');
  addTearDown(() {
    root.deleteSync(recursive: true);
  });
  return root;
}

Directory _writeRulePack(List<Map<String, Object?>> rules) {
  final root = _tempDirectory();
  File(p.join(root.path, 'rules.json')).writeAsStringSync(
    jsonEncode({
      'id': 'rw_rules',
      'country': 'RW',
      'senders': ['M-Money'],
      'rules': rules,
    }),
  );
  return root;
}

void main() {
  tearDown(() {
    SmsParser.registerPacks(const []);
    SmsParser.region = 'IN';
    SmsParser.currency = 'INR';
  });

  test('every pack sample in assets/packs parses to its expect values', () {
    final failures = packSampleFailures(Directory('assets/packs'));
    expect(failures, isEmpty, reason: failures.join('\n'));
  });

  test('no pack negative is flagged as a transaction', () {
    final packs = _loadPacks(Directory('assets/packs'));
    SmsParser.registerPacks(packs);

    final failures = <String>[];
    for (final pack in packs) {
      SmsParser.region = pack.country;
      for (final entry in pack.templates) {
        for (final (i, text) in entry.negatives.indexed) {
          if (SmsParser.looksLikeTransaction(text)) {
            failures.add(
              'pack "${pack.id}" template "${entry.template.id}" '
              'negative $i: $text',
            );
          }
        }
      }
    }
    expect(failures, isEmpty, reason: failures.join('\n'));
  });

  test('a broken sample fails with the pack, template and sample named', () {
    final root = _tempDirectory();
    File(p.join(root.path, 'rw', 'broken.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(
        jsonEncode(_rwPack(amount: 9999, negatives: [_sampleText])),
      );
    final keywords = File(p.join(root.path, 'rw', 'keywords.json'));
    keywords.writeAsStringSync('{"keywords": ["received"]}');

    final failures = packSampleFailures(root);
    expect(failures, hasLength(2));
    expect(
      failures.first,
      allOf(
        contains('pack "rw_broken" template "momo_sent" sample 0'),
        contains('amount expected 9999'),
        contains('got 2200.0'),
      ),
    );
    expect(failures[1], contains('negative 0'));
  });

  test('a correct sample passes', () {
    final root = _tempDirectory();
    File(p.join(root.path, 'rw', 'correct.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(_rwPack(amount: 2200)));

    expect(packSampleFailures(root), isEmpty);
  });

  test(
    'correct rule samples and a negative matching a different rule pass',
    () {
      const sent = '2200 RWF transferred to JOHN DOE';
      const received = 'Received 1500 RWF from JOHN DOE';
      final root = _writeRulePack([
        {
          'id': 'sent',
          'kind': 'transfer_out',
          'direction': 'debit',
          'when': ['transferred to'],
          'defaultMerchant': 'Mobile Money',
          'echo': true,
          'samples': [
            {
              'text': sent,
              'expect': {
                'amount': 2200,
                'currency': 'RWF',
                'kind': 'transfer_out',
                'echo': true,
              },
            },
            {
              'text': '20 USD transferred to JOHN DOE',
              'expect': {'currency': 'USD'},
            },
          ],
          'negatives': [received],
        },
        {
          'id': 'received',
          'direction': 'credit',
          'when': ['received'],
          'defaultMerchant': 'Mobile Money',
        },
      ]);

      expect(packSampleFailures(root), isEmpty);
      expect(SmsParser.parse(received)?.templateId, 'received');
    },
  );

  test('checks that ignore samples match and ignore negatives do not', () {
    const ignored = 'Promo notice: paid 2200 RWF to JOHN DOE';
    const other = 'Your one-time code is 123456';
    final root = _writeRulePack([
      {
        'id': 'promo',
        'kind': 'ignore',
        'when': ['promo notice'],
        'samples': [
          {'text': ignored, 'expect': {}},
          {'text': other},
        ],
        'negatives': [other, ignored],
      },
    ]);

    final failures = packSampleFailures(root);
    expect(failures, [
      'pack "rw_rules" rule "promo" sample 1: $other: expected ignored',
      'pack "rw_rules" rule "promo" negative 1: $ignored: unexpectedly ignored',
    ]);
  });

  test('a missing directory has no failures', () {
    final root = _tempDirectory();
    expect(packSampleFailures(Directory(p.join(root.path, 'missing'))), isEmpty);
  });
}
