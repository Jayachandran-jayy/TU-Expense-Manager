/// The app's icons: Hugeicons stroke-rounded (outline) glyphs.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:hugeicons/hugeicons.dart';

export 'package:hugeicons/hugeicons.dart' show HugeIcons;

/// The largest an icon gets from the surrounding [IconTheme].
const double kMaxThemedIconSize = 20;

/// A Hugeicons glyph, e.g. `HugeIcons.strokeRoundedHome01`.
typedef HugeIconData = List<List<dynamic>>;

/// Draws [icon] the way Flutter's `Icon` would: size and colour default to
/// the surrounding [IconTheme], and it is silent to screen readers unless
/// given a [semanticLabel].
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
  });

  final HugeIconData icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final IconThemeData theme = IconTheme.of(context);
    // Hugeicons fill their box more than Material's glyphs do, so a theme's
    // 24 (what an input or an app bar hands its icons) reads oversized. Icons
    // sized by the theme are capped; an explicit [size] is always honoured.
    final double side = size ?? math.min(theme.size ?? kMaxThemedIconSize, kMaxThemedIconSize);
    // Like `Icon`: when a parent forces a bigger box (an input's prefix slot
    // is at least 48x48), the glyph stays its size and sits centred instead of
    // stretching to fill it.
    final Widget glyph = ExcludeSemantics(
      child: SizedBox.square(
        dimension: side,
        child: Center(
          child: HugeIcon(
            icon: icon,
            size: side,
            color: color ?? theme.color,
          ),
        ),
      ),
    );
    if (semanticLabel == null) return glyph;
    return Semantics(label: semanticLabel, child: glyph);
  }
}
