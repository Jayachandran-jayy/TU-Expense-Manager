import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/mobile/widgets/shell_nav_bar.dart';
import 'package:tu_expense_tracker/src/ui_shared/app_icon.dart';

void main() {
  testWidgets('tabs sit either side of the add button and report taps',
      (WidgetTester tester) async {
    final List<int> selected = <int>[];
    int adds = 0;
    const List<ShellNavItem> items = <ShellNavItem>[
      ShellNavItem(label: 'Dashboard', icon: HugeIcons.strokeRoundedHome01),
      ShellNavItem(label: 'Transactions', icon: HugeIcons.strokeRoundedInvoice01),
      ShellNavItem(label: 'Budgets', icon: HugeIcons.strokeRoundedPieChart),
      ShellNavItem(label: 'Settings', icon: HugeIcons.strokeRoundedSettings01),
    ];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        bottomNavigationBar: ShellNavBar(
          items: items,
          selectedIndex: 1,
          onSelected: selected.add,
          onAdd: () => adds++,
        ),
      ),
    ));

    // The add button is its own circle, to the right of every tab.
    final double lastTab = tester.getCenter(find.byTooltip('Settings')).dx;
    final double add = tester.getCenter(find.byTooltip('Add transaction')).dx;
    expect(add > lastTab, isTrue);
    final Size addSize = tester.getSize(find.byTooltip('Add transaction'));
    expect(addSize.width, addSize.height);

    // One outline glyph per tab, plus the add button's.
    expect(find.byType(AppIcon), findsNWidgets(5));

    await tester.tap(find.byTooltip('Budgets'));
    await tester.tap(find.byTooltip('Add transaction'));
    expect(selected, <int>[2]);
    expect(adds, 1);

    // Labels are hidden visually but still announced, with selection state.
    expect(
      tester.getSemantics(find.byTooltip('Transactions')),
      matchesSemantics(
        label: 'Transactions',
        isSelected: true,
        hasSelectedState: true,
        isButton: true,
        hasTapAction: true,
      ),
    );
  });

  testWidgets('without onAdd there is no add button', (WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        bottomNavigationBar: ShellNavBar(
          items: const <ShellNavItem>[
            ShellNavItem(label: 'Dashboard', icon: HugeIcons.strokeRoundedHome01),
            ShellNavItem(label: 'Settings', icon: HugeIcons.strokeRoundedSettings01),
          ],
          selectedIndex: 0,
          onSelected: (_) {},
          onAdd: null,
        ),
      ),
    ));

    expect(find.byTooltip('Add transaction'), findsNothing);
    expect(find.byTooltip('Settings'), findsOneWidget);
  });
}
