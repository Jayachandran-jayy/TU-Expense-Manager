@TestOn('vm')
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tu_expense_tracker/src/core/backup_data.dart';
import 'package:tu_expense_tracker/src/core/currency.dart';
import 'package:tu_expense_tracker/src/mobile/database.dart';
import 'package:tu_expense_tracker/src/ui_shared/currency_controller.dart';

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
  final rwf = CurrencyProfile.byCode('RWF')!;
  late Database db;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: AppDatabase.schemaVersion,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: appDatabase.onCreateForTesting,
      ),
    );
    appDatabase.setDatabaseForTesting(db);
  });

  tearDown(() async {
    await controller.setCurrency(inr);
    appDatabase.setDatabaseForTesting(null);
    await db.close();
  });

  test('export includes the current display currency', () async {
    await controller.setCurrency(rwf);

    final BackupData backup = await appDatabase.exportAll();

    expect(backup.meta['currency'], 'RWF');
  });

  test('restore adopts the currency in the backup', () async {
    await controller.setCurrency(inr);
    final BackupData backup = await appDatabase.exportAll();
    backup.meta['currency'] = 'RWF';

    await appDatabase.replaceAll(backup);

    expect(controller.profile.code, 'RWF');
  });

  test('restore of a legacy backup keeps the current currency', () async {
    await controller.setCurrency(rwf);
    final BackupData backup = await appDatabase.exportAll();
    backup.meta.remove('currency');

    await appDatabase.replaceAll(backup);

    expect(controller.profile.code, 'RWF');
  });
}
