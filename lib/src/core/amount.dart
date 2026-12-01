/// Reads money using the spellings of a single currency.
/// Rejecting unsupported separator formats lets an SMS template fall through
/// and avoids misreading amounts that use a decimal comma.
library;

import 'currency.dart';

final _amountPatterns = <String, RegExp>{};

/// Parses a number with optional currency spellings from [profile].
double? parseAmount(String raw, CurrencyProfile profile) {
  final pattern = _amountPatterns.putIfAbsent(profile.code, () {
    final currency = profile.spellingPattern;
    return RegExp(
      '^(?:$currency)?'
      r'\s*([\d,]+(?:\.\d{1,2})?)\s*'
      '(?:$currency)?'
      r'$',
    );
  });
  final amount = pattern.firstMatch(raw.trim())?.group(1);
  return amount == null ? null : double.tryParse(amount.replaceAll(',', ''));
}
