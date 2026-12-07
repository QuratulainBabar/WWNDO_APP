import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'app_svg_icon.dart';
import 'bottom_nav_label.dart';

class AppFloatingBottomNavItem {
  const AppFloatingBottomNavItem({
    required this.label,
    required this.onTap,
    this.iconAsset,
    this.icon,
    this.badge = 0,
  }) : assert(iconAsset != null || icon != null);

  final String label;
  final String? iconAsset;
  final IconData? icon;
  final int badge;
  final VoidCallback onTap;
}

/// Floating pill-style bottom navigation matching modern mobile nav patterns.
class AppFloatingBottomNav extends StatelessWidget {
  const AppFloatingBottomNav({
    super.key,
    required this.currentIndex,
    required this.items,
  });

  static const double _barHeight = 70;
  static const double _barBottomPad = 6;
  static const double _minSafeBottom = 10;
  static const double _extraGap = 12;

  /// Approximate floating-nav height excluding the system bottom inset.
  static const double contentClearance =
      _minSafeBottom + _barBottomPad + _barHeight + _extraGap;

  final int currentIndex;
  final List<AppFloatingBottomNavItem> items;

  /// Full bottom inset needed so scroll content clears the floating nav.
  ///
  /// Scaffold zeroes [MediaQuery.padding.bottom] for the body when a
  /// [bottomNavigationBar] is present, so we restore [viewPadding.bottom]
  /// (system gesture/nav inset) and add the floating pill height.
  static double bottomInsetFor(MediaQueryData mq) {
    final systemBottom = mq.viewPadding.bottom;
    return (systemBottom > _minSafeBottom ? systemBottom : _minSafeBottom) +
        _barBottomPad +
        _barHeight +
        _extraGap;
  }

  /// Wraps shell body so scroll padding can clear the floating nav.
  ///
  /// Only [padding] is raised — not [viewPadding]. Overriding viewPadding
  /// made SafeArea carve an opaque “envelope” shelf above the pill.
  static Widget paddedBody({required Widget child}) {
    return Builder(
      builder: (context) {
        final mq = MediaQuery.of(context);
        final bottom = bottomInsetFor(mq);
        return MediaQuery(
          data: mq.copyWith(
            padding: mq.padding.copyWith(bottom: bottom),
          ),
          child: child,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Solid translucent pill — avoid BackdropFilter full-width save layers
    // that read as a white “envelope” over scrolling content.
    final barColor = isDark
        ? const Color(0xF21C2436)
        : AppColors.surface.withValues(alpha: 0.97);
    final borderColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : AppColors.border.withValues(alpha: 0.9);

    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: _minSafeBottom),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, _barBottomPad),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: barColor,
              borderRadius: BorderRadius.circular(36),
              border: Border.all(color: borderColor),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.12),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: SizedBox(
              height: _barHeight,
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    _FloatingNavTab(
                      item: items[i],
                      active: currentIndex == i,
                      isDark: isDark,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FloatingNavTab extends StatelessWidget {
  const _FloatingNavTab({
    required this.item,
    required this.active,
    required this.isDark,
  });

  final AppFloatingBottomNavItem item;
  final bool active;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final typo = context.typo;
    final color = active ? AppColors.primary : AppColors.textSecondary;
    // Brief tap highlight only — no permanent active-tab pill/shadow.
    final tapFill = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : AppColors.primary.withValues(alpha: 0.10);

    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: item.onTap,
            borderRadius: BorderRadius.circular(28),
            splashColor: tapFill,
            highlightColor: tapFill,
            overlayColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.pressed) ||
                  states.contains(WidgetState.hovered) ||
                  states.contains(WidgetState.focused)) {
                return tapFill;
              }
              return Colors.transparent;
            }),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    if (item.iconAsset != null)
                      AppSvgIcon(
                        asset: item.iconAsset!,
                        size: 22,
                        color: color,
                      )
                    else
                      Icon(item.icon, size: 22, color: color),
                    if (item.badge > 0)
                      Positioned(
                        right: -9,
                        top: -5,
                        child: Container(
                          constraints: const BoxConstraints(minWidth: 16),
                          height: 16,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: AppColors.danger,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isDark
                                  ? const Color(0xFF1C2436)
                                  : AppColors.surface,
                              width: 1.5,
                            ),
                          ),
                          child: Text(
                            item.badge > 99 ? '99+' : '${item.badge}',
                            style: typo.caption.copyWith(
                              color: Colors.white,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 3),
                BottomNavLabel(
                  label: item.label,
                  color: color,
                  active: active,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
