import 'package:material_ui/material_ui.dart';

import 'badge.dart';
import 'haptics.dart';
import 'tokens.dart';

/// One destination of an [AppNavBar].
class NavItem {
  final IconData icon;
  final IconData? selectedIcon;
  final String label;

  /// A status light on the icon (red while recording), or null.
  final Color? dot;
  const NavItem({required this.icon, this.selectedIcon, required this.label, this.dot});
}

/// The bottom navigation: a low bar with a hairline top edge; the selected
/// destination lights up in the accent colour under a short marker. Extends
/// behind the system navigation area.
class AppNavBar extends StatelessWidget {
  final List<NavItem> items;
  final int index;
  final ValueChanged<int> onSelect;

  const AppNavBar({super.key, required this.items, required this.index, required this.onSelect});

  static const double height = 64;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        color: AppColors.surfaceLow,
        border: Border(top: BorderSide(color: AppColors.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.15,
          child: SizedBox(
            height: height,
            child: Row(
              children: [
                for (int i = 0; i < items.length; i++)
                  Expanded(
                    child: _NavButton(
                      item: items[i],
                      selected: i == index,
                      position: 'Tab ${i + 1} of ${items.length}',
                      onTap: () {
                        if (i != index) Haptics.tick();
                        onSelect(i);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  final NavItem item;
  final bool selected;
  final String position;
  final VoidCallback onTap;
  const _NavButton({required this.item, required this.selected, required this.position, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.accent : AppColors.textDim;
    final d = Motion.of(context);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      hint: position,
      child: Material(
        type: MaterialType.transparency,
        child: InkResponse(
          onTap: onTap,
          containedInkWell: true,
          highlightShape: BoxShape.rectangle,
          splashColor: AppColors.accent.withValues(alpha: 0.10),
          highlightColor: AppColors.accent.withValues(alpha: 0.06),
          child: Stack(
            fit: StackFit.expand,
            alignment: Alignment.center,
            children: [
              // Marker on the top edge of the selected destination.
              Align(
                alignment: Alignment.topCenter,
                child: AnimatedContainer(
                  duration: d,
                  curve: Motion.standard,
                  width: selected ? 32 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(3)),
                    boxShadow: selected ? [BoxShadow(color: AppColors.accent.withValues(alpha: 0.6), blurRadius: 10)] : null,
                  ),
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      TweenAnimationBuilder<Color?>(
                        tween: ColorTween(end: color),
                        duration: d,
                        builder: (context, c, _) =>
                            Icon(selected ? (item.selectedIcon ?? item.icon) : item.icon, size: 26, color: c),
                      ),
                      if (item.dot != null)
                        Positioned(right: -5, top: -2, child: StatusDot(color: item.dot!, size: 9, pulse: true)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  AnimatedDefaultTextStyle(
                    duration: d,
                    style: DefaultTextStyle.of(context).style.copyWith(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      letterSpacing: 0.3,
                      color: selected ? AppColors.text : AppColors.textDim,
                    ),
                    child: Text(item.label, maxLines: 1, overflow: TextOverflow.fade, softWrap: false),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
