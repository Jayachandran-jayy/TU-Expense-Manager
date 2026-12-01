/// Adding a transaction manually — for cash entries and offline logging.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../../core/constants.dart';
import '../../core/models.dart';
import '../../core/parser.dart';
import '../../core/splits.dart';
import '../../ui_shared/currency_controller.dart';
import '../../ui_shared/formats.dart';
import '../../ui_shared/palette.dart';
import '../database.dart';
import '../../ui_shared/app_icon.dart';

RegExp _amountPattern(int displayDecimals) => displayDecimals > 0
    ? RegExp(r'^\d*\.?\d{0,' '$displayDecimals}')
    : RegExp(r'^\d*');

/// An editable line in the split builder of [AddTransactionScreen].
class _ManualSplitLine {
  _ManualSplitLine({this.category, double? amount})
      : controller = TextEditingController(
          text: amount == null || amount == 0 ? '' : _plain(amount),
        );

  static String _plain(double v) => v.toStringAsFixed(2);

  ExpenseCategory? category;
  final TextEditingController controller;

  double get amount => double.tryParse(controller.text.trim()) ?? 0;
  set amount(double v) => controller.text = _plain(v);

  void dispose() => controller.dispose();
}

/// Screen for manually creating and inserting a transaction into the ledger.
class AddTransactionScreen extends StatefulWidget {
  const AddTransactionScreen({
    super.key,
    required this.categories,
    this.merchants = const <String>[],
    this.paymentTypes = const <String>[],
    this.initialSmsBody,
    this.initialAmount,
    this.initialMerchant,
    this.initialPaymentType,
    this.initialDate,
    this.initialNotes,
    this.initialDirection,
    this.existingTxn,
  });

  final List<ExpenseCategory> categories;
  final List<String> merchants;

  /// Every card and account the ledger has already seen (from parsed SMS as
  /// well as earlier manual entries), so a real saved card can be picked
  /// instead of just the five generic payment methods.
  final List<String> paymentTypes;
  final String? initialSmsBody;
  final double? initialAmount;
  final String? initialMerchant;
  final String? initialPaymentType;
  final DateTime? initialDate;
  final String? initialNotes;
  final TxnDirection? initialDirection;
  final ExpenseTxn? existingTxn;

  @override
  State<AddTransactionScreen> createState() => _AddTransactionScreenState();
}

class _AddTransactionScreenState extends State<AddTransactionScreen> {
  /// The five methods every install has, before anything has been synced.
  static const List<String> _basePaymentTypes = <String>[
    'Cash',
    'UPI',
    'Debit Card',
    'Credit Card',
    'Other',
  ];

  final List<String> _addedPaymentTypes = <String>[];

  /// The base methods, plus every real card or account the ledger has
  /// already seen (see [AddTransactionScreen.paymentTypes]) that isn't one of
  /// them already — alphabetical, so a growing list of cards stays scannable.
  List<String> get _paymentTypeChoices {
    final Set<String> all = <String>{
      ..._basePaymentTypes,
      ...widget.paymentTypes,
      ..._addedPaymentTypes,
    };
    final List<String> extra = all
        .where((String t) => !_basePaymentTypes.contains(t))
        .toList()
      ..sort();
    return <String>[..._basePaymentTypes, ...extra];
  }

  final _formKey = GlobalKey<FormState>();
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  NumberFormat get _money => appMoneyFormat();
  final DateFormat _dateFormat = DateFormat('EEE, d MMM yyyy');
  final DateFormat _timeFormat = DateFormat('h:mm a');

  late List<ExpenseCategory> _allCategories;
  late List<String> _allMerchants;

  String? _selectedMerchant;
  ExpenseCategory? _selectedCategory;
  DateTime _selectedDate = DateTime.now();
  String _paymentType = 'Cash';
  late TxnDirection _direction;
  bool _isSplit = false;
  late List<_ManualSplitLine> _splitLines;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _direction = widget.initialDirection ?? TxnDirection.debit;
    _allCategories = List<ExpenseCategory>.of(widget.categories);
    _allMerchants = List<String>.of(widget.merchants);

    // Default category to Uncategorized if available, or first non-empty category.
    _selectedCategory = _allCategories
            .where((ExpenseCategory c) => c.name != kUncategorized)
            .firstOrNull ??
        _allCategories.firstOrNull;

    _splitLines = <_ManualSplitLine>[
      _ManualSplitLine(category: _selectedCategory),
      _ManualSplitLine(),
    ];

    if (widget.initialAmount != null) {
      _amountController.text = widget.initialAmount!.toStringAsFixed(2);
    }
    if (widget.initialMerchant != null && widget.initialMerchant!.isNotEmpty) {
      _selectedMerchant = widget.initialMerchant;
      _lookupMerchantDefault(widget.initialMerchant!);
    }
    if (widget.initialPaymentType != null &&
        widget.initialPaymentType!.isNotEmpty) {
      final instrument = widget.initialPaymentType!;
      if (!_addedPaymentTypes.contains(instrument) &&
          !_basePaymentTypes.contains(instrument) &&
          !widget.paymentTypes.contains(instrument)) {
        _addedPaymentTypes.add(instrument);
      }
      _paymentType = instrument;
    }
    if (widget.initialDate != null) {
      _selectedDate = widget.initialDate!;
    }
    if (widget.initialNotes != null && widget.initialNotes!.isNotEmpty) {
      _notesController.text = widget.initialNotes!;
    }

    if (widget.existingTxn case final ExpenseTxn existing) {
      _direction = existing.direction;
      _amountController.text = existing.amount.toStringAsFixed(2);
      _selectedMerchant = existing.merchant;
      _selectedDate = existing.date;
      _notesController.text = existing.note;
      final instrument = existing.paymentType;
      if (!_addedPaymentTypes.contains(instrument) &&
          !_basePaymentTypes.contains(instrument) &&
          !widget.paymentTypes.contains(instrument)) {
        _addedPaymentTypes.add(instrument);
      }
      _paymentType = instrument;
      _selectedCategory = _allCategories
              .where((c) => c.id == existing.categoryId)
              .firstOrNull ??
          _allCategories.firstOrNull;

      if (existing.isSplit) {
        _isSplit = true;
        _splitLines = existing.splits.map((s) {
          final cat = _allCategories.where((c) => c.id == s.categoryId).firstOrNull ??
              ExpenseCategory(id: s.categoryId, name: s.categoryName);
          return _ManualSplitLine(category: cat, amount: s.amount);
        }).toList();
        if (_splitLines.length < 2) {
          _splitLines.add(_ManualSplitLine());
        }
      }
    }

    // From the unadded-SMS inbox: the message failed a full parse, but the
    // amount, payment method, merchant, and date/time alone are often still readable.
    if (widget.initialSmsBody case final String body) {
      if (widget.initialAmount == null) {
        final double? amount = SmsParser.extractAmountOnly(body);
        if (amount != null) _amountController.text = amount.toStringAsFixed(2);
      }

      if (widget.initialPaymentType == null ||
          widget.initialPaymentType!.isEmpty) {
        final String? instrument = SmsParser.extractInstrumentOnly(body);
        if (instrument != null && instrument.isNotEmpty) {
          if (!_addedPaymentTypes.contains(instrument) &&
              !_basePaymentTypes.contains(instrument) &&
              !widget.paymentTypes.contains(instrument)) {
            _addedPaymentTypes.add(instrument);
          }
          _paymentType = instrument;
        }
      }

      if (_selectedMerchant == null || _selectedMerchant!.isEmpty) {
        final merchant = SmsParser.extractMerchantOnly(body);
        if (merchant != null && merchant.isNotEmpty) {
          _selectedMerchant = merchant;
          _lookupMerchantDefault(merchant);
        }
      }

      if (widget.initialDate == null) {
        final date = SmsParser.extractDateOnly(body, receivedAt: widget.initialDate);
        if (date != null) {
          _selectedDate = date;
        }
      }
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _notesController.dispose();
    for (final line in _splitLines) {
      line.dispose();
    }
    super.dispose();
  }

  double get _totalAmount =>
      double.tryParse(_amountController.text.trim()) ?? 0.0;

  List<double> get _splitAmounts =>
      _splitLines.map((_ManualSplitLine l) => l.amount).toList();

  double get _allocatedAmount =>
      _splitAmounts.fold<double>(0, (double sum, double a) => sum + a);

  double get _unallocatedAmount => unallocated(_splitAmounts, _totalAmount);

  bool get _isSplitValid =>
      _splitLines.every((_ManualSplitLine l) => l.category != null && l.amount > 0) &&
      isBalanced(_splitAmounts, _totalAmount);

  void _autoBalanceSplits() {
    if (_splitLines.isEmpty || _totalAmount <= 0) return;
    final next = withRemainderInLast(_splitAmounts, _totalAmount);
    setState(() {
      _splitLines.last.amount = next.last > 0 ? next.last : 0;
    });
  }

  /// Rewrites the last split line to the remaining balance. Called after any edit
  /// to a row above it — editing the last row itself is left alone so it can be
  /// corrected by hand even if that leaves the split unbalanced.
  void _rebalanceSplits({required int editedIndex}) {
    if (editedIndex == _splitLines.length - 1 || _totalAmount <= 0) {
      setState(() {});
      return;
    }
    _autoBalanceSplits();
  }

  Future<void> _pickDate() async {
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _selectedDate.hour,
        _selectedDate.minute,
        _selectedDate.second,
      );
    });
  }

  Future<void> _pickTime() async {
    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_selectedDate),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _selectedDate = DateTime(
        _selectedDate.year,
        _selectedDate.month,
        _selectedDate.day,
        picked.hour,
        picked.minute,
      );
    });
  }

  Future<void> _pickMerchant() async {
    final String? chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _MerchantSearchSheet(
        merchants: _allMerchants,
        selected: _selectedMerchant,
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _selectedMerchant = chosen;
      if (!_allMerchants.any((String m) => m.toLowerCase() == chosen.toLowerCase())) {
        _allMerchants.add(chosen);
      }
    });

    // Check if this merchant has a known default category in merchant_mappings
    _lookupMerchantDefault(chosen);
  }

  Future<void> _lookupMerchantDefault(String merchantName) async {
    try {
      final db = await AppDatabase.instance.database;
      final mappings = await db.query(
        'merchant_mappings',
        columns: <String>['category_id'],
        where: 'merchant_name = ? COLLATE NOCASE',
        whereArgs: <Object?>[merchantName],
        limit: 1,
      );
      if (mappings.isNotEmpty && mounted) {
        final catId = mappings.first['category_id'] as int;
        final matched = _allCategories
            .where((ExpenseCategory c) => c.id == catId)
            .firstOrNull;
        if (matched != null) {
          setState(() => _selectedCategory = matched);
        }
      }
    } catch (_) {
      // Best effort lookup; ignore lookup failure
    }
  }

  Future<void> _pickCategory() async {
    final ExpenseCategory? chosen =
        await showModalBottomSheet<ExpenseCategory>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _CategorySearchSheet(
        categories: _allCategories,
        selected: _selectedCategory,
        onCategoryCreated: (ExpenseCategory newCat) {
          if (!_allCategories.any((c) => c.id == newCat.id)) {
            setState(() => _allCategories.add(newCat));
          }
        },
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _selectedCategory = chosen;
      if (_splitLines.isNotEmpty && _splitLines.first.amount == 0) {
        _splitLines.first.category = chosen;
      }
    });
  }

  Future<void> _pickCategoryForSplitLine(_ManualSplitLine line) async {
    final ExpenseCategory? chosen =
        await showModalBottomSheet<ExpenseCategory>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => _CategorySearchSheet(
        categories: _allCategories,
        selected: line.category,
        onCategoryCreated: (ExpenseCategory newCat) {
          if (!_allCategories.any((c) => c.id == newCat.id)) {
            setState(() => _allCategories.add(newCat));
          }
        },
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => line.category = chosen);
  }

  void _addSplitLine() {
    setState(() {
      final double remainder = _unallocatedAmount;
      _splitLines.add(
        _ManualSplitLine(
          amount: remainder > 0 ? remainder : 0,
        ),
      );
    });
  }

  void _removeSplitLine(int index) {
    if (_splitLines.length <= 2) return;
    setState(() {
      _splitLines.removeAt(index).dispose();
      _autoBalanceSplits();
    });
  }

  Future<void> _save() async {
    if (_saving) return;

    if (_selectedMerchant == null || _selectedMerchant!.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter or select a merchant name')),
      );
      return;
    }

    if (!_formKey.currentState!.validate()) return;

    final double amount = _totalAmount;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid amount greater than 0')),
      );
      return;
    }

    if (_isSplit) {
      if (!_isSplitValid) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _splitLines.any((l) => l.category == null || l.amount <= 0)
                  ? 'All split lines must have a category and amount > 0'
                  : 'Split amounts must equal the total amount (${_money.format(amount)})',
            ),
          ),
        );
        return;
      }
    } else {
      if (_selectedCategory == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Please select a category')),
        );
        return;
      }
    }

    setState(() => _saving = true);

    try {
      final List<TxnSplit> splits = _isSplit
          ? _splitLines
              .map((_ManualSplitLine l) => TxnSplit(
                    categoryId: l.category!.id,
                    categoryName: l.category!.name,
                    amount: l.amount,
                  ))
              .toList()
          : const <TxnSplit>[];

      if (widget.existingTxn case final ExpenseTxn existing) {
        await AppDatabase.instance.updateTransaction(
          id: existing.id,
          amount: amount,
          merchant: _selectedMerchant!,
          date: _selectedDate,
          categoryId: _isSplit ? _splitLines.first.category!.id : _selectedCategory!.id,
          paymentType: _paymentType,
          direction: _direction,
          reference: existing.reference,
          note: _notesController.text.trim(),
          splits: splits,
        );

        if (!mounted) return;

        if (!_basePaymentTypes.contains(_paymentType)) {
          await AppDatabase.instance.addPaymentMethod(_paymentType);
          if (!mounted) return;
        }
        Navigator.pop(context, true);
        return;
      }

      final int id = await AppDatabase.instance.insertManualTransaction(
        amount: amount,
        merchant: _selectedMerchant!,
        date: _selectedDate,
        categoryId: _isSplit ? _splitLines.first.category!.id : _selectedCategory!.id,
        paymentType: _paymentType,
        direction: _direction,
        note: _notesController.text.trim(),
        splits: splits,
      );

      if (!mounted) return;

      if (id > 0) {
        if (!_basePaymentTypes.contains(_paymentType)) {
          await AppDatabase.instance.addPaymentMethod(_paymentType);
          if (!mounted) return;
        }
        Navigator.pop(context, true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not save transaction: duplicate entry found.'),
          ),
        );
        setState(() => _saving = false);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error saving transaction: $e')),
        );
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _addNewPaymentMethod() async {
    final TextEditingController nameController = TextEditingController();
    final String? newName = await showDialog<String>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Add Payment Method'),
          content: TextField(
            controller: nameController,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name (e.g. Chase Sapphire)',
            ),
            onSubmitted: (value) => Navigator.pop(context, value.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, nameController.text.trim()),
              child: const Text('Add'),
            ),
          ],
        );
      },
    );
    if (newName != null && newName.isNotEmpty) {
      await AppDatabase.instance.addPaymentMethod(newName);
      setState(() {
        _addedPaymentTypes.add(newName);
        _paymentType = newName;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final profile = CurrencyController.instance.profile;
    final displayDecimals = profile.displayDecimals;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existingTxn != null ? 'Edit Transaction' : 'Add Transaction'),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const AppIcon(HugeIcons.strokeRoundedTick02, size: 18),
              label: const Text('Save'),
            ),
          ),
        ],
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: <Widget>[
            // Direction Selector: Expense vs Income / Refund
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: SegmentedButton<TxnDirection>(
                segments: const <ButtonSegment<TxnDirection>>[
                  ButtonSegment<TxnDirection>(
                    value: TxnDirection.debit,
                    label: Text('Expense'),
                    icon: AppIcon(HugeIcons.strokeRoundedArrowUp02, size: 16),
                  ),
                  ButtonSegment<TxnDirection>(
                    value: TxnDirection.credit,
                    label: Text('Income / Refund'),
                    icon: AppIcon(HugeIcons.strokeRoundedArrowDown02, size: 16),
                  ),
                ],
                selected: <TxnDirection>{_direction},
                onSelectionChanged: (Set<TxnDirection> newSelection) {
                  setState(() => _direction = newSelection.first);
                },
              ),
            ),

            // 1. AMOUNT FIELD
            Card(
              elevation: 0,
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(
                  color: colorScheme.outlineVariant.withValues(alpha: 0.7),
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      'Amount',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _amountController,
                      keyboardType: TextInputType.numberWithOptions(
                        decimal: displayDecimals > 0,
                      ),
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.allow(
                          _amountPattern(displayDecimals),
                        ),
                      ],
                      autofocus: true,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colorScheme.primary,
                      ),
                      decoration: InputDecoration(
                        // Clear of the field's rounded edge, and a gap before
                        // the digits.
                        prefixIcon: Padding(
                          padding: const EdgeInsets.only(left: 20, right: 12),
                          child: Text(
                            profile.symbol,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: colorScheme.primary,
                            ),
                          ),
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 0,
                          minHeight: 0,
                        ),
                        border: InputBorder.none,
                        hintText: displayDecimals > 0 ? '0.00' : '0',
                        hintStyle: theme.textTheme.headlineMedium?.copyWith(
                          color: colorScheme.outline.withValues(alpha: 0.5),
                        ),
                      ),
                      validator: (String? value) {
                        if (value == null || value.trim().isEmpty) {
                          return 'Enter an amount';
                        }
                        final parsed = double.tryParse(value.trim());
                        if (parsed == null || parsed <= 0) {
                          return 'Enter a positive amount';
                        }
                        return null;
                      },
                      onChanged: (String val) {
                        if (_isSplit) {
                          _autoBalanceSplits();
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // 2. MERCHANT NAME (Searchable dropdown with Add New)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              leading: AppIcon(HugeIcons.strokeRoundedStore01, color: colorScheme.primary),
              title: Text(
                _selectedMerchant != null && _selectedMerchant!.isNotEmpty
                    ? _selectedMerchant!
                    : 'Select or add merchant',
                style: _selectedMerchant != null && _selectedMerchant!.isNotEmpty
                    ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)
                    : theme.textTheme.titleMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
              ),
              subtitle: Text(
                'Merchant / Payee',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              trailing: const AppIcon(HugeIcons.strokeRoundedArrowDown01),
              onTap: _pickMerchant,
            ),
            const SizedBox(height: 16),

            // 3. DATE & TIME PICKER (Defaults to current, editable)
            Row(
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 2,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    leading: AppIcon(
                      HugeIcons.strokeRoundedCalendar01,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    title: Text(
                      _dateFormat.format(_selectedDate),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: const Text('Date'),
                    onTap: _pickDate,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 2,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    leading: AppIcon(
                      HugeIcons.strokeRoundedClock01,
                      size: 20,
                      color: colorScheme.primary,
                    ),
                    title: Text(
                      _timeFormat.format(_selectedDate),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    subtitle: const Text('Time'),
                    onTap: _pickTime,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // 4. PAYMENT TYPE (Defaults to Cash)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Payment Method',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    ..._paymentTypeChoices.map((String type) {
                      final isSelected = _paymentType == type;
                      return ChoiceChip(
                        label: Text(type),
                        selected: isSelected,
                        avatar: isSelected
                            ? const AppIcon(HugeIcons.strokeRoundedTick02, size: 16)
                            : AppIcon(
                                type == 'Cash'
                                    ? HugeIcons.strokeRoundedMoney03
                                    : type == 'UPI'
                                        ? HugeIcons.strokeRoundedQrCode
                                        : HugeIcons.strokeRoundedCreditCard,
                                size: 16,
                              ),
                        onSelected: (bool selected) {
                          if (selected) setState(() => _paymentType = type);
                        },
                      );
                    }),
                    ActionChip(
                      label: const Text('+ Add new'),
                      onPressed: _addNewPaymentMethod,
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),

            // 5. CATEGORY & SPLIT SECTION
            Card(
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: colorScheme.outlineVariant),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            AppIcon(
                              HugeIcons.strokeRoundedSplit,
                              size: 20,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Split Transaction',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        Switch(
                          value: _isSplit,
                          onChanged: (bool val) {
                            setState(() {
                              _isSplit = val;
                              if (val) {
                                if (_splitLines.isNotEmpty &&
                                    _splitLines.first.category == null) {
                                  _splitLines.first.category = _selectedCategory;
                                }
                                _autoBalanceSplits();
                              }
                            });
                          },
                        ),
                      ],
                    ),
                    if (!_isSplit) ...<Widget>[
                      const Divider(height: 20),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: _selectedCategory != null
                            ? CategoryAvatar(
                                category: _selectedCategory!.name,
                                explicitIcon: _selectedCategory!.icon,
                                size: 36,
                                fontSize: 18,
                                iconSize: 18,
                                borderRadius: 10,
                              )
                            : AppIcon(HugeIcons.strokeRoundedDashboardSquare01, color: colorScheme.primary),
                        title: Text(
                          _selectedCategory?.name ?? 'Select category',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: const Text('Category'),
                        trailing: const AppIcon(HugeIcons.strokeRoundedArrowDown01),
                        onTap: _pickCategory,
                      ),
                    ] else ...<Widget>[
                      const Divider(height: 20),
                      Text(
                        'Divide the total amount across multiple categories:',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (int i = 0; i < _splitLines.length; i++) ...<Widget>[
                        _buildSplitRow(i, theme, colorScheme),
                        const SizedBox(height: 8),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          OutlinedButton.icon(
                            onPressed: _addSplitLine,
                            icon: const AppIcon(HugeIcons.strokeRoundedAdd01, size: 18),
                            label: const Text('Add split line'),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            onPressed: _autoBalanceSplits,
                            icon: const AppIcon(HugeIcons.strokeRoundedBalanceScale, size: 18),
                            label: const Text('Auto-balance'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _isSplitValid
                              ? colorScheme.primaryContainer.withValues(alpha: 0.3)
                              : colorScheme.errorContainer.withValues(alpha: 0.3),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: <Widget>[
                            AppIcon(
                              _isSplitValid
                                  ? HugeIcons.strokeRoundedCheckmarkCircle02
                                  : HugeIcons.strokeRoundedInformationCircle,
                              size: 18,
                              color: _isSplitValid
                                  ? colorScheme.primary
                                  : colorScheme.error,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _isSplitValid
                                    ? 'Balanced: ${_money.format(_allocatedAmount)} of ${_money.format(_totalAmount)}'
                                    : 'Allocated ${_money.format(_allocatedAmount)} of ${_money.format(_totalAmount)} (Difference: ${_money.format(_unallocatedAmount.abs())})',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: _isSplitValid
                                      ? colorScheme.primary
                                      : colorScheme.error,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // 6. NOTES FIELD
            TextFormField(
              controller: _notesController,
              maxLines: 2,
              maxLength: kNoteMaxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                prefixIcon: const AppIcon(HugeIcons.strokeRoundedNote),
                labelText: 'Notes (optional)',
                hintText: 'What was this expense for?',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 32),

            // 7. SAVE BUTTON
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const AppIcon(HugeIcons.strokeRoundedTick02),
              label: Text(
                _saving
                    ? 'Saving...'
                    : (widget.existingTxn != null
                        ? 'Update Transaction'
                        : 'Add Transaction'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _buildSplitRow(int index, ThemeData theme, ColorScheme colorScheme) {
    final line = _splitLines[index];
    final profile = CurrencyController.instance.profile;
    final displayDecimals = profile.displayDecimals;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 3,
            child: InkWell(
              onTap: () => _pickCategoryForSplitLine(line),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Row(
                  children: <Widget>[
                    if (line.category != null)
                      CategoryAvatar(
                        category: line.category!.name,
                        explicitIcon: line.category!.icon,
                        size: 24,
                        fontSize: 14,
                        iconSize: 14,
                        borderRadius: 6,
                      )
                    else
                      AppIcon(
                        HugeIcons.strokeRoundedDashboardSquare01,
                        size: 18,
                        color: colorScheme.primary,
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        line.category?.name ?? 'Pick category',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: line.category != null
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: line.category != null
                              ? colorScheme.onSurface
                              : colorScheme.onSurfaceVariant,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const AppIcon(HugeIcons.strokeRoundedArrowDown01, size: 18),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: TextField(
              controller: line.controller,
              keyboardType: TextInputType.numberWithOptions(
                decimal: displayDecimals > 0,
              ),
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.allow(
                  _amountPattern(displayDecimals),
                ),
              ],
              decoration: InputDecoration(
                isDense: true,
                prefixText: profile.symbol,
                border: const OutlineInputBorder(),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
              ),
              onChanged: (_) => _rebalanceSplits(editedIndex: index),
            ),
          ),
          if (_splitLines.length > 2) ...<Widget>[
            const SizedBox(width: 4),
            IconButton(
              icon: const AppIcon(HugeIcons.strokeRoundedDelete02, size: 20),
              color: colorScheme.error,
              tooltip: 'Remove split line',
              onPressed: () => _removeSplitLine(index),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// MERCHANT SEARCHABLE DROPDOWN SHEET
// ---------------------------------------------------------------------------

class _MerchantSearchSheet extends StatefulWidget {
  const _MerchantSearchSheet({
    required this.merchants,
    this.selected,
  });

  final List<String> merchants;
  final String? selected;

  @override
  State<_MerchantSearchSheet> createState() => _MerchantSearchSheetState();
}

class _MerchantSearchSheetState extends State<_MerchantSearchSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final cleanQuery = _query.trim();

    final filtered = widget.merchants
        .where((String m) => m.toLowerCase().contains(cleanQuery.toLowerCase()))
        .toList();

    final bool exactMatch = widget.merchants.any(
      (String m) => m.toLowerCase() == cleanQuery.toLowerCase(),
    );

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (BuildContext sheetContext, ScrollController scrollController) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Select Merchant', style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const AppIcon(HugeIcons.strokeRoundedSearch01),
                  hintText: 'Search or add merchant...',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const AppIcon(HugeIcons.strokeRoundedCancel01),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                ),
                onChanged: (String val) => setState(() => _query = val),
              ),
              const SizedBox(height: 12),
              if (cleanQuery.isNotEmpty && !exactMatch) ...<Widget>[
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colorScheme.primary),
                  ),
                  tileColor: colorScheme.primaryContainer.withValues(alpha: 0.3),
                  leading: AppIcon(HugeIcons.strokeRoundedAddCircle, color: colorScheme.primary),
                  title: Text(
                    'Add "$cleanQuery"',
                    style: TextStyle(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: const Text('New merchant'),
                  onTap: () => Navigator.pop(sheetContext, cleanQuery),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              AppIcon(
                                HugeIcons.strokeRoundedStore01,
                                size: 48,
                                color: colorScheme.outline,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                cleanQuery.isEmpty
                                    ? 'No merchants recorded yet.'
                                    : 'No existing merchant matching "$cleanQuery"',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (cleanQuery.isNotEmpty && !exactMatch) ...<Widget>[
                                const SizedBox(height: 16),
                                FilledButton.icon(
                                  onPressed: () =>
                                      Navigator.pop(sheetContext, cleanQuery),
                                  icon: const AppIcon(HugeIcons.strokeRoundedAdd01),
                                  label: Text('Use "$cleanQuery"'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: filtered.length,
                        itemBuilder: (BuildContext ctx, int index) {
                          final merchant = filtered[index];
                          final isSelected = merchant == widget.selected;
                          return ListTile(
                            leading: const AppIcon(HugeIcons.strokeRoundedStore01),
                            title: Text(merchant),
                            trailing: isSelected
                                ? AppIcon(HugeIcons.strokeRoundedTick02, color: colorScheme.primary)
                                : null,
                            selected: isSelected,
                            onTap: () => Navigator.pop(sheetContext, merchant),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// CATEGORY SEARCHABLE DROPDOWN SHEET
// ---------------------------------------------------------------------------

class _CategorySearchSheet extends StatefulWidget {
  const _CategorySearchSheet({
    required this.categories,
    this.selected,
    required this.onCategoryCreated,
  });

  final List<ExpenseCategory> categories;
  final ExpenseCategory? selected;
  final ValueChanged<ExpenseCategory> onCategoryCreated;

  @override
  State<_CategorySearchSheet> createState() => _CategorySearchSheetState();
}

class _CategorySearchSheetState extends State<_CategorySearchSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  bool _creating = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _createAndSelect(String name) async {
    final clean = name.trim();
    if (clean.isEmpty || _creating) return;
    setState(() => _creating = true);
    try {
      final ExpenseCategory category = await AppDatabase.instance
          .addCategory(clean, icon: suggestCategoryEmoji(clean));
      widget.onCategoryCreated(category);
      if (mounted) Navigator.pop(context, category);
    } catch (_) {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final cleanQuery = _query.trim();

    final filtered = widget.categories
        .where((ExpenseCategory c) =>
            c.name.toLowerCase().contains(cleanQuery.toLowerCase()) &&
            c.name != kUncategorized)
        .toList();

    final bool exactMatch = widget.categories.any(
      (ExpenseCategory c) => c.name.toLowerCase() == cleanQuery.toLowerCase(),
    );

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (BuildContext sheetContext, ScrollController scrollController) {
        return Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom + 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('Select Category', style: theme.textTheme.titleLarge),
              const SizedBox(height: 12),
              TextField(
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  prefixIcon: const AppIcon(HugeIcons.strokeRoundedSearch01),
                  hintText: 'Search or add category...',
                  isDense: true,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const AppIcon(HugeIcons.strokeRoundedCancel01),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                ),
                onChanged: (String val) => setState(() => _query = val),
              ),
              const SizedBox(height: 12),
              if (cleanQuery.isNotEmpty && !exactMatch) ...<Widget>[
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: colorScheme.primary),
                  ),
                  tileColor: colorScheme.primaryContainer.withValues(alpha: 0.3),
                  leading: _creating
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : AppIcon(HugeIcons.strokeRoundedAddCircle, color: colorScheme.primary),
                  title: Text(
                    'Add "$cleanQuery"',
                    style: TextStyle(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  subtitle: const Text('Create and select new category'),
                  onTap: _creating ? null : () => _createAndSelect(cleanQuery),
                ),
                const SizedBox(height: 8),
              ],
              Expanded(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              AppIcon(
                                HugeIcons.strokeRoundedDashboardSquare01,
                                size: 48,
                                color: colorScheme.outline,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                cleanQuery.isEmpty
                                    ? 'No categories available'
                                    : 'No categories matching "$cleanQuery"',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                              if (cleanQuery.isNotEmpty && !exactMatch) ...<Widget>[
                                const SizedBox(height: 16),
                                FilledButton.icon(
                                  onPressed: _creating
                                      ? null
                                      : () => _createAndSelect(cleanQuery),
                                  icon: const AppIcon(HugeIcons.strokeRoundedAdd01),
                                  label: Text('Add "$cleanQuery"'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: filtered.length,
                        itemBuilder: (BuildContext ctx, int index) {
                          final category = filtered[index];
                          final isSelected = category.id == widget.selected?.id;
                          return ListTile(
                            leading: CategoryAvatar(
                              category: category.name,
                              explicitIcon: category.icon,
                              size: 36,
                              fontSize: 18,
                              iconSize: 18,
                              borderRadius: 10,
                            ),
                            title: Text(
                              category.name,
                              style: const TextStyle(fontWeight: FontWeight.w500),
                            ),
                            trailing: isSelected
                                ? AppIcon(HugeIcons.strokeRoundedTick02, color: colorScheme.primary)
                                : null,
                            selected: isSelected,
                            onTap: () => Navigator.pop(sheetContext, category),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
