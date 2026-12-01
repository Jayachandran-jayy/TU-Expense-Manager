/// Loads and compiles country-specific SMS rules and templates so new banks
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
    required this.paymentType,
    required this.templates,
    required this.rules,
  });

  final String id;
  final String country;
  final List<String> senders;
  final List<String> keywords;
  final List<RegExp> keywordPatterns;
  final List<RegExp> strip;
  final String? paymentType;
  final List<PackTemplate> templates;
  final List<PackRule> rules;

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
    final String? paymentType;
    if (data.containsKey('paymentType')) {
      final value = data['paymentType'];
      if (value is! String || value.trim().isEmpty) {
        throw FormatException('$context paymentType must be a non-empty string');
      }
      paymentType = value;
    } else {
      paymentType = null;
    }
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
    final templates = data.containsKey('templates')
        ? data['templates']
        : const [];
    final rules = data.containsKey('rules') ? data['rules'] : const [];
    if (templates is! List) {
      throw FormatException('$context templates must be a list');
    }
    if (rules is! List) {
      throw FormatException('$context rules must be a list');
    }
    if (templates.isEmpty && rules.isEmpty) {
      throw FormatException('$context requires non-empty templates or rules');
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
      paymentType: paymentType,
      templates: [
        for (final value in templates) _parseTemplate(value, context),
      ],
      rules: [
        for (final value in rules) _parseRule(value, context, paymentType),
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
  static final _merchantPlaceholder = RegExp(
    r'\{([a-z_][a-z0-9_]*)\}',
    caseSensitive: false,
  );
  static final _whitespace = RegExp(r'\s+');
  static const numberPattern = r'\d(?:[\d.,]*\d)?';

  static TxnDirection _parseDirection(Object? value, String context) =>
      switch (value) {
        'debit' => TxnDirection.debit,
        'credit' => TxnDirection.credit,
        _ => throw FormatException(
          '$context direction must be debit or credit',
        ),
      };

  static PackRule _parseRule(Object? data, String pack, String? paymentType) {
    if (data is! Map<String, Object?>) {
      throw FormatException('$pack rule must be an object');
    }
    final id = data['id'];
    if (id is! String || id.trim().isEmpty) {
      throw FormatException('$pack rule "$id" id must be a non-empty string');
    }
    final context = '$pack rule "$id"';
    final kindId = data.containsKey('kind') ? data['kind'] : 'expense';
    final ignore = kindId == 'ignore';
    final kind = switch (kindId) {
      'expense' || 'ignore' => TxnKind.expense,
      'transfer_out' => TxnKind.transferOut,
      'transfer_in' => TxnKind.transferIn,
      _ => throw FormatException(
        '$context kind must be expense, transfer_out, transfer_in or ignore',
      ),
    };
    final direction = ignore && !data.containsKey('direction')
        ? null
        : _parseDirection(data['direction'], context);
    final when = _strings(data['when'], '$context when');
    if (when.isEmpty || when.any((phrase) => phrase.trim().isEmpty)) {
      throw FormatException('$context when must contain non-empty strings');
    }
    final merchants = _optionalStrings(data, 'merchant', context);
    final defaultMerchant = data['defaultMerchant'];
    if (data.containsKey('defaultMerchant') && defaultMerchant is! String) {
      throw FormatException('$context defaultMerchant must be a string');
    }
    if (!ignore && merchants.isEmpty && defaultMerchant == null) {
      throw FormatException('$context merchant or defaultMerchant is required');
    }
    final echo = data.containsKey('echo') ? data['echo'] : false;
    if (echo is! bool) {
      throw FormatException('$context echo must be a bool');
    }
    return PackRule._(
      id: id,
      direction: direction,
      kind: kind,
      ignore: ignore,
      paymentType: paymentType,
      when: when,
      unless: _optionalStrings(data, 'unless', context),
      merchantPatterns: [
        for (final merchant in merchants) _compileMerchant(merchant, context),
      ],
      defaultMerchant: defaultMerchant as String?,
      echo: echo,
      samples: _parseSamples(data, context),
      negatives: _optionalStrings(data, 'negatives', context),
    );
  }

  static RegExp _compileMerchant(String pattern, String context) {
    final placeholders = _merchantPlaceholder.allMatches(pattern).toList();
    if (placeholders.length != 1 ||
        placeholders.single.group(1) != 'merchant') {
      throw FormatException(
        '$context merchant pattern requires exactly one {merchant} and no other placeholder',
      );
    }
    final placeholder = placeholders.single;
    final prefix = _merchantLiteral(pattern.substring(0, placeholder.start));
    final suffix = _merchantLiteral(pattern.substring(placeholder.end));
    final capture = suffix.isEmpty
        ? r'(?<merchant>[^\n]+)'
        : r'(?<merchant>.+?)';
    return RegExp('$prefix$capture$suffix', caseSensitive: false);
  }

  static String _merchantLiteral(String literal) =>
      literal.split(_whitespace).map(RegExp.escape).join(r'\s+');

  static List<String> _optionalStrings(
    Map<String, Object?> data,
    String field,
    String context,
  ) => data.containsKey(field)
      ? _strings(data[field], '$context $field')
      : const [];

  static PackTemplate _parseTemplate(Object? data, String pack) {
    if (data is! Map<String, Object?>) {
      throw FormatException('$pack template must be an object');
    }
    final id = data['id'];
    if (id is! String || id.trim().isEmpty) {
      throw FormatException('$pack template id must be a non-empty string');
    }
    final context = '$pack template "$id"';
    final direction = _parseDirection(data['direction'], context);
    final pattern = data['pattern'];
    if (pattern is! String) {
      throw FormatException('$context pattern must be a string');
    }
    final expanded = pattern.replaceAllMapped(_placeholder, (match) {
      final name = match.group(1)!;
      return switch (name) {
        'amount' || 'fee' || 'fee_extra' => '(?<$name>$numberPattern)',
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

    return PackTemplate._(
      template: SmsTemplate(id: id, direction: direction, pattern: regex),
      samples: _parseSamples(data, context),
      negatives: _optionalStrings(data, 'negatives', context),
    );
  }

  static List<({String text, Map<String, Object?> expect})> _parseSamples(
    Map<String, Object?> data,
    String context,
  ) {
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
    return samples;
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

class PackRule {
  const PackRule._({
    required this.id,
    required this.direction,
    required this.kind,
    required this.ignore,
    required this.paymentType,
    required this.when,
    required this.unless,
    required this.merchantPatterns,
    required this.defaultMerchant,
    required this.echo,
    required this.samples,
    required this.negatives,
  });

  final String id;
  final TxnDirection? direction;
  final TxnKind kind;
  final bool ignore;
  final String? paymentType;
  final List<String> when;
  final List<String> unless;
  final List<RegExp> merchantPatterns;
  final String? defaultMerchant;
  final bool echo;
  final List<({String text, Map<String, Object?> expect})> samples;
  final List<String> negatives;

  bool appliesTo(String body) {
    final lowerBody = body.toLowerCase();
    return when.every((phrase) => lowerBody.contains(phrase.toLowerCase())) &&
        !unless.any((phrase) => lowerBody.contains(phrase.toLowerCase()));
  }
}
