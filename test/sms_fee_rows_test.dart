@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/core/sms_pack.dart';
import 'package:tu_expense_tracker/src/mobile/database.dart';

ParsedSms _sms({
  double? fee = 100,
  String reference = 'A1',
  String merchant = 'John Doe',
  DateTime? date,
  TxnDirection direction = TxnDirection.debit,
}) => ParsedSms(
  amount: 2200,
  paymentType: 'Equity Bank',
  merchant: merchant,
  date: date ?? DateTime(2026, 11, 6, 8, 23),
  direction: direction,
  reference: reference,
  fee: fee,
);

void main() {
  sqfliteFfiInit();

  group('AppDatabase SMS fee rows', () {
    final db = AppDatabase.instance;
    Database? testDb;

    setUp(() async {
      testDb = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: AppDatabase.schemaVersion,
          onConfigure: (d) => d.execute('PRAGMA foreign_keys = ON'),
          onCreate: db.onCreateForTesting,
        ),
      );
      db.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      db.setDatabaseForTesting(null);
      await testDb?.close();
      testDb = null;
    });

    test('inserts a separate debit in Fees with the parent details', () async {
      final sms = _sms(direction: TxnDirection.credit);
      final parentId = await db.insertParsed(sms);
      expect(parentId, greaterThan(0));

      final rows = await db.transactions();
      expect(rows, hasLength(2));
      final parent = rows.singleWhere((row) => row.reference == 'A1');
      final fee = rows.singleWhere((row) => row.id != parent.id);
      expect(parent.id, parentId);
      expect(fee.amount, 100);
      expect(fee.reference, 'A1:fee');
      expect(fee.direction, TxnDirection.debit);
      expect(fee.merchant, parent.merchant);
      expect(fee.date, parent.date);
      expect(fee.categoryName, 'Fees');
    });

    test('rescanning leaves one parent and one fee row', () async {
      final sms = _sms();
      await db.insertParsed(sms);

      expect(await db.insertParsed(sms), 0);
      final rows = await db.transactions();
      expect(
        rows.map((row) => row.reference),
        unorderedEquals(['A1', 'A1:fee']),
      );
    });

    test('uses :fee as the reference when the parent has none', () async {
      await db.insertParsed(_sms(reference: ''));

      final rows = await db.transactions();
      expect(rows.map((row) => row.reference), unorderedEquals(['', ':fee']));
    });

    for (final fee in <double?>[0, null]) {
      test('fee $fee creates only the parent and no Fees category', () async {
        final parentId = await db.insertParsed(_sms(fee: fee));

        final rows = await db.transactions();
        expect(rows.map((row) => row.id), [parentId]);
        expect(
          (await db.categories()).map((c) => c.name),
          isNot(contains('Fees')),
        );
      });
    }

    test('rescanning does not recreate a deleted fee row', () async {
      final sms = _sms();
      final parentId = await db.insertParsed(sms);
      final rows = await db.transactions();
      expect(rows, hasLength(2));
      await db.deleteTransaction(
        rows.singleWhere((row) => row.reference == 'A1:fee'),
      );

      await db.insertParsed(sms);

      expect((await db.transactions()).map((row) => row.id), [parentId]);
    });

    test('different messages without references each get a fee row', () async {
      final first = _sms(reference: '');
      final second = _sms(
        reference: '',
        merchant: 'Jane Doe',
        date: DateTime(2026, 11, 6, 9, 45),
      );
      await db.insertParsed(first);
      await db.insertParsed(second);

      final rows = await db.transactions();
      expect(rows, hasLength(4));
      final fees = rows.where((row) => row.reference == ':fee');
      expect(
        fees.map((row) => (row.amount, row.merchant, row.date)),
        unorderedEquals([
          (100, first.merchant, first.date),
          (100, second.merchant, second.date),
        ]),
      );
    });
  });

  group('SMS pack fee parsing', () {
    tearDown(() {
      SmsParser.registerPacks(const []);
      SmsParser.region = 'IN';
      SmsParser.currency = 'INR';
    });

    test('Equity sent sample sums transaction and SMS alert charges', () {
      final pack = SmsPack.parse(
        File('assets/packs/rw/equity.json').readAsStringSync(),
      );
      SmsParser.region = pack.country;
      SmsParser.currency = CurrencyProfile.byCountry(pack.country)!.code;
      SmsParser.registerPacks([pack]);
      final sample = pack.templates
          .singleWhere((entry) => entry.template.id == 'equity_sent')
          .samples
          .single;

      final parsed = SmsParser.parse(sample.text);
      expect(parsed?.templateId, 'equity_sent');
      expect(parsed?.fee, 204);
    });
  });
}
