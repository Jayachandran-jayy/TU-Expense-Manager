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
  }
  return failures;
}

List<String> _sampleFailures(
  String label,
  String templateId,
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
  if (parsed.templateId != templateId) {
    failures.add('$label: matched template "${parsed.templateId}" instead');
  }
  for (final MapEntry(key: key, value: value) in sample.expect.entries) {
    final comparison = switch (key) {
      'amount' => (parsed.amount, (value as num).toDouble()),
      'fee' => (parsed.fee, (value as num?)?.toDouble()),
      'merchant' => (parsed.merchant, value),
      'ref' => (parsed.reference, value),
      'currency' => (parsed.currency, value),
      'direction' => (parsed.direction.name, value),
      'date' => (parsed.date, DateTime.parse(value as String)),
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

  test('a missing directory has no failures', () {
    final root = _tempDirectory();
    expect(packSampleFailures(Directory(p.join(root.path, 'missing'))), isEmpty);
  });
}
