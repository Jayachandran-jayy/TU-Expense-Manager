import 'package:flutter/material.dart';
import '../../ui_shared/app_icon.dart';

/// One tab in [ShellNavBar].
class ShellNavItem {
  const ShellNavItem({required this.label, required this.icon});

  final String label;

  /// An outline icon. The same glyph is used selected or not.
  final HugeIconData icon;
}

/// The bottom bar: a floating pill of tabs, with the add button as its own
/// circle beside it on the right. With no [onAdd] the add button is left out
/// and the tabs take the full width.
///
/// Labels are hidden, so each tab carries its label as a tooltip and
/// semantics label. Icons stay outlined; the selected one is marked by a
/// darker colour and a short bar under it, not by colour alone.
class ShellNavBar extends StatelessWidget {
  const ShellNavBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.onAdd,
    this.addLabel = 'Add transaction',
  });

  final List<ShellNavItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final VoidCallback? onAdd;
  final String addLabel;

  static const double _height = 64;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color surface = theme.navigationBarTheme.backgroundColor ??
        theme.colorScheme.surfaceContainerLow;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Row(
          children: <Widget>[
            Expanded(
              child: _Floating(
                color: surface,
                shape: const StadiumBorder(),
                child: SizedBox(
                  height: _height,
                  child: Row(
                    children: <Widget>[
                      for (int i = 0; i < items.length; i++)
                        Expanded(
                          child: _NavTab(
                            item: items[i],
                            selected: i == selectedIndex,
                            onTap: () => onSelected(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (onAdd != null) ...<Widget>[
              const SizedBox(width: 12),
              _AddButton(
                label: addLabel,
                onTap: onAdd!,
                size: _height,
                color: surface,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A surface lifted off the page by a soft shadow.
class _Floating extends StatelessWidget {
  const _Floating({
    required this.color,
    required this.shape,
    required this.child,
  });

  final Color color;
  final ShapeBorder shape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bool dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: ShapeDecoration(
        shape: shape,
        shadows: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.4 : 0.08),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        color: color,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

class _NavTab extends StatelessWidget {
  const _NavTab({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final ShellNavItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color color = selected ? scheme.onSurface : scheme.onSurfaceVariant;

    return Semantics(
      label: item.label,
      selected: selected,
      button: true,
      onTap: onTap,
      excludeSemantics: true,
      child: Tooltip(
        message: item.label,
        child: InkResponse(
          onTap: onTap,
          radius: 28,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              AppIcon(item.icon, color: color, size: 22),
              const SizedBox(height: 5),
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
                width: selected ? 14 : 0,
                height: 3,
                decoration: BoxDecoration(
                  color: scheme.onSurface,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AddButton extends StatelessWidget {
  const _AddButton({
    required this.label,
    required this.onTap,
    required this.size,
    required this.color,
  });

  final String label;
  final VoidCallback onTap;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        button: true,
        onTap: onTap,
        excludeSemantics: true,
        child: _Floating(
          color: color,
          shape: const CircleBorder(),
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox.square(
              dimension: size,
              child: Center(
                child: AppIcon(
                  HugeIcons.strokeRoundedAdd01,
                  color: scheme.onSurface,
                  size: 24,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
