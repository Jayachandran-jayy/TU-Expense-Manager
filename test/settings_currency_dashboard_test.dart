@TestOn('vm')
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tu_expense_tracker/main.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';

import 'foreground_sms_test.dart' show FakeSmsSource;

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

  testWidgets(
    'changing currency in Settings updates the mobile dashboard total',
    (tester) async {
      final today = DateTime(2026, 11, 25);
      await withClock(Clock.fixed(today), () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'currency.code': 'INR',
        });
        final controller = CurrencyController.instance;
        final inr = CurrencyProfile.byCode('INR')!;
        await controller.setCurrency(inr);

        final appDatabase = AppDatabase.instance;
        // Keep SQLite work in the widget test's zone so pumps can drain it.
        final db = await databaseFactoryFfiNoIsolate.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: AppDatabase.schemaVersion,
            onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
            onCreate: appDatabase.onCreateForTesting,
          ),
        );
        addTearDown(() async {
          await controller.setCurrency(inr);
          appDatabase.setDatabaseForTesting(null);
          await db.close();
        });
        appDatabase.setDatabaseForTesting(db);
        await appDatabase.insertManualTransaction(
          amount: 1234.5,
          merchant: 'Market',
          date: today,
          categoryId: await appDatabase.uncategorizedId(),
        );

        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          TuExpenseTrackerApp(
            database: appDatabase,
            smsSource: FakeSmsSource(supported: false),
          ),
        );
        await tester.pumpAndSettle();

        void expectDashboardTotal(String amount) {
          final headline = find
              .ancestor(
                of: find.textContaining('· Total spent'),
                matching: find.byType(Column),
              )
              .first;
          // The total is a direct text child, while the Net value is nested.
          final headlineText = tester
              .widget<Column>(headline)
              .children
              .whereType<Text>()
              .map((text) => text.data);
          expect(headlineText, contains(amount));
        }

        Future<void> openTab(String label) async {
          await tester.tap(find.byTooltip(label));
          await tester.pumpAndSettle();
        }

        Future<void> pickCurrency(String search, String code) async {
          await openTab('Settings');
          await tester.tap(find.text('Currency'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextField, 'Search currencies'),
            search,
          );
          await tester.pumpAndSettle();
          // RWF appears as both the title and subtitle of the same option.
          await tester.tap(find.text(code).first);
          await tester.pumpAndSettle();
        }

        expectDashboardTotal('₹1,234.50');

        await pickCurrency('rw', 'RWF');
        final switchButton = find.widgetWithText(FilledButton, 'Switch');
        await tester.tap(switchButton);
        await tester.pumpAndSettle();
        await openTab('Dashboard');

        expectDashboardTotal('RWF 1,235');
        expect(find.textContaining('₹1,234.50'), findsNothing);

        await pickCurrency('in', 'INR');
        if (switchButton.evaluate().isNotEmpty) {
          await tester.tap(switchButton);
          await tester.pumpAndSettle();
        }
        await openTab('Dashboard');

        expectDashboardTotal('₹1,234.50');
      });
    },
  );
}
