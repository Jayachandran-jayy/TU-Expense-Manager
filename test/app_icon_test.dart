import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:tu_expense_tracker/src/ui_shared/app_icon.dart';

void main() {
  testWidgets('keeps its size inside a slot that forces a bigger box',
      (WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: TextField(
          decoration: InputDecoration(
            prefixIcon: AppIcon(HugeIcons.strokeRoundedSearch01),
          ),
        ),
      ),
    ));

    // The prefix slot is at least 48x48 and themes its icons at 24; the
    // glyph stays at the themed-icon cap instead.
    expect(
      tester.getSize(find.byType(HugeIcon)),
      const Size.square(kMaxThemedIconSize),
    );
  });

  testWidgets('takes its size from the surrounding IconTheme',
      (WidgetTester tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: IconTheme(
        data: IconThemeData(size: 18),
        child: Center(child: AppIcon(HugeIcons.strokeRoundedHome01)),
      ),
    ));

    expect(tester.getSize(find.byType(HugeIcon)), const Size.square(18));
  });

  testWidgets('an explicit size is always honoured',
      (WidgetTester tester) async {
    await tester.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(child: AppIcon(HugeIcons.strokeRoundedHome01, size: 64)),
    ));

    expect(tester.getSize(find.byType(HugeIcon)), const Size.square(64));
  });
}
