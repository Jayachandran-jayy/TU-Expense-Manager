import 'package:tu_expense_tracker/src/core/amount.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final rwf = CurrencyProfile.byCode('RWF')!;
  final inr = CurrencyProfile.byCode('INR')!;

  group('parseAmount reads', () {
    final cases = <(String, CurrencyProfile, double)>[
      // Rwanda shapes from the #19 samples.
      ('70000', rwf, 70000),
      ('2,200', rwf, 2200),
      ('50,000', rwf, 50000),
      ('5,000', rwf, 5000),
      ('200000.00', rwf, 200000),
      ('205000.00', rwf, 205000),
      ('5000.75', rwf, 5000.75),
      ('100RWF', rwf, 100),
      ('RWF 200.00', rwf, 200),
      ('0 RWF', rwf, 0),
      ('  0  RWF ', rwf, 0),
      ('20 Rwf', rwf, 20),
      // Indian shapes, unchanged from the old `_amt` behaviour.
      ('1,234.56', inr, 1234.56),
      ('3,99,614.00', inr, 399614),
      ('Rs.122.02', inr, 122.02),
      ('Rs. 500.00', inr, 500),
      ('Rs 356', inr, 356),
      ('INR1,470.08', inr, 1470.08),
      ('₹53', inr, 53),
      ('1117', inr, 1117),
      ('500.5', inr, 500.5),
    ];
    for (final (raw, profile, expected) in cases) {
      test('"$raw" as ${profile.code} -> $expected', () {
        expect(parseAmount(raw, profile), expected);
      });
    }
  });

  group('parseAmount returns null for', () {
    final cases = <(String, CurrencyProfile)>[
      // Decimal comma: null, never 1.23.
      ('1.234,56', rwf),
      ('1.234,56', inr),
      // Separators no starter profile uses.
      ('1 234', rwf),
      ("1'234.50", rwf),
      // More than two decimals is ambiguous.
      ('1.234', inr),
      // Another currency's spelling.
      ('USD 20.00', rwf),
      ('RWF 200', inr),
      // Junk.
      ('', rwf),
      ('   ', rwf),
      ('RWF', rwf),
      (',', rwf),
      ('abc', rwf),
      ('12abc', rwf),
      ('-500', rwf),
      ('1.2.3', rwf),
      ('.50', rwf),
      ('xx,xxx.yy', inr),
    ];
    for (final (raw, profile) in cases) {
      test('"$raw" as ${profile.code}', () {
        expect(parseAmount(raw, profile), isNull);
      });
    }
  });
}
