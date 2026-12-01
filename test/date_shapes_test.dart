import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';

/// Rwanda date shapes (#11). Zoned stamps are compared as UTC instants so the
/// tests hold on any machine time zone.
void main() {
  group('SmsParser.parseDate', () {
    test('reads yyyy-MM-dd HH:mm:ss as local time', () {
      final s = SmsParser.parseDate('2026-11-18 09:41:15')!;
      expect(s.date, DateTime(2026, 11, 18, 9, 41, 15));
      expect(s.hasTime, isTrue);
    });

    test('reads ISO with fractional seconds and an offset, as local time', () {
      final s = SmsParser.parseDate('2026-11-10T13:09:50.927+02:00')!;
      expect(s.date.isUtc, isFalse);
      expect(s.date.toUtc(), DateTime.utc(2026, 11, 10, 11, 9, 50));
      expect(s.hasTime, isTrue);
    });

    test('reads a CAT zone name as +02:00, as local time', () {
      final s = SmsParser.parseDate('06 Nov 2026 at 08:23 CAT')!;
      expect(s.date.isUtc, isFalse);
      expect(s.date.toUtc(), DateTime.utc(2026, 11, 6, 6, 23));
      expect(s.hasTime, isTrue);
    });

    for (final stamp in ['2026-08-13 07:19', '13-08-2026 07:19']) {
      test('reads $stamp with CAT attached to the time', () {
        final compact = SmsParser.parseDate('${stamp}CAT');
        final spaced = SmsParser.parseDate('$stamp CAT')!;
        expect(compact, isNotNull);
        expect(compact!.date, spaced.date);
      });
    }

    test('reads a bare day-month-year with no time', () {
      final s = SmsParser.parseDate('06 Nov 2026')!;
      expect(s.date, DateTime(2026, 11, 6));
      expect(s.hasTime, isFalse);
    });

    test('rejects junk', () {
      expect(SmsParser.parseDate('not a date'), isNull);
    });
  });

  group('date shapes inside a message', () {
    DateTime? found(String body) => SmsParser.extractDateOnly(body);

    test('MoMo ISO with offset is captured whole', () {
      final d = found('SUCCESSFUL at 2026-11-10T13:09:50.927+02:00.Fee:20 RWF.')!;
      expect(d.toUtc(), DateTime.utc(2026, 11, 10, 11, 9, 50));
    });

    test('Equity CAT time is captured whole', () {
      final d = found('Ref. A00000000000 on 06 Nov 2026 at 08:23 CAT. Balance: RWF 5000.75')!;
      expect(d.toUtc(), DateTime.utc(2026, 11, 6, 6, 23));
    });

    test('MoMo plain stamp before " .Fee"', () {
      expect(found('to JOHN DOE (2507XXXXXXXX) at 2026-11-18 09:41:15 .Fee: 100RWF.'),
          DateTime(2026, 11, 18, 9, 41, 15));
    });
  });
}
