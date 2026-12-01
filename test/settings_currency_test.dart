@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/mobile/database.dart';
import 'package:tu_expense_tracker/src/mobile/screens/settings_screen.dart';
import 'package:tu_expense_tracker/src/ui_shared/currency_controller.dart';
import 'package:tu_expense_tracker/src/ui_shared/formats.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  PackageInfo.setMockInitialValues(
    appName: 'TU Expense Tracker',
    packageName: 'com.tu.expense.manager',
    version: '1.0.0',
    buildNumber: '1',
    buildSignature: '',
  );

  final appDatabase = AppDatabase.instance;
  final controller = CurrencyController.instance;
  final inr = CurrencyProfile.byCode('INR')!;
  late Database db;

  Future<void> seedDatabase() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // Open and query SQLite in the widget test's zone so pumps drain its work.
    db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: AppDatabase.schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: appDatabase.onCreateForTesting,
      ),
    );
    appDatabase.setDatabaseForTesting(db);
    final categories = await appDatabase.categories();
    await appDatabase.insertManualTransaction(
      amount: 1234.5,
      merchant: 'Market',
      date: DateTime(2026, 11, 30),
      categoryId: categories.first.id,
    );
  }

  tearDown(() async {
    await controller.setCurrency(inr);
    appDatabase.setDatabaseForTesting(null);
    await db.close();
  });

  Future<void> openRwfConfirmation(WidgetTester tester, String search) async {
    await seedDatabase();
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SettingsScreen())),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Currency'));
    await tester.pumpAndSettle();
    final Finder searchField = find.widgetWithText(
      TextField,
      'Search currencies',
    );
    await tester.enterText(searchField, search);
    await tester.pumpAndSettle();
    expect(find.text('INR'), findsNothing);
    await tester.tap(find.text('RWF').first);
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Your 1 transactions and budgets will be shown in RWF. '
        'Amounts are not converted.',
      ),
      findsOneWidget,
    );
  }

  testWidgets('switching to RWF updates the currency and money format', (
    WidgetTester tester,
  ) async {
    await openRwfConfirmation(tester, 'rw');
    await tester.tap(find.text('Switch'));
    await tester.pumpAndSettle();

    expect(controller.profile.code, 'RWF');
    expect(appMoneyFormat().format(1234.5), 'RWF 1,235');
    expect(find.text('RWF (RWF)'), findsOneWidget);
  });

  testWidgets('cancelling the currency switch keeps INR', (
    WidgetTester tester,
  ) async {
    await openRwfConfirmation(tester, 'rWf');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(controller.profile.code, 'INR');
    expect(find.text('INR (₹)'), findsOneWidget);
  });
}
