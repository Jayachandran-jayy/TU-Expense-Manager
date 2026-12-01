@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tu_expense_tracker/src/core/constants.dart';
import 'package:tu_expense_tracker/src/core/ledger.dart';
import 'package:tu_expense_tracker/src/core/models.dart';
import 'package:tu_expense_tracker/src/core/parser.dart';
import 'package:tu_expense_tracker/src/mobile/database.dart';

final DateTime _t0 = DateTime(2026, 11, 6, 8, 23);

ParsedSms _sms({
  double amount = 5000,
  String merchant = 'JOHN DOE',
  DateTime? date,
  TxnDirection direction = TxnDirection.debit,
  String reference = '',
  double? fee,
  TxnKind kind = TxnKind.expense,
  bool echo = false,
}) =>
    ParsedSms(
      amount: amount,
      paymentType: 'Unknown',
      merchant: merchant,
      date: date ?? _t0,
      direction: direction,
      reference: reference,
      fee: fee,
      kind: kind,
      echo: echo,
    );

void main() {
  sqfliteFfiInit();
  final AppDatabase db = AppDatabase.instance;
  Database? testDb;

  setUp(() async {
    testDb = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: AppDatabase.schemaVersion,
        onConfigure: (Database d) => d.execute('PRAGMA foreign_keys = ON'),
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

  group('echo alerts', () {
    test('an echo after its primary alert is skipped, with no tombstone',
        () async {
      expect(await db.insertParsed(_sms(reference: '30000000001')),
          greaterThan(0));
      final int echoId = await db.insertParsed(_sms(
        merchant: 'MoMo',
        date: _t0.add(const Duration(minutes: 4)),
        echo: true,
      ));

      expect(echoId, 0);
      expect(await db.transactions(), hasLength(1));
      expect(await db.deletedTransactions(), isEmpty);
    });

    test('an echo before its primary alert leaves one row', () async {
      expect(
        await db.insertParsed(_sms(
          merchant: 'MoMo',
          date: _t0.subtract(const Duration(minutes: 3)),
          echo: true,
        )),
        greaterThan(0),
      );
      expect(await db.insertParsed(_sms(reference: '30000000001')), 0);

      expect(await db.transactions(), hasLength(1));
      expect(await db.deletedTransactions(), isEmpty);
    });

    test('an echo with no primary alert is recorded once', () async {
      final ParsedSms echo = _sms(merchant: 'MoMo', echo: true);
      expect(await db.insertParsed(echo), greaterThan(0));
      expect(await db.insertParsed(echo), 0);
      expect(await db.transactions(), hasLength(1));
    });

    test('an echo outside the window or in the other direction is recorded',
        () async {
      await db.insertParsed(_sms(reference: '30000000001'));
      expect(
        await db.insertParsed(_sms(
          merchant: 'MoMo',
          date: _t0.add(const Duration(minutes: 11)),
          echo: true,
        )),
        greaterThan(0),
      );
      expect(
        await db.insertParsed(_sms(
          merchant: 'MoMo',
          direction: TxnDirection.credit,
          echo: true,
        )),
        greaterThan(0),
      );
      expect(await db.transactions(), hasLength(3));
    });

    test('two echoes of the same amount on different days are both kept',
        () async {
      await db.insertParsed(_sms(merchant: 'MoMo', echo: true));
      expect(
        await db.insertParsed(_sms(
          merchant: 'MoMo',
          date: _t0.add(const Duration(days: 1)),
          echo: true,
        )),
        greaterThan(0),
      );
      expect(await db.transactions(), hasLength(2));
    });

    test('a primary alert is not swallowed by a non-echo row', () async {
      await db.insertParsed(_sms(reference: '30000000001'));
      expect(
        await db.insertParsed(_sms(
          merchant: 'JANE DOE',
          date: _t0.add(const Duration(minutes: 2)),
          reference: '30000000002',
        )),
        greaterThan(0),
      );
      expect(await db.transactions(), hasLength(2));
    });

    test('a deleted echo stays deleted on a rescan', () async {
      final ParsedSms echo = _sms(merchant: 'MoMo', echo: true);
      await db.insertParsed(echo);
      await db.deleteTransactions(await db.transactions());
      expect(await db.insertParsed(echo), 0);
    });
  });

  group('transfers', () {
    Future<void> seed() async {
      await db.insertParsed(_sms(merchant: 'Shop', amount: 1000));
      await db.insertParsed(_sms(
        merchant: 'Employer',
        amount: 3000,
        direction: TxnDirection.credit,
      ));
      await db.insertParsed(_sms(
        merchant: 'JOHN DOE',
        amount: 20000,
        reference: '30000000003',
        kind: TxnKind.transferOut,
        fee: 250,
      ));
      await db.insertParsed(_sms(
        merchant: 'EQUITY',
        amount: 20000,
        direction: TxnDirection.credit,
        date: _t0.add(const Duration(minutes: 5)),
        reference: '30000000004',
        kind: TxnKind.transferIn,
      ));
    }

    test('transfer rows are filed in Transfers and still listed', () async {
      await seed();
      final List<ExpenseTxn> rows = await db.transactions();
      expect(rows, hasLength(5));
      final List<ExpenseTxn> transfers = rows
          .where((ExpenseTxn t) => t.categoryName == kTransfersCategory)
          .toList();
      expect(transfers, hasLength(2));
      expect(
        rows.where((ExpenseTxn t) => t.categoryName == 'Fees').single.amount,
        250,
      );
    });

    test('Transfers is not a default category', () async {
      final List<ExpenseCategory> cats = await db.categories();
      expect(cats.map((ExpenseCategory c) => c.name),
          isNot(contains(kTransfersCategory)));
    });

    test('Transfers cannot be deleted', () async {
      await seed();
      final ExpenseCategory transfers = (await db.categories())
          .firstWhere((ExpenseCategory c) => c.name == kTransfersCategory);
      final int fallback = await db.uncategorizedId();
      await expectLater(
        db.deleteCategory(category: transfers, moveToId: fallback),
        throwsArgumentError,
      );
    });

    test('ledger totals skip transfers but count the transfer fee', () async {
      await seed();
      final List<ExpenseTxn> rows = await db.transactions();
      final List<LedgerEntry> entries = applyFilters(rows);
      expect(entries, hasLength(5));

      final ({double spent, double received, int count}) totals =
          periodTotals(entries);
      expect(totals.spent, 1250);
      expect(totals.received, 3000);

      final Map<String, double> byCategory = <String, double>{
        for (final MapEntry<CategoryIdentity, double> e
            in spendByCategory(entries).entries)
          e.key.name: e.value,
      };
      expect(byCategory, isNot(contains(kTransfersCategory)));
      expect(byCategory['Fees'], 250);

      final Map<YearMonth, Map<CategoryIdentity, double>> perMonth =
          spendByCategoryPerMonth(entries);
      expect(
        perMonth.values.single.keys.map((CategoryIdentity c) => c.name),
        isNot(contains(kTransfersCategory)),
      );
      expect(spendByDayPerMonth(entries).values.single[_t0.day], 1250);
    });

    test('budgets skip transfers', () async {
      await seed();
      final BudgetReport report = deriveBudgetReport(
        transactions: await db.transactions(),
        categories: await db.categories(),
        targetMonth: YearMonth.fromDate(_t0),
      );
      expect(
        report.unbudgeted.map((UnbudgetedCategorySummary s) => s.category.name),
        isNot(contains(kTransfersCategory)),
      );
      final double spent = report.unbudgeted.fold<double>(
          0, (double s, UnbudgetedCategorySummary u) => s + u.currentSpent);
      expect(spent, 1250);
    });

    test('merchant totals skip transfers', () async {
      await seed();
      final Map<String, double> spent = <String, double>{
        for (final MerchantSummary m in await db.merchants())
          m.merchant: m.totalSpent,
      };
      // JOHN DOE has the 20000 transfer and its 250 fee row.
      expect(spent['JOHN DOE'], 250);
      expect(spent['Shop'], 1000);
    });
  });
}
