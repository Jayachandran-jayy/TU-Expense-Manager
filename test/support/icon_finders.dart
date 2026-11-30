import 'package:flutter_test/flutter_test.dart';
import 'package:tu_expense_tracker/src/ui_shared/app_icon.dart';

/// Finds the [AppIcon]s drawing [icon]: the Hugeicons stand-in for
/// `find.byIcon`.
Finder findAppIcon(HugeIconData icon) => find.byWidgetPredicate(
      (widget) => widget is AppIcon && identical(widget.icon, icon),
      description: 'AppIcon $icon',
    );
