// VM only: pull-to-refresh drives the mobile SMS catch-up and sqflite.
@TestOn('vm')
library;

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:tu_expense_tracker/main.dart';

const String _parseable =
    'Sent Rs.250.00 from HDFC Bank A/C **1234 to STARBUCKS on 21-08-26. UPI Ref 9876543210.';
const String _parseable2 =
    'Spent Rs.122.02 On HDFC Bank Card 6824 At SWIGGY On 2026-08-21:07:19:26.';

class _FakeDb implements AppDatabase {
  _FakeDb({this.version = kSmsEngineVersion});

  int? version;
  DateTime? watermark = DateTime(2026, 8, 1);
  final List<UnaddedSms> unadded = <UnaddedSms>[];
  final List<ExpenseTxn> txns = <ExpenseTxn>[];
  int unaddedReads = 0;
  int _nextId = 1;

  @override
  Future<List<UnaddedSms>> unaddedSms() async {
    unaddedReads++;
    return List<UnaddedSms>.from(unadded);
  }

  @override
  Future<void> addUnaddedSms(String body, DateTime receivedAt) async {}

  @override
  Future<void> deleteUnaddedSms(int id) async =>
      unadded.removeWhere((UnaddedSms m) => m.id == id);

  @override
  Future<List<ExpenseTxn>> transactions() async => List<ExpenseTxn>.from(txns);

  @override
  Future<List<ExpenseCategory>> categories() async =>
      const <ExpenseCategory>[ExpenseCategory(id: 1, name: 'Uncategorized')];

  @override
  Future<DateTime?> lastScannedSmsDate() async => watermark;

  @override
  Future<void> setLastScannedSmsDate(DateTime date) async => watermark = date;

  @override
  Future<int?> smsEngineVersion() async => version;

  @override
  Future<void> setSmsEngineVersion(int value) async => version = value;

  @override
  Future<int> insertParsed(ParsedSms sms) async {
    if (txns.any((ExpenseTxn t) => t.reference == sms.reference && t.amount == sms.amount)) {
      return 0;
    }
    final id = _nextId++;
    txns.add(ExpenseTxn(
      id: id,
      amount: sms.amount,
      paymentType: sms.paymentType,
      merchant: sms.merchant,
      date: sms.date,
      categoryId: 1,
      categoryName: 'Uncategorized',
      direction: sms.direction,
      reference: sms.reference,
      note: '',
    ));
    return id;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSms extends SmsSource {
  _FakeSms({this.granted = true});

  final bool granted;
  final List<InboxSms> inbox = <InboxSms>[];
  final List<DateTime?> reads = <DateTime?>[];
  int permissionRequests = 0;

  /// When set, readInbox waits on it, so a refresh can be held in flight.
  Completer<void>? gate;

  @override
  bool get isSupported => true;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    return granted;
  }

  @override
  Future<bool> hasPermission() async => granted;

  @override
  void listen(void Function(InboxSms sms) onMessage) {}

  @override
  Future<List<InboxSms>> readInbox({DateTime? since}) async {
    reads.add(since);
    await gate?.future;
    return inbox
        .where((InboxSms m) => since == null || m.receivedAt!.isAfter(since))
        .toList();
  }
}

Future<void> _boot(WidgetTester tester, _FakeDb db, _FakeSms sms) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() => tester.view.resetPhysicalSize());
  await tester.pumpWidget(TuExpenseTrackerApp(database: db, smsSource: sms));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

/// Pulls the dashboard's list and lets the background refresh run.
Future<void> _pull(WidgetTester tester) async {
  unawaited(tester
      .state<RefreshIndicatorState>(find.byType(RefreshIndicator).first)
      .show());
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('refresh reads new SMS and adds Unadded SMS that now parse',
      (WidgetTester tester) async => withClock(Clock.fixed(DateTime(2026, 8, 25)), () async {
    final db = _FakeDb();
    final sms = _FakeSms();
    await _boot(tester, db, sms);
    final readsBefore = sms.reads.length;

    sms.inbox.add(InboxSms(_parseable2, DateTime(2026, 8, 21, 7, 19, 26)));
    db.unadded.add(UnaddedSms(
        id: 7, body: _parseable, receivedAt: DateTime(2026, 8, 21, 10), isRead: false));

    await _pull(tester);

    expect(sms.reads.skip(readsBefore), <DateTime?>[DateTime(2026, 8, 1)]);
    expect(db.txns.map((ExpenseTxn t) => t.merchant), containsAll(<String>['SWIGGY', 'STARBUCKS']));
    expect(db.unadded, isEmpty);
    expect(find.text('Added 2 transaction(s) from SMS'), findsOneWidget);
  }));

  testWidgets('a second pull while one runs does nothing',
      (WidgetTester tester) async => withClock(Clock.fixed(DateTime(2026, 8, 25)), () async {
    final db = _FakeDb();
    final sms = _FakeSms();
    await _boot(tester, db, sms);
    final readsBefore = sms.reads.length;

    sms.gate = Completer<void>();
    await _pull(tester);
    await _pull(tester);
    expect(sms.reads.length - readsBefore, 1);

    sms.gate!.complete();
    await tester.pump(const Duration(seconds: 1));
    await _pull(tester);
    expect(sms.reads.length - readsBefore, 2);
  }));

  testWidgets('engine version change runs one full scan, then stores the version',
      (WidgetTester tester) async => withClock(Clock.fixed(DateTime(2026, 8, 25)), () async {
    final db = _FakeDb(version: null);
    final sms = _FakeSms();
    await _boot(tester, db, sms);
    final readsBefore = sms.reads.length;

    await _pull(tester);
    expect(sms.reads.skip(readsBefore).first, isNull);
    expect(db.version, kSmsEngineVersion);

    final readsAfterFirst = sms.reads.length;
    await _pull(tester);
    expect(sms.reads.skip(readsAfterFirst), isNot(contains(null)));
  }));

  testWidgets('nothing added means no toast',
      (WidgetTester tester) async => withClock(Clock.fixed(DateTime(2026, 8, 25)), () async {
    final db = _FakeDb();
    final sms = _FakeSms();
    await _boot(tester, db, sms);

    await _pull(tester);
    expect(find.textContaining('from SMS'), findsNothing);
  }));

  testWidgets('without permission refresh skips SMS and never prompts',
      (WidgetTester tester) async => withClock(Clock.fixed(DateTime(2026, 8, 25)), () async {
    final db = _FakeDb(version: null);
    final sms = _FakeSms(granted: false);
    await _boot(tester, db, sms);
    final prompts = sms.permissionRequests;
    final readsBefore = sms.reads.length;

    await _pull(tester);
    expect(sms.permissionRequests, prompts);
    expect(sms.reads.length, readsBefore);
    expect(db.version, isNull);
  }));

  group('AppDatabase sms engine version', () {
    sqfliteFfiInit();
    final real = AppDatabase.instance;
    Database? testDb;

    setUp(() async {
      testDb = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: AppDatabase.schemaVersion,
          onCreate: real.onCreateForTesting,
        ),
      );
      real.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      real.setDatabaseForTesting(null);
      await testDb?.close();
    });

    test('is null until stored, then reads back', () async {
      expect(await real.smsEngineVersion(), isNull);
      await real.setSmsEngineVersion(2);
      expect(await real.smsEngineVersion(), 2);
    });
  });
}
