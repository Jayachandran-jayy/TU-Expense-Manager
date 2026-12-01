import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CurrencyProfile.byCode', () {
    test('finds every starter currency', () {
      for (final code in [
        'INR', 'RWF', 'KES', 'UGX', 'TZS', 'NGN', 'ZAR', 'USD', 'EUR', 'GBP',
      ]) {
        expect(CurrencyProfile.byCode(code)?.code, code);
      }
    });

    test('is case-insensitive', () {
      expect(CurrencyProfile.byCode('rwf')?.code, 'RWF');
    });

    test('returns null for an unknown code', () {
      expect(CurrencyProfile.byCode('XYZ'), isNull);
      expect(CurrencyProfile.byCode(''), isNull);
    });
  });

  test('display decimals: RWF and UGX 0, INR 2', () {
    expect(CurrencyProfile.byCode('RWF')!.displayDecimals, 0);
    expect(CurrencyProfile.byCode('UGX')!.displayDecimals, 0);
    expect(CurrencyProfile.byCode('INR')!.displayDecimals, 2);
  });

  test('INR keeps today\'s symbol and locale', () {
    final inr = CurrencyProfile.byCode('INR')!;
    expect(inr.symbol, '₹');
    expect(inr.locale, 'en_IN');
    expect(inr.country, 'IN');
  });

  group('CurrencyProfile.bySpelling', () {
    test('every RWF spelling resolves to RWF, in any case', () {
      for (final s in ['RWF', 'Rwf', 'rwf', 'FRW', 'Frw', 'RF', 'rf']) {
        expect(CurrencyProfile.bySpelling(s)?.code, 'RWF', reason: s);
      }
    });

    test('INR spellings resolve to INR', () {
      for (final s in ['INR', 'Rs', 'Rs.', 'rs.', '₹']) {
        expect(CurrencyProfile.bySpelling(s)?.code, 'INR', reason: s);
      }
    });

    test('trims surrounding space and returns null for unknown text', () {
      expect(CurrencyProfile.bySpelling(' Frw ')?.code, 'RWF');
      expect(CurrencyProfile.bySpelling('Moo'), isNull);
    });
  });

  test('INR spelling pattern matches each spelling and prefers Rs.', () {
    final profile = CurrencyProfile.byCode('INR')!;
    final spellingPattern = profile.spellingPattern;
    final pattern = RegExp('^(?:$spellingPattern)\$');
    for (final spelling in ['INR', 'Rs', 'Rs.', '₹']) {
      expect(pattern.hasMatch(spelling), isTrue, reason: spelling);
    }
    final alternatives = spellingPattern.split('|');
    expect(alternatives, containsAllInOrder([r'Rs\.', 'Rs']));
  });

  test('all spellings pattern fully matches RWF and US\$', () {
    final pattern = RegExp('^(?:${CurrencyProfile.allSpellingsPattern})\$');
    for (final spelling in ['RWF', r'US$']) {
      expect(pattern.hasMatch(spelling), isTrue, reason: spelling);
    }
  });

  test('byCountry finds the profile for a region', () {
    expect(CurrencyProfile.byCountry('RW')?.code, 'RWF');
    expect(CurrencyProfile.byCountry('rw')?.code, 'RWF');
    expect(CurrencyProfile.byCountry('IN')?.code, 'INR');
    expect(CurrencyProfile.byCountry('ZZ'), isNull);
  });
}
