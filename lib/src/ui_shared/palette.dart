/// The colours and icons a category is drawn with.
///
/// Assigned from a category's *name*, never from its rank, so a category keeps
/// its colour across every month and every chart. Were slots handed out by
/// position in a sorted-by-spend list, the eye would read a colour change as a
/// change in the data.
library;

import 'package:flutter/material.dart';

import '../core/constants.dart';
import '../core/ledger.dart';
import 'theme_controller.dart';
import 'theme_models.dart';
import 'app_icon.dart';

/// The default emojis mapped for standard categories.
const Map<String, String> _seededCategoryEmojis = <String, String>{
  'grocery': '🛒',
  'food': '🍔',
  'fuel': '⛽',
  'shopping': '🛍️',
  'bills & utilities': '💡',
  'bills and utilities': '💡',
  'bills': '💡',
  'travel': '✈️',
  'entertainment': '🎬',
  'health': '💊',
  'uncategorized': '❓',
  'income': '💰',
  'salary': '💰',
  'credit': '💰',
  'savings': '💰',
  'saving': '💰',
  'loans': '🏦',
  'loan': '🏦',
  'emi': '🏦',
  'egg': '🥚',
  'eggs': '🥚',
  'non veg': '🍗',
  'non-veg': '🍗',
  'nonveg': '🍗',
  'chicken': '🍗',
  'meat': '🥩',
  'fish': '🐟',
  'papa': '👨',
  'dad': '👨',
  'mom': '👩',
  'family': '👪',
  'cosmetics': '💄',
  'cosmetic': '💄',
  'milk': '🥛',
  'dairy': '🥛',
  'snacks': '🍿',
  'snack': '🍿',
  'veggies and fruits': '🥗',
  'veegies and fruits': '🥗',
  'fruits and veggies': '🥗',
  'veggies': '🥗',
  'veegies': '🥗',
  'vegetables': '🥗',
  'fruits': '🍎',
  'fruit': '🍎',
};

/// Popular emojis for category selection in pickers and sheets.
const List<String> kCuratedCategoryEmojis = <String>[
  '🛒', '🍔', '⛽', '🛍️', '💡', '✈️', '🎬', '💊',
  '☕', '🍕', '🍻', '🏠', '🏋️', '🚕', '🚗', '🎮',
  '🐾', '📚', '🎁', '📺', '💻', '📱', '✂️', '👗',
  '🏖️', '🍿', '🥖', '🍎', '🍰', '🍜', '💰', '🧾',
  '📈', '🛡️', '🩺', '⚡', '🔧', '📦', '🎓', '🏷️',
  '🏦', '🥚', '🍗', '🥩', '🐟', '💸', '🍳', '🍛',
  '👨', '🥛', '💄', '🥗', '🥦', '🥕', '🍪', '🪙', '🐖',
];

// ponytail: Heuristic keyword cascade for unseeded category names. Emoji mappings
// and vector icon glyphs intentionally diverge in specific categories (e.g. meat/fish,
// income priority, shop fallbacks). If keyword sets grow further, migrate both to
// a shared category descriptor registry.

/// Smart emoji suggestions for any category name based on keyword matches.
String suggestCategoryEmoji(String category) {
  final String key = category.trim().toLowerCase();
  if (key.isEmpty) return '🏷️';
  if (_seededCategoryEmojis.containsKey(key)) {
    return _seededCategoryEmojis[key]!;
  }

  if (key.contains('loan') ||
      key.contains('emi') ||
      key.contains('debt') ||
      key.contains('lend') ||
      key.contains('borrow') ||
      key.contains('mortgage') ||
      key.contains('credit card bill') ||
      key.contains('repay') ||
      key == 'loans') {
    return '🏦';
  }
  if (key.contains('savings') ||
      key.contains('saving') ||
      key.contains('deposit') ||
      key.contains('emergency fund') ||
      key.contains('piggy')) {
    return '💰';
  }
  if (key.contains('papa') ||
      key.contains('dad') ||
      key.contains('father') ||
      key.contains('mom') ||
      key.contains('mother') ||
      key.contains('family') ||
      key.contains('parent') ||
      key.contains('amma') ||
      key.contains('appa')) {
    return '👨';
  }
  if (key.contains('cosmetic') ||
      key.contains('makeup') ||
      key.contains('skincare') ||
      key.contains('perfume') ||
      key.contains('lotion') ||
      key.contains('cream')) {
    return '💄';
  }
  if (key.contains('milk') ||
      key.contains('dairy') ||
      key.contains('curd') ||
      key.contains('cheese') ||
      key.contains('butter') ||
      key.contains('paneer') ||
      key.contains('ghee')) {
    return '🥛';
  }
  if (key.contains('non veg') ||
      key.contains('non-veg') ||
      key.contains('nonveg') ||
      key.contains('non_veg') ||
      key.contains('chicken') ||
      key.contains('poultry') ||
      key.contains('biryani') ||
      key.contains('kebab') ||
      key.contains('tikka') ||
      key.contains('mutton') ||
      key.contains('meat') ||
      key.contains('fish') ||
      key.contains('seafood') ||
      key.contains('prawn') ||
      key.contains('pork') ||
      key.contains('beef') ||
      key.contains('steak')) {
    if (key.contains('fish') ||
        key.contains('seafood') ||
        key.contains('prawn') ||
        key.contains('salmon') ||
        key.contains('tuna') ||
        key.contains('crab')) {
      return '🐟';
    }
    if (key.contains('meat') ||
        key.contains('mutton') ||
        key.contains('beef') ||
        key.contains('pork') ||
        key.contains('steak')) {
      return '🥩';
    }
    return '🍗';
  }
  if (key.contains('veg') ||
      key.contains('veeg') ||
      key.contains('fruit') ||
      key.contains('salad') ||
      key.contains('produce') ||
      key.contains('greens') ||
      key.contains('apple') ||
      key.contains('banana')) {
    return '🥗';
  }
  if (key.contains('egg') ||
      key.contains('omelet') ||
      key.contains('omlet') ||
      key.contains('anda') ||
      key == 'eggs') {
    return '🥚';
  }
  if (key.contains('coffee') ||
      key == 'tea' ||
      key.contains('tea ') ||
      key.contains(' tea') ||
      key.contains('chai') ||
      key.contains('cafe') ||
      key.contains('starbucks')) {
    return '☕';
  }
  if (key.contains('snack') ||
      key.contains('bakery') ||
      key.contains('biscuit') ||
      key.contains('cookie') ||
      key.contains('chips') ||
      key.contains('namkeen') ||
      key.contains('popcorn') ||
      key.contains('sandwich')) {
    return '🍿';
  }
  if (key.contains('food') ||
      key.contains('din') ||
      key.contains('pizza') ||
      key.contains('burger') ||
      key.contains('restau') ||
      key.contains('swiggy') ||
      key.contains('zomato')) {
    return '🍔';
  }
  if (key.contains('beer') ||
      key.contains('wine') ||
      key.contains('bar') ||
      key.contains('pub') ||
      key.contains('drink') ||
      key.contains('alcohol')) {
    return '🍻';
  }
  if (key.contains('grocery') ||
      key.contains('zepto') ||
      key.contains('blinkit') ||
      key.contains('instamart') ||
      key.contains('supermarket')) {
    return '🛒';
  }
  if (key.contains('rent') ||
      key.contains('house') ||
      key.contains('home') ||
      key.contains('flat') ||
      key.contains('apartment') ||
      key.contains('maint')) {
    return '🏠';
  }
  if (key.contains('transport') ||
      key.contains('commute') ||
      key.contains('cab') ||
      key.contains('taxi') ||
      key.contains('uber') ||
      key.contains('ola') ||
      key.contains('rapido') ||
      key.contains('auto') ||
      key.contains('vehicle') ||
      key.contains('drive') ||
      key.contains('car')) {
    return '🚕';
  }
  if (key.contains('pet') ||
      key.contains('dog') ||
      key.contains('cat') ||
      key.contains('vet')) {
    return '🐾';
  }
  if (key.contains('gym') ||
      key.contains('fitness') ||
      key.contains('workout') ||
      key.contains('sports') ||
      key == 'sport' ||
      key.contains('yoga')) {
    return '🏋️';
  }
  if (key.contains('fuel') ||
      key.contains('petrol') ||
      key.contains('diesel') ||
      key.contains('cng') ||
      key.contains('gas')) {
    return '⛽';
  }
  if (key.contains('flight') ||
      key.contains('airline') ||
      key.contains('airfare') ||
      key.contains('airport') ||
      key.contains('trip') ||
      key.contains('travel') ||
      key.contains('hotel') ||
      key.contains('vacation') ||
      key.contains('tour')) {
    return '✈️';
  }
  if (key.contains('movie') ||
      key.contains('cinema') ||
      key.contains('theatre') ||
      key.contains('show') ||
      key.contains('event')) {
    return '🎬';
  }
  if (key.contains('game') ||
      key.contains('gaming') ||
      key.contains('steam') ||
      key.contains('playstation') ||
      key.contains('xbox')) {
    return '🎮';
  }
  if (key.contains('netflix') ||
      key.contains('spotify') ||
      key.contains('prime') ||
      key.contains('youtube') ||
      key.contains('subscrip') ||
      key.contains('ott')) {
    return '📺';
  }
  if (key.contains('book') ||
      key.contains('education') ||
      key.contains('course') ||
      key.contains('college') ||
      key.contains('school') ||
      key.contains('tuition')) {
    return '📚';
  }
  if (key.contains('health') ||
      key.contains('med') ||
      key.contains('doctor') ||
      key.contains('hospital') ||
      key.contains('pharmacy') ||
      key.contains('clinic')) {
    return '💊';
  }
  if (key.contains('salon') ||
      key.contains('barber') ||
      key.contains('hair') ||
      key.contains('spa') ||
      key.contains('beauty') ||
      key.contains('groom')) {
    return '✂️';
  }
  if (key.contains('cloth') ||
      key.contains('wear') ||
      key.contains('dress') ||
      key.contains('shirt') ||
      key.contains('fashion') ||
      key.contains('myntra')) {
    return '👗';
  }
  if (key.contains('tech') ||
      key.contains('laptop') ||
      key.contains('comput') ||
      key.contains('apple') ||
      key.contains('gadget') ||
      key.contains('electron')) {
    return '💻';
  }
  if (key.contains('phone') ||
      key.contains('mobile') ||
      key.contains('recharge') ||
      key.contains('wifi') ||
      key.contains('broadband') ||
      key.contains('internet')) {
    return '📱';
  }
  if (key.contains('gift') ||
      key.contains('donat') ||
      key.contains('charity') ||
      key.contains('present')) {
    return '🎁';
  }
  if (key.contains('invest') ||
      key.contains('stock') ||
      key.contains('mutual') ||
      key.contains('crypto') ||
      key.contains('gold') ||
      key.contains('share')) {
    return '📈';
  }
  if (key.contains('insur') ||
      key.contains('policy') ||
      key.contains('lic') ||
      key.contains('protect')) {
    return '🛡️';
  }
  if (key.contains('salary') ||
      key.contains('bonus') ||
      key.contains('freelance') ||
      key.contains('income') ||
      key.contains('earn')) {
    return '💰';
  }
  if (key.contains('bill') ||
      key.contains('utilit') ||
      key.contains('electric') ||
      key.contains('power') ||
      key.contains('water')) {
    return '💡';
  }
  if (key.contains('shop') ||
      key.contains('amazon') ||
      key.contains('flipkart') ||
      key.contains('store') ||
      key.contains('mall')) {
    return '🛍️';
  }

  return '🏷️';
}

/// Resolves the emoji for a category, honoring [explicitIcon] if provided.
String categoryEmoji(String category, {String? explicitIcon}) {
  final String? trimmed = explicitIcon?.trim();
  if (trimmed != null && trimmed.isNotEmpty && trimmed != '🏷️') {
    return trimmed;
  }
  return suggestCategoryEmoji(category);
}

/// Resolves a Material vector icon for any category name or keyword match.
///
/// Used by [AppIconPack.outlined].
HugeIconData categoryVectorIcon(String category) {
  final String key = category.trim().toLowerCase();
  if (key == 'income' || key == 'salary' || key == 'credit') {
    return HugeIcons.strokeRoundedWallet01;
  }
  if (key.contains('loan') ||
      key.contains('emi') ||
      key.contains('debt') ||
      key.contains('lend') ||
      key.contains('borrow') ||
      key.contains('mortgage') ||
      key.contains('credit card bill') ||
      key.contains('repay') ||
      key == 'loans') {
    return HugeIcons.strokeRoundedBank;
  }
  if (key.contains('savings') ||
      key.contains('saving') ||
      key.contains('deposit') ||
      key.contains('emergency fund') ||
      key.contains('piggy')) {
    return HugeIcons.strokeRoundedSavings;
  }
  if (key.contains('papa') ||
      key.contains('dad') ||
      key.contains('father') ||
      key.contains('mom') ||
      key.contains('mother') ||
      key.contains('family') ||
      key.contains('parent') ||
      key.contains('amma') ||
      key.contains('appa')) {
    return HugeIcons.strokeRoundedUser;
  }
  if (key.contains('cosmetic') ||
      key.contains('makeup') ||
      key.contains('skincare') ||
      key.contains('perfume') ||
      key.contains('lotion') ||
      key.contains('cream')) {
    return HugeIcons.strokeRoundedHappy;
  }
  if (key.contains('milk') ||
      key.contains('dairy') ||
      key.contains('curd') ||
      key.contains('cheese') ||
      key.contains('butter') ||
      key.contains('paneer') ||
      key.contains('ghee')) {
    return HugeIcons.strokeRoundedDrink;
  }
  if (key.contains('non veg') ||
      key.contains('non-veg') ||
      key.contains('nonveg') ||
      key.contains('non_veg') ||
      key.contains('chicken') ||
      key.contains('poultry') ||
      key.contains('biryani') ||
      key.contains('kebab') ||
      key.contains('tikka') ||
      key.contains('mutton') ||
      key.contains('meat') ||
      key.contains('fish') ||
      key.contains('seafood') ||
      key.contains('prawn') ||
      key.contains('pork') ||
      key.contains('beef') ||
      key.contains('steak')) {
    if (key.contains('fish') ||
        key.contains('seafood') ||
        key.contains('prawn') ||
        key.contains('salmon') ||
        key.contains('tuna') ||
        key.contains('crab')) {
      return HugeIcons.strokeRoundedFish;
    }
    return HugeIcons.strokeRoundedSteak;
  }
  if (key.contains('veg') ||
      key.contains('veeg') ||
      key.contains('fruit') ||
      key.contains('salad') ||
      key.contains('produce') ||
      key.contains('greens') ||
      key.contains('apple') ||
      key.contains('banana')) {
    return HugeIcons.strokeRoundedLeaf01;
  }
  if (key.contains('egg') ||
      key.contains('omelet') ||
      key.contains('omlet') ||
      key.contains('anda') ||
      key == 'eggs') {
    return HugeIcons.strokeRoundedEgg;
  }
  if (key.contains('coffee') ||
      key == 'tea' ||
      key.contains('tea ') ||
      key.contains(' tea') ||
      key.contains('chai') ||
      key.contains('cafe') ||
      key.contains('starbucks')) {
    return HugeIcons.strokeRoundedCoffee02;
  }
  if (key.contains('snack') ||
      key.contains('bakery') ||
      key.contains('biscuit') ||
      key.contains('cookie') ||
      key.contains('chips') ||
      key.contains('namkeen') ||
      key.contains('popcorn') ||
      key.contains('sandwich')) {
    return HugeIcons.strokeRoundedHamburger01;
  }
  if (key.contains('food') ||
      key.contains('pizza') ||
      key.contains('burger') ||
      key.contains('dine') ||
      key.contains('restau') ||
      key.contains('swiggy') ||
      key.contains('zomato')) {
    return HugeIcons.strokeRoundedRestaurant01;
  }
  if (key.contains('beer') ||
      key.contains('wine') ||
      key.contains('bar') ||
      key.contains('pub') ||
      key.contains('drink') ||
      key.contains('alcohol')) {
    return HugeIcons.strokeRoundedBeer;
  }
  if (key.contains('grocery') ||
      key.contains('groceries') ||
      key.contains('zepto') ||
      key.contains('blinkit') ||
      key.contains('instamart') ||
      key.contains('supermarket')) {
    return HugeIcons.strokeRoundedShoppingCart01;
  }
  if (key.contains('rent') ||
      key.contains('house') ||
      key.contains('home') ||
      key.contains('flat') ||
      key.contains('apartment') ||
      key.contains('maint')) {
    return HugeIcons.strokeRoundedHome01;
  }
  if (key.contains('pet') ||
      key.contains('dog') ||
      key.contains('cat') ||
      key.contains('vet')) {
    return HugeIcons.strokeRoundedPawPrint;
  }
  if (key.contains('transport') ||
      key.contains('commute') ||
      key.contains('cab') ||
      key.contains('taxi') ||
      key.contains('uber') ||
      key.contains('ola') ||
      key.contains('rapido') ||
      key.contains('auto') ||
      key.contains('vehicle') ||
      key.contains('drive') ||
      key.contains('car')) {
    return HugeIcons.strokeRoundedCar01;
  }
  if (key.contains('gym') ||
      key.contains('fitness') ||
      key.contains('workout') ||
      key.contains('sports') ||
      key == 'sport' ||
      key.contains('yoga')) {
    return HugeIcons.strokeRoundedDumbbell01;
  }
  if (key.contains('fuel') ||
      key.contains('petrol') ||
      key.contains('diesel') ||
      key.contains('cng') ||
      key.contains('gas')) {
    return HugeIcons.strokeRoundedPetrolPump;
  }
  if (key.contains('salary') ||
      key.contains('income') ||
      key.contains('deposit') ||
      key.contains('earning') ||
      key.contains('credit') ||
      key.contains('revenue') ||
      key.contains('money') ||
      key.contains('cash')) {
    return HugeIcons.strokeRoundedWallet01;
  }
  if (key.contains('flight') ||
      key.contains('airline') ||
      key.contains('airfare') ||
      key.contains('airport') ||
      key.contains('trip') ||
      key.contains('travel') ||
      key.contains('hotel') ||
      key.contains('vacation') ||
      key.contains('tour')) {
    return HugeIcons.strokeRoundedAirplane01;
  }
  if (key.contains('movie') ||
      key.contains('cinema') ||
      key.contains('theatre') ||
      key.contains('show') ||
      key.contains('event') ||
      key == 'entertainment') {
    return HugeIcons.strokeRoundedVideo01;
  }
  if (key.contains('game') ||
      key.contains('gaming') ||
      key.contains('steam') ||
      key.contains('playstation') ||
      key.contains('xbox')) {
    return HugeIcons.strokeRoundedGameController01;
  }
  if (key.contains('netflix') ||
      key.contains('spotify') ||
      key.contains('prime') ||
      key.contains('youtube') ||
      key.contains('subscrip') ||
      key.contains('ott')) {
    return HugeIcons.strokeRoundedTv01;
  }
  if (key.contains('book') ||
      key.contains('education') ||
      key.contains('course') ||
      key.contains('college') ||
      key.contains('school') ||
      key.contains('tuition')) {
    return HugeIcons.strokeRoundedSchool;
  }
  if (key.contains('health') ||
      key.contains('med') ||
      key.contains('doctor') ||
      key.contains('hospital') ||
      key.contains('pharmacy') ||
      key.contains('clinic')) {
    return HugeIcons.strokeRoundedMedicine02;
  }
  if (key.contains('salon') ||
      key.contains('barber') ||
      key.contains('hair') ||
      key.contains('spa') ||
      key.contains('beauty') ||
      key.contains('groom')) {
    return HugeIcons.strokeRoundedScissor01;
  }
  if (key.contains('cloth') ||
      key.contains('wear') ||
      key.contains('dress') ||
      key.contains('shirt') ||
      key.contains('fashion') ||
      key.contains('myntra')) {
    return HugeIcons.strokeRoundedTShirt;
  }
  if (key.contains('tech') ||
      key.contains('laptop') ||
      key.contains('comput') ||
      key.contains('apple') ||
      key.contains('gadget') ||
      key.contains('electron')) {
    return HugeIcons.strokeRoundedLaptop;
  }
  if (key.contains('phone') ||
      key.contains('mobile') ||
      key.contains('recharge') ||
      key.contains('wifi') ||
      key.contains('broadband') ||
      key.contains('internet')) {
    return HugeIcons.strokeRoundedSmartPhone01;
  }
  if (key.contains('gift') ||
      key.contains('donat') ||
      key.contains('charity') ||
      key.contains('present')) {
    return HugeIcons.strokeRoundedGift;
  }
  if (key.contains('invest') ||
      key.contains('stock') ||
      key.contains('mutual') ||
      key.contains('crypto') ||
      key.contains('gold') ||
      key.contains('share')) {
    return HugeIcons.strokeRoundedChartIncrease;
  }
  if (key.contains('insur') ||
      key.contains('policy') ||
      key.contains('lic') ||
      key.contains('protect')) {
    return HugeIcons.strokeRoundedShield01;
  }
  if (key.contains('bill') ||
      key.contains('utilit') ||
      key.contains('electric') ||
      key.contains('power') ||
      key.contains('water') ||
      key == 'bills & utilities') {
    return HugeIcons.strokeRoundedInvoice01;
  }
  if (key == 'uncategorized' || key == '❓') {
    return HugeIcons.strokeRoundedHelpCircle;
  }

  return HugeIcons.strokeRoundedTag01;
}

HugeIconData categoryIcon(String category) =>
    categoryVectorIcon(category);

/// A responsive category badge that automatically renders an emoji or vector
/// icon based on the active [AppIconPack] in [ThemeController].
class CategoryAvatar extends StatelessWidget {
  const CategoryAvatar({
    super.key,
    required this.category,
    this.isCredit = false,
    this.explicitIcon,
    this.explicitColor,
    this.fontSize = 22,
    this.size = 44,
    this.iconSize = 22,
    this.borderRadius = 14,
    this.iconPack,
    this.backgroundColor,
    this.borderColor,
  });

  final String category;
  final bool isCredit;
  final String? explicitIcon;
  final int? explicitColor;
  final double fontSize;
  final double size;
  final double iconSize;
  final double borderRadius;
  final AppIconPack? iconPack;
  final Color? backgroundColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pack = iconPack ?? ThemeController.instance.appIconPack;
    final catColor = categoryColor(category, theme.brightness, explicitColor: explicitColor);
    // A pastel tile with a strong icon of the same hue, and no outline.
    final bg = backgroundColor ??
        catColor.withValues(alpha: theme.brightness == Brightness.dark ? 0.22 : 0.16);
    final border = borderColor ?? Colors.transparent;

    final Widget child = switch (pack) {
      AppIconPack.emojis => Text(
          isCredit ? '💰' : categoryEmoji(category, explicitIcon: explicitIcon),
          style: TextStyle(fontSize: fontSize),
        ),
      AppIconPack.outlined => AppIcon(
          isCredit
              ? HugeIcons.strokeRoundedWallet01
              : categoryVectorIcon(category),
          color: catColor,
          size: iconSize,
        ),
    };

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: border, width: 1),
      ),
      alignment: Alignment.center,
      child: child,
    );
  }
}


/// The eight categorical chart colours, light and dark.
///
/// A validated set rather than a pretty one: the order is the colour-blind
/// safety mechanism, and the dark row is the same eight hues *re-stepped* for a
/// dark surface — not the light row lightened programmatically, which is how
/// palettes lose their separation.
const List<Color> _chartHuesLight = <Color>[
  Color(0xFF2A78D6), // 0: blue
  Color(0xFFEB6834), // 1: orange
  Color(0xFF1BAF7A), // 2: aqua/teal
  Color(0xFFEDA100), // 3: yellow
  Color(0xFFE87BA4), // 4: magenta/pink
  Color(0xFF008300), // 5: green
  Color(0xFF4A3AA7), // 6: violet/indigo
  Color(0xFFE34948), // 7: red
  Color(0xFF1E88E5), // 8: light blue
  Color(0xFFD84315), // 9: deep orange
  Color(0xFF00ACC1), // 10: cyan
  Color(0xFF8D6E63), // 11: brown
  Color(0xFF8E24AA), // 12: purple
  Color(0xFFC0CA33), // 13: lime
  Color(0xFF546E7A), // 14: blue grey
  Color(0xFFE53935), // 15: bright red
];

const List<Color> _chartHuesDark = <Color>[
  Color(0xFF3987E5),
  Color(0xFFD95926),
  Color(0xFF199E70),
  Color(0xFFC98500),
  Color(0xFFD55181),
  Color(0xFF008300),
  Color(0xFF9085E9),
  Color(0xFFE66767),
  Color(0xFF42A5F5),
  Color(0xFFFF7043),
  Color(0xFF26C6DA),
  Color(0xFFA1887F),
  Color(0xFFAB47BC),
  Color(0xFFD4E157),
  Color(0xFF78909C),
  Color(0xFFEF5350),
];

/// The hues for [brightness]. The two lists are separate palettes rather than
/// one lightened programmatically, so callers ask for a brightness and never
/// have to know which list answered.
List<Color> chartHues(Brightness brightness) =>
    brightness == Brightness.dark ? _chartHuesDark : _chartHuesLight;

/// The seeded categories' fixed slots. Everything else hashes its name.
const Map<String, int> _seededCategorySlots = <String, int>{
  'grocery': 0,
  'food': 1,
  'fuel': 2,
  'shopping': 3,
  'bills & utilities': 4,
  'travel': 5,
  'entertainment': 6,
  'health': 7,
};

/// A stable colour for [category], in the given [brightness].
///
/// **Assigned from the name, never from the rank.** This is the whole point:
/// were slots handed out by position in the sorted-by-spend list, Food would be
/// blue in a month it led and orange in a month it did not, and the eye would
/// read a colour change as a change in the data. A category keeps its colour
/// across every month and every chart on the screen.
///
/// [kOtherCategory] and Uncategorized are deliberately grey — they are not a
/// category anyone spent money "on", and giving them a hue would let the tail
/// of the breakdown compete with the real answers.
Color categoryColor(String category, Brightness brightness, {int? explicitColor}) {
  final List<Color> hues = chartHues(brightness);
  
  if (explicitColor != null && explicitColor >= 0 && explicitColor < hues.length) {
    return hues[explicitColor];
  }

  final String key = category.toLowerCase();
  if (key == kOtherCategory.toLowerCase() ||
      key == kUncategorized.toLowerCase()) {
    return brightness == Brightness.dark
        ? const Color(0xFF898781)
        : const Color(0xFFC3C2B7);
  }
  final int? seeded = _seededCategorySlots[key];
  if (seeded != null) return hues[seeded];

  // For unseeded categories, hash the name to pick a stable slot. We only have
  // 16 slots total. The first 8 were the original ones. We can hash across all 16.
  // The DJB2 hash gives a nice distribution.
  int hash = 5381;
  for (var i = 0; i < key.length; i++) {
    hash = ((hash << 5) + hash) + key.codeUnitAt(i);
  }
  return hues[hash.abs() % hues.length];
}

/// `ColorScheme` has no dependable green role, so money-in gets an explicit
/// colour picked for contrast against the current brightness.
Color creditColor(ThemeData theme) => theme.brightness == Brightness.dark
    ? Colors.greenAccent.shade200
    : Colors.green.shade800;
