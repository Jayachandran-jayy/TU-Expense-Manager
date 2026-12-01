/// The app itself: the root widget and the shell the tabs live in.
///
/// `_HomeShellState` is the app's de facto store. It owns the loaded ledger and
/// hands it down to two stateless tabs, reloading the whole thing after every
/// mutation rather than patching rows in place — which is what keeps a merge
/// rule or a backfilled default from leaving a stale row on screen.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:intl/intl.dart';

import '../core/aliases.dart';
import '../core/constants.dart';
import '../core/ledger.dart';
import '../core/ledger_prefs.dart';
import '../core/ledger_view.dart';
import '../core/link_state.dart';
import '../core/models.dart';
import '../core/parser.dart';
import '../core/statement_parser.dart';
import '../ui_shared/budgets_tab.dart';
import '../ui_shared/connection_dot.dart';
import '../ui_shared/currency_controller.dart';
import '../ui_shared/dashboard_tab.dart';
import '../ui_shared/formats.dart';
import '../ui_shared/loading_dialog.dart';
import '../ui_shared/theme_controller.dart';
import '../ui_shared/transactions_tab.dart';
import 'auto_sync.dart';
import 'connection_monitor.dart';
import 'database.dart';
import 'screens/add_transaction_screen.dart';
import 'screens/category_picker_sheet.dart';
import 'screens/deleted_screen.dart';
import 'screens/email_transactions_screen.dart';
import 'screens/merge_names_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/split_screen.dart';
import 'screens/transaction_actions_sheet.dart';
import 'screens/unadded_sms_screen.dart';
import 'screens/update_dialog.dart';
import 'sms_source.dart';
import 'sync_client.dart';
import 'sync_prefs.dart';
import 'update_service.dart';
import 'screens/scan_review_screen.dart';
import 'services/app_lock_service.dart';
import 'services/github_contribution_helper.dart';
import 'services/local_llm_service.dart';
import 'widgets/app_lock_wrapper.dart';
import 'widgets/paste_transaction_dialog.dart';
import 'widgets/shell_nav_bar.dart';
import 'widgets/undo_toast.dart';
import '../ui_shared/app_icon.dart';


class TuExpenseTrackerApp extends StatelessWidget {
  const TuExpenseTrackerApp({
    super.key,
    this.database,
    this.smsSource,
    this.themeController,
    this.appLockService,
  });

  final AppDatabase? database;
  final SmsSource? smsSource;
  final ThemeController? themeController;
  final AppLockService? appLockService;

  @override
  Widget build(BuildContext context) {
    final controller = themeController ?? ThemeController.instance;
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext context, Widget? child) {
        return MaterialApp(
          title: 'TU Expense Tracker',
          debugShowCheckedModeBanner: false,
          theme: controller.lightTheme,
          darkTheme: controller.darkTheme,
          themeMode: controller.flutterThemeMode,
          home: AppLockWrapper(
            service: appLockService,
            child: HomeShell(database: database, smsSource: smsSource),
          ),
        );
      },
    );
  }
}

/// What one pass over the inbox did. [skipped] counts alerts that parsed but
/// were already recorded or had been deleted.
class _ScanResult {
  const _ScanResult({
    required this.added,
    required this.skipped,
    required this.addedInView,
  });

  final int added;
  final int skipped;

  /// How many of [added] fall in the months the ledger is currently showing.
  /// Less than [added] means rows landed somewhere the user cannot see.
  final int addedInView;
}

/// The three destinations, **in bar order — which is also `IndexedStack` order**.
///
/// An enum rather than bare indices because four separate places used to
/// hardcode `0` and `1`, and inserting a tab between them is exactly the change
/// that makes such a number mean something else without saying so. Same move
/// [LedgerSort] and [NameKind] already make.
enum HomeTab {
  dashboard('Dashboard', HugeIcons.strokeRoundedHome01),
  transactions('Transactions', HugeIcons.strokeRoundedInvoice01),
  budgets('Budgets', HugeIcons.strokeRoundedPieChart),
  settings('Settings', HugeIcons.strokeRoundedSettings01);

  const HomeTab(this.label, this.icon);

  final String label;

  /// A Hugeicons outline glyph: the bar marks the selected tab without
  /// filling its icon.
  final HugeIconData icon;
}

/// One ledger, three screens: the charts over it, the list itself — filter,
/// sort, categorise, split and delete — and Settings. This shell owns the data
/// and the view over it; the tabs only render what they are handed.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    this.database,
    this.smsSource,
  });

  final AppDatabase? database;
  final SmsSource? smsSource;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final AppDatabase _db = widget.database ?? AppDatabase.instance;
  late final SmsSource _sms = widget.smsSource ?? SmsSource();
  final UndoToastController _undoToastController = UndoToastController();

  NumberFormat get _money => appMoneyFormat();
  final DateFormat _dateFormat = appDateFormat();

  List<ExpenseTxn> _transactions = <ExpenseTxn>[];
  List<ExpenseCategory> _categories = <ExpenseCategory>[];
  bool _loading = true;
  bool _scanning = false;
  bool _refreshingSms = false;
  List<UnaddedSms> _unaddedSms = const <UnaddedSms>[];

  Future<int> _fetchUnadded({bool reparse = false}) async {
    var added = 0;
    if (reparse) {
      final existing = await _db.unaddedSms();
      for (final msg in existing) {
        final parsed = SmsParser.parse(msg.body, receivedAt: msg.receivedAt);
        if (parsed != null) {
          final id = await _db.insertParsed(parsed);
          if (id > 0) {
            await _db.deleteUnaddedSms(msg.id);
            added++;
          }
        }
      }
      if (added > 0) {
        _transactions = await _db.transactions();
      }
    }
    final msgs = await _db.unaddedSms();
    if (mounted) setState(() => _unaddedSms = msgs);
    return added;
  }
  bool _isStartingSms = true;
  bool _smsListening = false;
  HomeTab _tab = HomeTab.dashboard;

  /// The month the app considers "now". Refreshed on every load rather than
  /// read in `build`: it decides where Clear goes back to and which month is
  /// always on offer, and a `DateTime.now()` per build would roll those answers
  /// over mid-frame at midnight and be unpinnable in a test.
  YearMonth _currentMonth = YearMonth.current();

  /// How the ledger is narrowed and ordered. Held here rather than in the tab
  /// because the selection app bar — built here — has to know which rows are on
  /// screen before it can offer to select or delete "all" of them.
  ///
  /// Assigned in [initState] so it and [_currentMonth] cannot disagree — a
  /// field initialiser cannot refer to another field.
  late LedgerFilters _filters;
  LedgerSort _sort = LedgerSort.newest;

  /// The Dashboard's own period, deliberately not the ledger's.
  ///
  /// The charts exist to compare several months; the list opens on one and is
  /// scrubbed around in. Sharing one field would mean building a three-month
  /// comparison silently dumped three months of rows into the list, and a
  /// scrubbing session silently repointed the charts — and because the two tabs
  /// live in an `IndexedStack` and stay alive, neither would be noticed until
  /// the user switched back.
  late Set<YearMonth> _dashboardMonths;
  late YearMonth _budgetMonth;

  /// Ids marked for deletion. Lives here rather than in the tab because the app
  /// bar it takes over is built here.
  final Set<int> _selected = <int>{};
  bool _isAiModelAvailable = false;

  @override
  void initState() {
    super.initState();
    CurrencyController.instance.addListener(_onCurrencyChanged);
    WidgetsBinding.instance.addObserver(this);
    // The `IndexedStack` in `build` is written out by hand while the
    // `NavigationBar` is generated from the enum, so a destination added
    // without a child would silently show the wrong screen. Fail loudly here
    // instead.
    assert(HomeTab.values.length == 4, 'HomeTab and IndexedStack are out of step');
    // One reading of the clock for all three, so they cannot disagree.
    _currentMonth = YearMonth.current();
    _budgetMonth = _currentMonth;
    _filters = LedgerFilters.defaults(_currentMonth);
    _dashboardMonths = <YearMonth>{_currentMonth};
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startSms();
      _checkForUpdates();
      // Applies whatever was edited in a browser, and pushes whatever changed
      // here, without anyone having to remember to. Inert until a server is
      // configured and signed into.
      unawaited(AutoSync.instance.start(onChanged: _load));
      // The light in the corner. Separate from the sync itself because it has to
      // stay current between syncs, which are a quarter of an hour apart.
      unawaited(ConnectionMonitor.instance.start());
    });
  }

  @override
  void dispose() {
    CurrencyController.instance.removeListener(_onCurrencyChanged);
    WidgetsBinding.instance.removeObserver(this);
    AutoSync.instance.stop();
    ConnectionMonitor.instance.stop();
    _undoToastController.dispose();
    super.dispose();
  }

  void _onCurrencyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onAppResumed();
    }
  }

  Future<void> _onAppResumed() async {
    if (!_sms.isSupported || _isStartingSms) return;
    _ensureSmsListening();
    final since = await _db.lastScannedSmsDate();
    await _scan(since: since);
  }

  /// The connection light, in the corner of every app bar.
  ///
  /// The same widget on all three tabs and in the same place, because a status
  /// light that moves when you switch tabs is one you have to look for. It is
  /// the last action, so it is genuinely in the corner — which is why the
  /// Transactions bar's overflow menu sits to its left rather than the other way
  /// round.
  Widget _connectionDot() => ValueListenableBuilder<LinkStatus>(
        valueListenable: ConnectionMonitor.instance.status,
        builder: (BuildContext context, LinkStatus status, Widget? _) =>
            ConnectionDot(
          state: status.state,
          tooltip: status.detail,
          // Tapping asks again rather than waiting for the next check, which is
          // what anyone does with a light they have just noticed is red.
          onTap: () => ConnectionMonitor.instance.check(force: true),
        ),
      );

  Future<void> _load() async {
    final results = await Future.wait(<Future<Object>>[
      _db.transactions(),
      _db.categories(),
      LedgerPrefs.instance.trackReceived(),
      LocalLlmService.instance.isModelAvailable(),
    ]);
    if (!mounted) return;
    setState(() {
      _transactions = results[0] as List<ExpenseTxn>;
      _categories = results[1] as List<ExpenseCategory>;
      final trackReceived = results[2] as bool;
      _isAiModelAvailable = results[3] as bool;
      _filters = _filters.copyWith(includeCredits: trackReceived);
      // An app left open across midnight on the last of the month rolls over
      // here, on the next refresh, scan or return from Settings — deterministic
      // and never mid-build.
      _currentMonth = YearMonth.current();
      _loading = false;
    });

    // Every mutation in this app is followed by a reload — that is how the shell
    // is written, and it is why this one line is enough to make every local
    // change reach the server. Hooking each write path instead would work until
    // somebody added the fifteenth one and forgot.
    //
    // It costs a debounced check after the handful of reloads that changed
    // nothing (a launch, a month rollover, coming back from Settings), and an
    // unchanged ledger is not uploaded — so the cost of being wrong here is one
    // small request, while the cost of missing a write path is a transaction
    // that never leaves the phone.
    AutoSync.instance.nudge();
  }

  Future<void> _onPullToRefresh() async {
    await _load();
    unawaited(_refreshSms());
  }

  // -------------------------------------------------------------------------
  // SMS INTAKE
  // -------------------------------------------------------------------------

  Future<void> _smsQueue = Future<void>.value();

  Future<T> _serializeSms<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _smsQueue = _smsQueue.then((_) async {
      try {
        final res = await action();
        completer.complete(res);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    }, onError: (_) async {
      try {
        final res = await action();
        completer.complete(res);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void _ensureSmsListening() {
    if (_smsListening) return;
    _smsListening = true;
    _sms.listen(_handleIncomingSms);
  }

  /// Handles incoming SMS in real time while the app is in the foreground.
  Future<void> _handleIncomingSms(InboxSms sms) => _serializeSms(() async {
    final parsed = SmsParser.parse(sms.body, receivedAt: sms.receivedAt);
    if (parsed == null) {
      if (SmsParser.looksLikeTransaction(sms.body)) {
        await _db.addUnaddedSms(sms.body, sms.receivedAt ?? DateTime.now());
        if (mounted) setState(() {});
        _fetchUnadded();
      }
      return;
    }

    final id = await _db.insertParsed(parsed);
    if (id == 0) return; // already recorded or deleted

    final at = sms.receivedAt ?? parsed.date;
    final current = await _db.lastScannedSmsDate();
    if (current == null || at.isAfter(current)) {
      await _db.setLastScannedSmsDate(at);
    }

    await _load();

    final verb = parsed.isCredit ? 'Received' : 'Added';
    _toast('$verb ${_money.format(parsed.amount)} · ${parsed.merchant}'
        '${_outOfViewSuffix(parsed.date)}');

    unawaited(_autoSync());
  });

  /// Asks for the permission, registers the foreground listener, then catches
  /// up on the inbox — the whole of it on the very first run, and only what has
  /// arrived since on every run after that.
  Future<void> _startSms() async {
    try {
      if (!_sms.isSupported) return;
      final granted = await _sms.requestPermission();
      if (!granted) return;

      _ensureSmsListening();

      final since = await _db.lastScannedSmsDate();
      final _ScanResult? result;
      if (since == null && mounted) {
        result = await withProgressModal<_ScanResult?>(
          context: context,
          message: 'Importing SMS transactions…',
          subtitle: 'Reading inbox messages…',
          task: (progress) => _scan(since: null, progress: progress),
        );
      } else {
        result = await _scan(since: since);
      }
      // Only the first import is worth announcing; later catch-ups are routine.
      if (result != null && since == null && result.added > 0) {
        _toast('Imported ${result.added} transaction(s) from your inbox.');
      }
      _fetchUnadded();
    } finally {
      _isStartingSms = false;
    }
  }

  /// Catches up on SMS one pull-to-refresh at a time, in the background so the
  /// refresh indicator can finish while the scan runs.
  Future<void> _refreshSms() async {
    if (_refreshingSms) return;
    _refreshingSms = true;
    try {
      if (!_sms.isSupported || !await _sms.hasPermission()) return;

      var added = 0;
      if (await _db.smsEngineVersion() != kSmsEngineVersion) {
        final full = await _scan(since: null);
        if (full != null) {
          added += full.added;
          await _db.setSmsEngineVersion(kSmsEngineVersion);
        }
      } else {
        final result = await _scan(since: await _db.lastScannedSmsDate());
        added += result?.added ?? 0;
      }
      added += await _fetchUnadded(reparse: true);
      await _load();
      if (added > 0) _toast('Added $added transaction(s) from SMS');
    } catch (e, st) {
      debugPrint('SMS refresh failed: $e\n$st');
    } finally {
      _refreshingSms = false;
    }
  }

  /// One pass over the inbox. The caller owns the permission check. Returns
  /// null when a scan is already in flight.
  Future<_ScanResult?> _scan({DateTime? since, ProgressController? progress}) =>
      _serializeSms(() async {
    if (_scanning) return null;
    setState(() => _scanning = true);
    try {
      final messages = await _sms.readInbox(since: since);

      DateTime? newest;
      var added = 0;
      var skipped = 0;
      // Counted so the toast can say how many of them the list will actually
      // show. A full rescan mostly imports older months, and "Imported 214"
      // over an unchanged list is alarming rather than informative.
      var addedInView = 0;
      final total = messages.length;
      if (total > 0) {
        progress?.update(
          current: 0,
          total: total,
          subtitle: 'Scanning messages…',
        );
      }

      for (var i = 0; i < messages.length; i++) {
        final sms = messages[i];
        final at = sms.receivedAt;
        if (at != null && (newest == null || at.isAfter(newest))) newest = at;

        final parsed = SmsParser.parse(sms.body, receivedAt: at);
        if (parsed == null) {
          if (SmsParser.looksLikeTransaction(sms.body)) {
            await _db.addUnaddedSms(sms.body, at ?? DateTime.now());
          }
          progress?.update(current: i + 1, total: total);
          continue;
        }
        final id = await _db.insertParsed(parsed);
        if (id == 0) {
          skipped++;
          progress?.update(current: i + 1, total: total);
          continue;
        }
        added++;
        if (_filters.months.isEmpty ||
            _filters.months.contains(YearMonth.fromDate(parsed.date))) {
          addedInView++;
        }
        progress?.update(current: i + 1, total: total);
      }

      // Advance from the newest message actually seen rather than from the
      // clock: a skewed device time would otherwise strand real messages behind
      // the watermark. Forwards only, and only now that the pass has finished —
      // a scan that threw leaves the watermark alone, so the next one covers
      // the same ground again.
      if (newest != null) {
        final current = await _db.lastScannedSmsDate();
        if (current == null || newest.isAfter(current)) {
          await _db.setLastScannedSmsDate(newest);
        }
      }

      await _load();

      // Fire and forget, deliberately outside the scan's own timing. Awaiting it
      // would leave the scan spinner turning on a dead VPN for as long as the
      // push takes to give up, for a step the user did not ask to wait for.
      if (added > 0) unawaited(_autoSync());

      return _ScanResult(
          added: added, skipped: skipped, addedInView: addedInView);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  });

  /// Uploads after a scan, if that was asked for and a server is configured.
  ///
  /// Silent either way. This runs without the user having pressed anything, so a
  /// SnackBar about a VPN that is not connected would be an interruption rather
  /// than news — Settings shows the last result for anyone who wants to know.
  Future<void> _autoSync() async {
    if (!await SyncPrefs.instance.autoAfterScan()) return;
    if (!await SyncPrefs.instance.isConfigured) return;
    await SyncClient.instance.syncNow();
  }

  /// The toolbar action. [full] ignores the watermark and re-reads everything —
  /// safe to run at any time, since duplicates are caught by the natural key
  /// index and deliberately deleted rows by their tombstones. Worth doing after
  /// the parser learns a new template.
  Future<void> _scanFromToolbar({bool full = false}) async {
    if (!_sms.isSupported) {
      _toast('Inbox scanning is only available on Android.');
      return;
    }
    final granted = await _sms.requestPermission();
    if (!granted) {
      _toast('SMS permission denied.');
      return;
    }

    _ensureSmsListening();

    final since = full ? null : await _db.lastScannedSmsDate();
    final _ScanResult? result;
    if (mounted) {
      result = await withProgressModal<_ScanResult?>(
        context: context,
        message: full ? 'Rescanning all SMS messages…' : 'Checking for new SMS…',
        subtitle: 'Reading inbox messages…',
        task: (progress) => _scan(since: since, progress: progress),
      );
    } else {
      result = await _scan(since: since);
    }
    if (result == null) return; // a scan was already running

    if (result.added == 0 && result.skipped == 0) {
      _toast('No new bank messages found.');
      return;
    }
    // Only worth saying when the two numbers differ — otherwise it is noise.
    final String elsewhere = result.added > result.addedInView
        ? ' · ${result.addedInView} in ${periodLabel(_filters.months)}'
        : '';
    _toast('Imported ${result.added} new transaction(s), skipped '
        '${result.skipped} already recorded or deleted.$elsewhere');
  }

  // -------------------------------------------------------------------------
  // EDITING
  // -------------------------------------------------------------------------


  /// Names the month when a row has just been imported into one the list is not
  /// showing.
  ///
  /// Without it, adding a transaction dated last month says "Added ₹450 ·
  /// SWIGGY" over a list where nothing appeared — which reads as the app having
  /// lost it. Saying where it went is better than silently widening the
  /// selection the user chose.
  String _outOfViewSuffix(DateTime date) {
    final YearMonth month = YearMonth.fromDate(date);
    if (_filters.months.isEmpty || _filters.months.contains(month)) return '';
    return ' · in ${month.label}';
  }

  /// Step 5: persist the merchant -> category mapping and backfill history.
  /// Categorises **this transaction** and, only if asked, makes the pick the
  /// merchant's default as well.
  ///
  /// Correcting one row used to re-tag every transaction from that merchant,
  /// which is far more than anyone means by it — and would silently flatten a
  /// split. The rule is now the narrow one, and the wider one is opt-in.
  Future<void> _pickCategory(ExpenseTxn txn) async {
    final chosen = await showModalBottomSheet<CategoryChoice>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CategoryPickerSheet(
        merchant: txn.merchant,
        categories: _categories,
        selectedId: txn.isUncategorized ? null : txn.categoryId,
        subtitle: txn.isSplit
            ? 'This transaction is split. Picking a category replaces its '
                'split with one category.'
            : 'Applies to this transaction.',
        showMakeDefault: true,
      ),
    );
    if (chosen == null) return;

    await _db.setTransactionCategory(
      transactionId: txn.id,
      categoryId: chosen.category.id,
    );

    var updated = 0;
    if (chosen.makeDefault) {
      updated = await _setMerchantDefault(txn.merchant, chosen.category);
      if (!mounted) return;
    }

    await _load();
    _toast(chosen.makeDefault
        ? '${txn.merchant} → ${chosen.category.name} '
            '(default set${updated > 0 ? ', $updated updated' : ''})'
        : '${txn.merchant} → ${chosen.category.name}');
  }

  /// Writes what the user wants to remember about one charge — the context the
  /// bank's alert could never carry.
  ///
  /// Saving an empty field is how a note is removed, so there is no separate
  /// delete: clearing the box and pressing Save is the obvious gesture, and
  /// honouring it costs nothing.
  Future<void> _editNote(ExpenseTxn txn) async {
    final TextEditingController controller =
        TextEditingController(text: txn.note);
    // Selection parked at the end so an existing note is added to rather than
    // typed over, which is what reopening one is nearly always for.
    controller.selection =
        TextSelection.collapsed(offset: controller.text.length);

    final String? typed = await showDialog<String>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(txn.hasNote ? 'Edit note' : 'Add note'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          maxLength: kNoteMaxLength,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: 'What was this for?',
            helperText: '${txn.merchant} · ${_money.format(txn.amount)}',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || typed == null) return;

    final String note = cleanNote(typed);
    if (note == txn.note) return; // Opened, changed nothing, backed out.

    await _db.setTransactionNote(transactionId: txn.id, note: note);
    if (!mounted) return;
    await _load();
    _toast(note.isEmpty ? 'Note removed' : 'Note saved');
  }

  /// Directly renames the merchant on a transaction, with an optional toggle
  /// to update all other transactions that share the same original raw merchant.
  Future<void> _editMerchant(ExpenseTxn txn) async {
    final TextEditingController controller =
        TextEditingController(text: txn.merchant);
    controller.selection =
        TextSelection.collapsed(offset: controller.text.length);

    bool updateAll = false;
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogCtx) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setDialogState) => AlertDialog(
          title: const Text('Edit Merchant'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              TextField(
                controller: controller,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Merchant Name',
                  border: const OutlineInputBorder(),
                  helperText: '${_money.format(txn.amount)} · ${txn.paymentType}',
                ),
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                value: updateAll,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text(
                  'Update all transactions with this ID/merchant',
                  style: TextStyle(fontSize: 13),
                ),
                onChanged: (bool? val) {
                  setDialogState(() => updateAll = val ?? false);
                },
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(dialogCtx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogCtx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    final String newMerchant = controller.text.trim();
    controller.dispose();
    if (!mounted || confirmed != true) return;

    if (newMerchant.isEmpty || newMerchant == txn.merchant) return;

    final String oldMerchant = txn.merchant;
    await _db.updateTransactionMerchant(
      transactionId: txn.id,
      newMerchant: newMerchant,
      updateAllMatching: updateAll,
    );
    await _load();
    if (!mounted) return;

    _undoToastController.show(
      message: 'Merchant updated to "$newMerchant"',
      onUndo: () async {
        await _db.updateTransactionMerchant(
          transactionId: txn.id,
          newMerchant: oldMerchant,
          updateAllMatching: updateAll,
        );
        if (!mounted) return;
        await _load();
      },
    );
  }

  /// Saves the merchant default, asking first whether history should move with
  /// it. Returns how many past transactions were re-tagged.
  Future<int> _setMerchantDefault(
    String merchant,
    ExpenseCategory category,
  ) async {
    final int uncategorized = await _db.uncategorizedId();
    var backfill = false;

    // Uncategorized as a default means "always ask me", which is never applied
    // backwards — see [AppDatabase.setMerchantDefault].
    if (category.id != uncategorized) {
      final int n = await _db.backfillableCount(
        merchant: merchant,
        categoryId: category.id,
      );
      if (!mounted) return 0;
      if (n > 0) {
        backfill = await showDialog<bool>(
              context: context,
              builder: (BuildContext context) => AlertDialog(
                title: const Text('Apply to past transactions?'),
                content: Text(
                  '$n past transaction${n == 1 ? '' : 's'} from $merchant '
                  'would move to ${category.name}. Transactions you have '
                  'split are left alone.',
                ),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('Future only'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text('Apply to $n'),
                  ),
                ],
              ),
            ) ??
            false;
      }
    }
    if (!mounted) return 0;

    return _db.setMerchantDefault(
      merchant: merchant,
      categoryId: category.id,
      backfill: backfill,
    );
  }

  /// Deletes for good — the tombstones written by
  /// [AppDatabase.deleteTransactions] keep these rows from being re-imported by
  /// a later scan, and put them in the Deleted section for as long as it takes
  /// to change your mind.
  Future<void> _delete(List<ExpenseTxn> gone) async {
    if (gone.isEmpty) return;
    final ids = gone.map((ExpenseTxn t) => t.id).toSet();

    // Drop them from the list in this same frame: `Dismissible` has already
    // animated its row out and asserts if it is still in the tree on the next
    // build, which an awaited round trip to the database would allow.
    setState(() {
      _transactions =
          _transactions.where((ExpenseTxn t) => !ids.contains(t.id)).toList();
      _selected.removeAll(ids);
    });
    await _db.deleteTransactions(gone);
    if (!mounted) return;

    // Read them back so Undo restores from the tombstones themselves, which is
    // the same path the Deleted section uses.
    final tombstones = (await _db.deletedTransactions())
        .where((DeletedTxn d) => ids.contains(d.originalId))
        .toList();
    if (!mounted) return;

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    _undoToastController.show(
      message: gone.length == 1
          ? 'Deleted ${gone.single.merchant}'
          : 'Deleted ${gone.length} transactions',
      onUndo: () async {
        await _db.restoreTransactions(tombstones);
        await _load();
      },
    );
  }

  // ---- Selection ----------------------------------------------------------

  /// Long-press starts marking; once anything is marked, plain taps toggle.
  void _toggleSelected(ExpenseTxn txn) {
    setState(() {
      if (!_selected.remove(txn.id)) _selected.add(txn.id);
    });
  }

  void _clearSelection() => setState(_selected.clear);

  /// Bulk delete asks first, through the same
  /// [confirmDeleteTransactions] a swipe goes through. The selection bar's
  /// delete sits exactly where the overflow menu is otherwise, so a reach for
  /// the menu can land on it.
  Future<void> _confirmBulkDelete() async {
    final gone = _transactions
        .where((ExpenseTxn t) => _selected.contains(t.id))
        .toList();
    if (gone.isEmpty) return;

    final bool confirmed = await confirmDeleteTransactions(context, gone.length);
    if (!mounted || !confirmed) return;
    await _delete(gone);
  }

  /// Everything that can be done from one row — categorise, split, merge its
  /// names, delete — in one sheet, so the list itself needs no per-row
  /// controls.
  Future<void> _openTransaction(ExpenseTxn txn) async {
    final action = await showModalBottomSheet<TxnAction>(
      context: context,
      showDragHandle: true,
      builder: (_) => TransactionActionsSheet(
        txn: txn,
        money: _money,
        dateFormat: _dateFormat,
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case TxnAction.editTransaction:
        await _editTransaction(txn);
      case TxnAction.categorize:
        await _pickCategory(txn);
      case TxnAction.note:
        await _editNote(txn);
      case TxnAction.split:
        await _splitTransaction(txn);
      case TxnAction.editMerchant:
        await _editMerchant(txn);
      case TxnAction.mergeMerchant:
        await _openMerge(NameKind.merchant, txn.merchant);
      case TxnAction.mergeCard:
        await _openMerge(NameKind.card, txn.paymentType);
      case TxnAction.delete:
        await _delete(<ExpenseTxn>[txn]);
    }
  }

  /// Opens the merge screen with [preselect] already ticked — the name on the
  /// row the user was looking at when they noticed the duplicate.
  Future<void> _openMerge(NameKind kind, String preselect) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MergeNamesScreen(
        kind: kind,
        preselect: preselect,
        // Unlike the Settings route, this one comes off the transaction list,
        // which is still underneath and holding the old names.
        onChanged: _load,
      ),
    ));
  }

  Future<void> _editTransaction(ExpenseTxn txn) async {
    final view = _derive();
    final allTypes = await AppDatabase.instance.paymentMethods();
    if (!mounted) return;
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AddTransactionScreen(
          categories: _categories,
          merchants: view.merchants,
          paymentTypes: allTypes,
          existingTxn: txn,
        ),
      ),
    );
    if (changed == true) {
      await _load();
      _toast('Transaction updated');
    }
  }

  Future<void> _splitTransaction(ExpenseTxn txn) async {
    final bool? changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => SplitScreen(
          txn: txn,
          categories: _categories,
          money: _money,
        ),
      ),
    );
    if (changed != true) return;
    await _load();
  }

  Future<void> _openDeleted() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => DeletedScreen(
        money: _money,
        dateFormat: _dateFormat,
        onChanged: _load,
      ),
    ));
  }

  Future<void> _openEmailTransactions() async {
    final view = _derive();
    final customTypes = await AppDatabase.instance.paymentMethods();
    final aliases = await AppDatabase.instance.aliases();
    final resolvedCustom =
        customTypes.map((pm) => aliases.resolve(NameKind.card, pm));
    final allTypes =
        <String>{...view.paymentTypes, ...resolvedCustom}.toList()..sort();

    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmailTransactionsScreen(
          categories: _categories,
          merchants: view.merchants,
          paymentTypes: allTypes,
          transactions: _transactions,
          onChanged: _load,
        ),
      ),
    );
  }

  /// The launch-time update check. Silent unless there is something to install:
  /// a check that is switched off, not yet due, offline or already current all
  /// pass without a word.
  Future<void> _checkForUpdates() async {
    final release = await UpdateService.instance.checkOnLaunch();
    if (!mounted || release == null) return;
    await showUpdateDialog(context, release);
  }

  Future<void> _openPasteTransaction() async {
    final view = _derive();
    final customTypes = await _db.paymentMethods();
    final aliases = await _db.aliases();
    final resolvedCustom =
        customTypes.map((pm) => aliases.resolve(NameKind.card, pm));
    final allTypes =
        <String>{...view.paymentTypes, ...resolvedCustom}.toList()..sort();

    if (!mounted) return;
    await showPasteTransactionDialog(
      context,
      categories: _categories,
      merchants: view.merchants,
      paymentTypes: allTypes,
      database: _db,
      onTransactionAdded: _load,
    );
  }

  Future<void> _scanExistingSmsForReview() async {
    final bool aiAvailable =
        await LocalLlmService.instance.isModelAvailable();
    if (!mounted) return;

    final candidates = <CandidateTransaction>[];

    await withProgressModal<void>(
      context: context,
      message: 'Scanning SMS for transactions…',
      subtitle: aiAvailable
          ? 'Evaluating via patterns & on-device AI'
          : 'Evaluating via patterns',
      task: (progress) async {
        final seenKeys = <String>{};

        // 1. Gather unadded SMS from database
        final unaddedList = await _db.unaddedSms();
        if (unaddedList.isNotEmpty) {
          progress.update(
            message: 'Evaluating stored SMS…',
            subtitle: aiAvailable
                ? 'Evaluating via patterns & on-device AI'
                : 'Evaluating via patterns',
            current: 0,
            total: unaddedList.length,
          );
        }
        for (var i = 0; i < unaddedList.length; i++) {
          final msg = unaddedList[i];
          ParsedSms? parsed =
              SmsParser.parse(msg.body, receivedAt: msg.receivedAt);
          if (parsed == null && aiAvailable) {
            try {
              parsed = await LocalLlmService.instance.parseSms(
                msg.body,
                receivedAt: msg.receivedAt,
              );
            } catch (_) {}
          }
          if (parsed != null) {
            final isDup = await _db.isDuplicateOrDeleted(parsed);
            final key =
                '${parsed.amount}|${parsed.merchant.toLowerCase()}|${parsed.date.millisecondsSinceEpoch}|${parsed.direction.name}|${parsed.reference}';
            if (!isDup && !seenKeys.contains(key)) {
              seenKeys.add(key);
              candidates.add(
                CandidateTransaction(
                  parsed: parsed,
                  rawBody: msg.body,
                  unaddedSmsId: msg.id,
                  selected: true,
                ),
              );
            }
          }
          progress.update(
            current: i + 1,
            total: unaddedList.length,
          );
        }

        // 2. Gather telephony inbox if supported
        if (_sms.isSupported) {
          final hasPerm = await _sms.requestPermission();
          if (hasPerm) {
            progress.update(
              message: 'Reading inbox messages…',
              subtitle: null,
              current: 0,
              total: 0,
            );
            final inbox = await _sms.readInbox();
            if (inbox.isNotEmpty) {
              progress.update(
                message: 'Evaluating inbox SMS…',
                subtitle: aiAvailable
                    ? 'Evaluating via patterns & on-device AI'
                    : 'Evaluating via patterns',
                current: 0,
                total: inbox.length,
              );
            }
            for (var i = 0; i < inbox.length; i++) {
              final msg = inbox[i];
              ParsedSms? parsed =
                  SmsParser.parse(msg.body, receivedAt: msg.receivedAt);
              if (parsed == null && aiAvailable) {
                try {
                  parsed = await LocalLlmService.instance.parseSms(
                    msg.body,
                    receivedAt: msg.receivedAt,
                  );
                } catch (_) {}
              }
              if (parsed != null) {
                final isDup = await _db.isDuplicateOrDeleted(parsed);
                final key =
                    '${parsed.amount}|${parsed.merchant.toLowerCase()}|${parsed.date.millisecondsSinceEpoch}|${parsed.direction.name}|${parsed.reference}';
                if (!isDup && !seenKeys.contains(key)) {
                  seenKeys.add(key);
                  candidates.add(
                    CandidateTransaction(
                      parsed: parsed,
                      rawBody: msg.body,
                      selected: true,
                    ),
                  );
                }
              }
              progress.update(
                current: i + 1,
                total: inbox.length,
              );
            }
          }
        }
      },
    );

    if (!mounted) return;

    if (candidates.isEmpty) {
      _toast('No new transactions found in existing SMS.');
      return;
    }

    await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => ScanReviewScreen(
          candidates: candidates,
          database: _db,
          onAdded: _load,
        ),
      ),
    );
  }

  /// Reads a bank or card statement PDF on the device and offers only the
  /// spends the ledger does not already have.
  Future<void> _importStatement() async {
    final PlatformFile? picked = await FilePicker.pickFile(
      dialogTitle: 'Choose a bank statement',
      type: FileType.custom,
      allowedExtensions: const <String>['pdf'],
    );
    final String? path = picked?.path;
    if (path == null || !mounted) return;

    String password = '';
    String? text;
    try {
      while (text == null) {
        try {
          text = await withLoadingModal<String>(
            context: context,
            message: 'Reading statement…',
            task: () => _sms.extractPdfText(path, password: password),
          );
        } on PlatformException catch (e) {
          if (e.code != 'password') {
            _toast('Could not read this PDF.');
            return;
          }
          if (!mounted) return;
          final String? entered = await _askStatementPassword(
            wrong: password.isNotEmpty,
          );
          if (entered == null || !mounted) return;
          password = entered;
        }
      }
    } finally {
      // The picker keeps a copy of the statement in the app cache; drop it.
      await FilePicker.clearTemporaryFiles();
    }

    final String statement = text;
    final Set<String> known =
        _transactions.map((ExpenseTxn t) => t.paymentType).toSet();
    List<StatementRow> rows =
        parseStatement(statement, knownPaymentTypes: known);
    if (rows.isEmpty &&
        mounted &&
        await LocalLlmService.instance.isModelAvailable() &&
        mounted) {
      rows = await _readStatementWithAi(
        statement,
        statementPaymentType(statement, known),
      );
    }
    if (rows.isEmpty) {
      _offerStatementShare('No spends found in this statement.', statement);
      return;
    }
    final List<DeletedTxn> deleted = await _db.deletedTransactions();
    final List<StatementRow> missing = notYetRecorded(rows, <RecordedSpend>[
      for (final ExpenseTxn t in _transactions)
        if (t.direction == TxnDirection.debit)
          (amount: t.amount, date: t.date, paymentType: t.paymentType),
      for (final DeletedTxn t in deleted)
        if (t.direction == TxnDirection.debit)
          (amount: t.amount, date: t.date, paymentType: t.paymentType),
    ]);
    if (!mounted) return;
    if (missing.isEmpty) {
      _offerStatementShare(
        'All ${rows.length} spends in this statement are already recorded.',
        statement,
      );
      return;
    }

    await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => ScanReviewScreen(
          candidates: <CandidateTransaction>[
            for (final StatementRow row in missing)
              CandidateTransaction(parsed: row.parsed, rawBody: row.line),
          ],
          database: _db,
          onAdded: _load,
          onShare: () => _shareStatementFormat(statement),
        ),
      ),
    );
  }

  /// Reads a statement layout the reader does not know, one line at a time,
  /// with the on-device model.
  Future<List<StatementRow>> _readStatementWithAi(
    String statement,
    String paymentType,
  ) {
    // shortcut: only the first 120 lines with an amount go to the model, one call each; batch them if longer statements turn up.
    final List<String> lines =
        statementCandidateLines(statement).take(120).toList();
    return withProgressModal<List<StatementRow>>(
      context: context,
      message: 'Reading statement with on-device AI…',
      task: (ProgressController progress) async {
        final List<StatementRow> rows = <StatementRow>[];
        for (var i = 0; i < lines.length; i++) {
          progress.update(current: i, total: lines.length);
          ParsedSms? parsed;
          try {
            parsed = await LocalLlmService.instance.parseTransactionText(
              lines[i],
              messageType: 'Bank statement line',
            );
          } catch (_) {}
          if (parsed != null && parsed.direction == TxnDirection.debit) {
            rows.add((
              parsed: ParsedSms(
                amount: parsed.amount,
                paymentType: paymentType,
                merchant: parsed.merchant,
                date: parsed.date,
                direction: TxnDirection.debit,
                reference: parsed.reference,
                templateId: 'statement_ai',
                hasExplicitTime: parsed.hasExplicitTime,
              ),
              line: lines[i],
            ));
          }
        }
        return rows;
      },
    );
  }

  void _offerStatementShare(String message, String statement) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: 'Share format',
            onPressed: () => _shareStatementFormat(statement),
          ),
        ),
      );
  }

  /// Shows the masked excerpt so the user can check and edit it, then opens a
  /// pre-filled GitHub issue. Nothing is sent until they tap Post.
  Future<void> _shareStatementFormat(String statement) async {
    String excerpt = statementExcerpt(statement);
    final bool? post = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Share this format on GitHub'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                'GitHub issues are public. Card and account numbers, '
                'references and balances are masked. Remove any names you '
                "don't want shown.",
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: excerpt,
                minLines: 4,
                maxLines: 12,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                ),
                onChanged: (String v) => excerpt = v,
              ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Post on GitHub'),
          ),
        ],
      ),
    );
    if (post != true || excerpt.trim().isEmpty) return;
    final bool opened =
        await GitHubContributionHelper.launchStatementContribution(
      excerpt: excerpt.trim(),
      bankHint: statementBankHint(statement),
    );
    if (!opened) {
      _toast('Could not open GitHub. The issue text is on your clipboard.');
    }
  }

  /// Asks for the statement's password. Null when the user cancels.
  Future<String?> _askStatementPassword({required bool wrong}) {
    String typed = '';
    return showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Statement password'),
        content: TextField(
          autofocus: true,
          obscureText: true,
          decoration: InputDecoration(
            hintText: 'Password',
            errorText: wrong ? 'Incorrect password' : null,
          ),
          onChanged: (String v) => typed = v,
          onSubmitted: (String v) => Navigator.pop(dialogContext, v),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, typed),
            child: const Text('Open'),
          ),
        ],
      ),
    );
  }

  Future<void> _openAiToolsSheet() async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Row(
                  children: [
                    AppIcon(HugeIcons.strokeRoundedSparkles, color: colorScheme.primary),
                    const SizedBox(width: 12),
                    Text(
                      'On-Device AI Tools',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(),
              ListTile(
                leading: const AppIcon(HugeIcons.strokeRoundedDocumentValidation),
                title: const Text('Scan SMS for review'),
                subtitle: const Text(
                  'Scan existing messages to find and select transactions',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _scanExistingSmsForReview();
                },
              ),
              ListTile(
                leading: const AppIcon(HugeIcons.strokeRoundedClipboardPaste),
                title: const Text('Paste SMS or Email'),
                subtitle: const Text(
                  'Paste text from bank alerts to extract details automatically',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _openPasteTransaction();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _setCategoryBudget(
      ExpenseCategory category, double? budget) async {
    await _db.updateCategoryBudget(category.id, budget);
    await _load();
  }

  void _viewCategoryTransactions(ExpenseCategory category, YearMonth month) {
    setState(() {
      _filters = LedgerFilters(
        months: <YearMonth>{month},
        categoryIds: <int>{category.id},
        includeCredits: _filters.includeCredits,
      );
      _tab = HomeTab.transactions;
    });
  }

  Future<void> _openAddTransaction() async {
    final view = _derive();
    final customTypes = await AppDatabase.instance.paymentMethods();
    final aliases = await AppDatabase.instance.aliases();
    final resolvedCustom =
        customTypes.map((pm) => aliases.resolve(NameKind.card, pm));
    final allTypes =
        <String>{...view.paymentTypes, ...resolvedCustom}.toList()..sort();
    
    if (!mounted) return;
    final bool? added = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => AddTransactionScreen(
          categories: _categories,
          merchants: view.merchants,
          paymentTypes: allTypes,
        ),
      ),
    );
    if (added == true) {
      await _load();
      _toast('Transaction added');
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  // ---- The view over the ledger -------------------------------------------

  /// Delegates to [deriveLedgerView] so the web build derives its view with
  /// this exact code rather than a second copy of it.
  LedgerView _derive() => deriveLedgerView(
        transactions: _transactions,
        allCategories: _categories,
        requested: _filters,
        currentMonth: _currentMonth,
        sort: _sort,
      );

  /// [visible] is what the filters currently leave on screen. Select all means
  /// all of *those* — marking rows a filter has hidden would hand the delete
  /// button transactions the user cannot see.
  void _openUnaddedSms() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => UnaddedSmsScreen(
          categories: _categories,
          merchants: _derive().merchants,
          paymentTypes: _derive().paymentTypes,
          onChanged: () => Future.wait(<Future<void>>[
            _fetchUnadded(reparse: true),
            _load(),
          ]),
        ),
      ),
    );
  }

  Widget _inboxAction() {
    final int unread = _unaddedSms.where((UnaddedSms m) => !m.isRead).length;
    return Stack(
      alignment: Alignment.center,
      children: <Widget>[
        IconButton(
          icon: const AppIcon(HugeIcons.strokeRoundedInbox),
          tooltip: 'Unadded SMS',
          onPressed: _openUnaddedSms,
        ),
        if (unread > 0)
          Positioned(
            right: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: const BoxDecoration(
                color: Colors.red,
                shape: BoxShape.circle,
              ),
              child: Text(
                '$unread',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }

  AppBar _selectionAppBar(List<LedgerEntry> visible) {
    return AppBar(
      leading: IconButton(
        tooltip: 'Cancel',
        onPressed: _clearSelection,
        icon: const AppIcon(HugeIcons.strokeRoundedCancel01),
      ),
      title: Text('${_selected.length} selected'),
      actions: <Widget>[
        IconButton(
          tooltip: 'Select all',
          onPressed: () => setState(() => _selected
            ..clear()
            ..addAll(visible.map((LedgerEntry e) => e.txn.id))),
          icon: const AppIcon(HugeIcons.strokeRoundedCheckList),
        ),
        IconButton(
          tooltip: 'Delete',
          onPressed: _confirmBulkDelete,
          icon: const AppIcon(HugeIcons.strokeRoundedDelete02),
        ),
      ],
    );
  }

  Future<void> _openTransactionActionsSheet() async {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final int unread = _unaddedSms.where((UnaddedSms m) => !m.isRead).length;

    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (BuildContext sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                  child: Row(
                    children: <Widget>[
                      AppIcon(HugeIcons.strokeRoundedGridView, color: colorScheme.primary),
                      const SizedBox(width: 12),
                      Text(
                        'Transaction actions',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedMessage01),
                  title: const Text('Check for new SMS'),
                  trailing: _scanning
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _scanFromToolbar();
                  },
                ),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedInbox),
                  title: const Text('Unadded SMS'),
                  trailing: unread > 0
                      ? Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colorScheme.error,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$unread',
                            style: TextStyle(
                              color: colorScheme.onError,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        )
                      : null,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openUnaddedSms();
                  },
                ),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedMail01),
                  title: const Text('Email transactions'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openEmailTransactions();
                  },
                ),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedPdf01),
                  title: const Text('Import bank statement'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _importStatement();
                  },
                ),
                if (_isAiModelAvailable)
                  ListTile(
                    leading: const AppIcon(HugeIcons.strokeRoundedSparkles),
                    title: const Text('AI tools'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _openAiToolsSheet();
                    },
                  ),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedClipboardPaste),
                  title: const Text('Paste transaction'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openPasteTransaction();
                  },
                ),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedDelete02),
                  title: const Text('Deleted transactions'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _openDeleted();
                  },
                ),
                ListTile(
                  leading: const AppIcon(HugeIcons.strokeRoundedRefresh),
                  title: const Text('Rescan all messages'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _scanFromToolbar(full: true);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  AppBar _normalAppBar() {
    return AppBar(
      title: const Text('Transactions'),
      actions: <Widget>[
        IconButton(
          tooltip: 'Actions',
          icon: const AppIcon(HugeIcons.strokeRoundedGridView),
          onPressed: _openTransactionActionsSheet,
        ),
        _connectionDot(),
      ],
    );
  }

  /// Settings can change what the ledger says — Merchants & defaults backfills
  /// a category over history — so coming back from it reloads rather than
  /// showing rows still carrying the categories they had on the way in.
  void _selectTab(HomeTab tab) {
    final bool leavingSettings =
        _tab == HomeTab.settings && tab != HomeTab.settings;
    setState(() {
      _tab = tab;
      // Marks are about rows on the ledger; leaving it drops them.
      _selected.clear();
    });
    if (leavingSettings) _load();
  }

  @override
  Widget build(BuildContext context) {
    final bool selecting = _selected.isNotEmpty;
    final view = _derive();

    return PopScope(
      // Back should leave selection mode before it leaves the app.
      canPop: !selecting,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _clearSelection();
      },
      child: Scaffold(
        // Selection only ever happens on the ledger, so it outranks the tab.
        appBar: selecting
            ? _selectionAppBar(view.visible)
            : switch (_tab) {
                HomeTab.dashboard => AppBar(
                    title: const Text('Dashboard'),
                    actions: <Widget>[_inboxAction(), _connectionDot()],
                  ),
                // The scan and Deleted actions live here and only here. Two
                // entry points to a mutating action on two screens is a footgun.
                HomeTab.transactions => _normalAppBar(),
                HomeTab.budgets => AppBar(
                    title: const Text('Budgets'),
                    actions: <Widget>[_connectionDot()],
                  ),
                HomeTab.settings => AppBar(
                    title: const Text('Settings'),
                    actions: <Widget>[_connectionDot()],
                  ),
              },
        // IndexedStack rather than a swap, so switching tabs keeps the ledger's
        // scroll position and Settings' loaded state.
        //
        // These children MUST stay in `HomeTab.values` order — position is the
        // index, and nothing in the type system says so. The assert in
        // `initState` catches a destination added without a child.
        body: UndoToast(
          controller: _undoToastController,
          child: IndexedStack(
            index: _tab.index,
            children: <Widget>[
              DashboardTab(
                transactions: _transactions,
                months: _dashboardMonths,
                includeCredits: _filters.includeCredits,
                monthChoices: monthOptions(
                  _transactions,
                  current: _currentMonth,
                  keep: _dashboardMonths,
                  includeCredits: _filters.includeCredits,
                ),
                currentMonth: _currentMonth,
                money: _money,
                loading: _loading,
                onMonthsChanged: (Set<YearMonth> m) =>
                    setState(() => _dashboardMonths = m),
                onRefresh: _onPullToRefresh,
              ),
              TransactionsTab(
                entries: view.visible,
                filters: view.filters,
                sort: _sort,
                monthChoices: view.months,
                currentMonth: _currentMonth,
                categoryChoices: view.categories,
                merchantChoices: view.merchants,
                paymentTypeChoices: view.paymentTypes,
                money: _money,
                dateFormat: _dateFormat,
                loading: _loading,
                // The list can be empty because the ledger is, or because the
                // filters excluded everything — two different things to say.
                ledgerIsEmpty: _transactions.isEmpty,
                selected: _selected,
                onFiltersChanged: (LedgerFilters f) =>
                    setState(() => _filters = f),
                onSortChanged: (LedgerSort s) => setState(() => _sort = s),
                onRefresh: _onPullToRefresh,
                onTap: _openTransaction,
                onToggleSelected: _toggleSelected,
                onDelete: (ExpenseTxn txn) => _delete(<ExpenseTxn>[txn]),
                onAddTransaction: _openAddTransaction,
              ),
              BudgetsTab(
                transactions: _transactions,
                categories: _categories,
                targetMonth: _budgetMonth,
                currentMonth: _currentMonth,
                money: _money,
                loading: _loading,
                onMonthChanged: (YearMonth m) => setState(() => _budgetMonth = m),
                onRefresh: _onPullToRefresh,
                onSetBudget: _setCategoryBudget,
                onViewCategoryTransactions: _viewCategoryTransactions,
              ),
              // Not const any more, and it needs the callback: a sync applies
              // edits made in a browser, so Settings can now change the ledger.
              // IndexedStack keeps this alive, so relying on the leaving-Settings
              // reload alone would leave stale rows on screen until then.
              SettingsScreen(onChanged: _load),
            ],
          ),
        ),
        // The add button sits at the right end of the bar, so adding is one
        // tap from every tab rather than only from the ledger. It is hidden
        // while rows are selected, as the old add button was.
        bottomNavigationBar: ShellNavBar(
          selectedIndex: _tab.index,
          onSelected: (int i) => _selectTab(HomeTab.values[i]),
          onAdd: selecting ? null : _openAddTransaction,
          items: <ShellNavItem>[
            for (final HomeTab tab in HomeTab.values)
              ShellNavItem(label: tab.label, icon: tab.icon),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// TRANSACTION ACTIONS — everything one row can be told to do
// ---------------------------------------------------------------------------
