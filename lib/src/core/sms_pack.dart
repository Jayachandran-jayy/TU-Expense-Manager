/// Loads and compiles country-specific SMS templates from JSON so new banks
/// can be added without changing Dart code.
library;

import 'dart:convert';

import 'currency.dart';
import 'parser.dart';

class SmsPack {
  const SmsPack._({
    required this.id,
    required this.country,
    required this.senders,
    required this.keywords,
    required this.keywordPatterns,
    required this.strip,
    required this.templates,
  });

  final String id;
  final String country;
  final List<String> senders;
  final List<String> keywords;
  final List<RegExp> keywordPatterns;
  final List<RegExp> strip;
  final List<PackTemplate> templates;

  static SmsPack parse(String source) {
    final Object? data;
    try {
      data = jsonDecode(source);
    } on FormatException catch (e) {
      throw FormatException('Invalid SMS pack JSON: ${e.message}');
    }
    if (data is! Map<String, Object?>) {
      throw const FormatException('SMS pack must be an object');
    }
    final id = data['id'];
    if (id is! String || id.trim().isEmpty) {
      throw const FormatException('SMS pack id must be a non-empty string');
    }
    final context = 'SMS pack "$id"';
    final country = data['country'];
    if (country is! String || CurrencyProfile.byCountry(country) == null) {
      throw FormatException('$context has an unknown country: $country');
    }
    final senders = _strings(data['senders'], '$context senders');
    final keywords = data.containsKey('keywords')
        ? _strings(data['keywords'], '$context keywords')
        : const <String>[];
    final strip = <RegExp>[];
    if (data.containsKey('strip')) {
      for (final pattern in _strings(data['strip'], '$context strip')) {
        try {
          strip.add(RegExp(pattern));
        } on FormatException catch (e) {
          throw FormatException(
            '$context has an invalid strip regex: ${e.message}',
          );
        }
      }
    }
    final templates = data['templates'];
    if (templates is! List || templates.isEmpty) {
      throw FormatException('$context templates must be a non-empty list');
    }
    return SmsPack._(
      id: id,
      country: country,
      senders: senders,
      keywords: keywords,
      keywordPatterns: [
        for (final keyword in keywords)
          if (keyword.trim().isNotEmpty)
            RegExp(
              '(?<![\\p{L}\\p{N}])${RegExp.escape(keyword)}(?![\\p{L}\\p{N}])',
              caseSensitive: false,
              unicode: true,
            ),
      ],
      strip: strip,
      templates: [
        for (final value in templates) _parseTemplate(value, context),
      ],
    );
  }

  static List<SmsPack> loadAll(Iterable<String> sources) {
    var debug = false;
    assert(debug = true);
    final packs = <SmsPack>[];
    for (final source in sources) {
      try {
        packs.add(parse(source));
      } on FormatException catch (e) {
        if (debug) rethrow;
        // ignore: avoid_print
        print('sms pack skipped: $e');
      }
    }
    return packs;
  }

  static List<String> _strings(Object? value, String field) {
    if (value is! List || value.any((item) => item is! String)) {
      throw FormatException('$field must be a list of strings');
    }
    return List<String>.from(value);
  }

  static final _placeholder = RegExp(r'\{([a-z][a-z0-9_]*)\}');
  static const _number = r'\d(?:[\d.,]*\d)?';

  static PackTemplate _parseTemplate(Object? data, String pack) {
    if (data is! Map<String, Object?>) {
      throw FormatException('$pack template must be an object');
    }
    final id = data['id'];
    if (id is! String || id.trim().isEmpty) {
      throw FormatException('$pack template id must be a non-empty string');
    }
    final context = '$pack template "$id"';
    final direction = switch (data['direction']) {
      'debit' => TxnDirection.debit,
      'credit' => TxnDirection.credit,
      _ => throw FormatException('$context direction must be debit or credit'),
    };
    final pattern = data['pattern'];
    if (pattern is! String) {
      throw FormatException('$context pattern must be a string');
    }
    final expanded = pattern.replaceAllMapped(_placeholder, (match) {
      final name = match.group(1)!;
      return switch (name) {
        'amount' || 'fee' || 'fee_extra' => '(?<$name>$_number)',
        'currency' =>
          '(?<currency>${CurrencyProfile.allSpellingsPattern})(?![A-Za-z])',
        'date' => SmsParser.datePattern,
        'merchant' || 'instrument' => '(?<$name>.+?)',
        'ref' => r'(?<ref>\w+)',
        _ => throw FormatException(
          '$context has an unknown placeholder: $name',
        ),
      };
    });
    if (!pattern.contains('{amount}') || !pattern.contains('{merchant}')) {
      throw FormatException(
        '$context pattern requires {amount} and {merchant}',
      );
    }
    final regex = RegExp(
      '^\\s*(?:$expanded)\\s*\$',
      caseSensitive: false,
      dotAll: true,
    );

    final samples = <({String text, Map<String, Object?> expect})>[];
    final rawSamples = data.containsKey('samples') ? data['samples'] : const [];
    if (rawSamples is! List) {
      throw FormatException('$context samples must be a list');
    }
    for (final sample in rawSamples) {
      if (sample is! Map<String, Object?>) {
        throw FormatException('$context sample must be an object');
      }
      final text = sample['text'];
      if (text is! String) {
        throw FormatException('$context sample text must be a string');
      }
      final expect = sample.containsKey('expect')
          ? sample['expect']
          : const <String, Object?>{};
      if (expect is! Map<String, Object?>) {
        throw FormatException('$context sample expect must be an object');
      }
      samples.add((text: text, expect: expect));
    }
    return PackTemplate._(
      template: SmsTemplate(id: id, direction: direction, pattern: regex),
      samples: samples,
      negatives: data.containsKey('negatives')
          ? _strings(data['negatives'], '$context negatives')
          : const [],
    );
  }
}

class PackTemplate {
  const PackTemplate._({
    required this.template,
    required this.samples,
    required this.negatives,
  });

  final SmsTemplate template;
  final List<({String text, Map<String, Object?> expect})> samples;
  final List<String> negatives;
}
