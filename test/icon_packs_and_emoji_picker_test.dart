// VM only: The settings screen and app shell it drives are mobile-only (dart:io).
@TestOn('vm')
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/main.dart';
import 'package:tu_expense_tracker/src/ui_shared/emoji_picker_sheet.dart';
import 'package:tu_expense_tracker/src/ui_shared/app_icon.dart';
import 'support/icon_finders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  PackageInfo.setMockInitialValues(
    appName: 'TU Expense Tracker',
    packageName: 'com.tu.expense.manager',
    version: '1.0.0',
    buildNumber: '1',
    buildSignature: '',
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('Icon Pack Models and Persistence', () {
    test('AppIconPack parsing and properties', () {
      expect(AppIconPack.fromName('emojis'), AppIconPack.emojis);
      expect(AppIconPack.fromName('outlined'), AppIconPack.outlined);
      // The old filled pack drew the same icons as outlined and was removed.
      expect(AppIconPack.fromName('filled'), AppIconPack.outlined);
      expect(AppIconPack.fromName('unknown'), AppIconPack.outlined);

      expect(AppIconPack.emojis.label, 'Vibrant Emojis');
      expect(AppIconPack.outlined.label, 'Minimalist Outlined');
    });

    test('ThemeController updates and notifies on icon pack change', () async {
      final controller = ThemeController.instance;
      await controller.setIconPack(AppIconPack.emojis);
      expect(controller.appIconPack, AppIconPack.emojis);

      bool notified = false;
      controller.addListener(() {
        notified = true;
      });

      await controller.setIconPack(AppIconPack.outlined);
      expect(controller.appIconPack, AppIconPack.outlined);
      expect(notified, isTrue);
    });
  });

  group('Category Vector Icons & CategoryAvatar', () {
    test('categoryVectorIcon resolves icons for known categories', () {
      expect(
        categoryVectorIcon('Food & Dining'),
        HugeIcons.strokeRoundedRestaurant01,
      );
      expect(
        categoryVectorIcon('Transportation'),
        HugeIcons.strokeRoundedCar01,
      );
      expect(
        categoryVectorIcon('Salary'),
        HugeIcons.strokeRoundedWallet01,
      );
      expect(
        categoryVectorIcon('Loans'),
        HugeIcons.strokeRoundedBank,
      );
      expect(
        categoryVectorIcon('Egg'),
        HugeIcons.strokeRoundedEgg,
      );
      expect(
        categoryVectorIcon('Non Veg'),
        HugeIcons.strokeRoundedSteak,
      );
      expect(
        categoryVectorIcon('Fish & Seafood'),
        HugeIcons.strokeRoundedFish,
      );
      expect(
        categoryVectorIcon('papa'),
        HugeIcons.strokeRoundedUser,
      );
      expect(
        categoryVectorIcon('Savings'),
        HugeIcons.strokeRoundedSavings,
      );
      expect(
        categoryVectorIcon('Cosmetics'),
        HugeIcons.strokeRoundedHappy,
      );
      expect(
        categoryVectorIcon('milk'),
        HugeIcons.strokeRoundedDrink,
      );
      expect(
        categoryVectorIcon('snacks'),
        HugeIcons.strokeRoundedHamburger01,
      );
      expect(
        categoryVectorIcon('veggies and fruits'),
        HugeIcons.strokeRoundedLeaf01,
      );
      expect(
        categoryVectorIcon('Bills and Utilities'),
        HugeIcons.strokeRoundedInvoice01,
      );
    });

    testWidgets('CategoryAvatar renders emoji in emojis pack and vector icon in outlined pack',
        (WidgetTester tester) async {
      final controller = ThemeController.instance;
      await controller.setIconPack(AppIconPack.emojis);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: const <Widget>[
                CategoryAvatar(
                  category: 'Food & Dining',
                  size: 44,
                ),
                CategoryAvatar(
                  category: 'Credit',
                  isCredit: true,
                  size: 44,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Under emojis pack, should find Text widgets containing emoji
      expect(find.text('🍔'), findsOneWidget);
      expect(find.text('💰'), findsOneWidget);
      expect(find.byType(AppIcon), findsNothing);

      // Now switch to outlined pack
      await controller.setIconPack(AppIconPack.outlined);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: const <Widget>[
                CategoryAvatar(
                  category: 'Food & Dining',
                  size: 44,
                ),
                CategoryAvatar(
                  category: 'Credit',
                  isCredit: true,
                  size: 44,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      // Under outlined pack, should render vector Icons
      expect(findAppIcon(HugeIcons.strokeRoundedRestaurant01), findsOneWidget);
      expect(findAppIcon(HugeIcons.strokeRoundedWallet01), findsOneWidget);

    });
  });

  group('Settings Icon Pack Selector', () {
    testWidgets('SettingsScreen allows switching Icon Pack', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final controller = ThemeController.instance;
      await controller.setIconPack(AppIconPack.emojis);

      await tester.pumpWidget(
        MaterialApp(
          theme: controller.lightTheme,
          home: const Scaffold(
            body: SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Icon pack'), findsOneWidget);
      expect(find.text('Emojis'), findsOneWidget);
      expect(find.text('Outlined'), findsOneWidget);
      // The filled pack drew the same icons as outlined, so it is gone.
      expect(find.text('Filled'), findsNothing);

      // Tap Outlined
      await tester.tap(find.text('Outlined'));
      await tester.pumpAndSettle();
      expect(controller.appIconPack, AppIconPack.outlined);
    });
  });

  group('WhatsApp Emoji Catalog and Picker', () {
    test('Catalog contains comprehensive categories and emojis', () {
      expect(kWhatsAppEmojiCategories.length, greaterThanOrEqualTo(8));
      final names = kWhatsAppEmojiCategories.map((c) => c.name).toList();
      expect(names, contains('Smileys & Emotion'));
      expect(names, contains('Food & Drink'));
      expect(names, contains('Travel & Places'));
      expect(names, contains('Objects & Tools'));
      expect(names, contains('Symbols & Finance'));
    });

    testWidgets('showEmojiPickerSheet renders categories and allows selection',
        (WidgetTester tester) async {
      String? selectedEmoji;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selectedEmoji = await showEmojiPickerSheet(context);
                },
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      expect(find.text('Choose Emoji'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Enter search query
      await tester.enterText(find.byType(TextField), 'coffee');
      await tester.pumpAndSettle();

      expect(find.text('☕️'), findsWidgets);

      // Tap the coffee emoji
      await tester.tap(find.text('☕️').first);
      await tester.pumpAndSettle();

      // Picker sheet should dismiss and return selected emoji
      expect(selectedEmoji, anyOf('☕️', '☕'));
    });

    testWidgets('showEmojiPickerSheet searches for egg, non veg, and loan emojis',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showEmojiPickerSheet(context),
                child: const Text('Open Picker'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Picker'));
      await tester.pumpAndSettle();

      // Search egg
      await tester.enterText(find.byType(TextField), 'egg');
      await tester.pumpAndSettle();
      expect(find.text('🥚'), findsWidgets);

      // Search non veg / chicken
      await tester.enterText(find.byType(TextField), 'chicken');
      await tester.pumpAndSettle();
      expect(find.text('🍗'), findsWidgets);

      // Search loan / bank
      await tester.enterText(find.byType(TextField), 'loan');
      await tester.pumpAndSettle();
      expect(find.text('🏦'), findsWidgets);
    });
  });
}
