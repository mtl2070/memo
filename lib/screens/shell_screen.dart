import 'package:flutter/material.dart';

import '../widgets/floating_tab_bar.dart';
import 'focus/focus_screen.dart';
import 'goals/goals_screen.dart';
import 'settings/settings_screen.dart';
import 'stats/stats_screen.dart';
import 'today/today_screen.dart';

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});

  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends State<ShellScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  int _index = 0;
  // 今日的跨日刷新、专注的到期结算都必须从启动时运行。
  final _mountedTabs = {0, 1};
  int _direction = 1;
  late final _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );

  static const _pages = [
    TodayScreen(key: PageStorageKey<String>('tab_today')),
    FocusScreen(key: PageStorageKey<String>('tab_focus')),
    GoalsScreen(key: PageStorageKey<String>('tab_goals')),
    StatsScreen(key: PageStorageKey<String>('tab_stats')),
    SettingsScreen(key: PageStorageKey<String>('tab_settings')),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _entrance.dispose();
    super.dispose();
  }

  @override
  void didChangeAccessibilityFeatures() {
    // iOS 的“减弱动态效果”独立于 MediaQuery.disableAnimations。
    setState(() {});
  }

  bool get _reduceMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;

  void _selectPage(int index) {
    if (index == _index) return;
    setState(() {
      _direction = (index - _index).sign;
      _index = index;
      _mountedTabs.add(index);
    });
    if (_reduceMotion) {
      _entrance.value = 1;
    } else {
      _entrance.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = _reduceMotion;
    return LayoutBuilder(
      builder: (context, constraints) {
        final useRail = constraints.maxWidth >= 840;
        final hasFab = _index == 0 || _index == 2;
        final snackBar = SnackBarTheme.of(context);
        // 消息由外层 Scaffold 显示，它无法自动感知页面内部的新增按钮。
        const fabSpace = 56 + kFloatingActionButtonMargin;
        return SnackBarTheme(
          data: hasFab
              ? snackBar.copyWith(
                  behavior: SnackBarBehavior.floating,
                  insetPadding: const EdgeInsets.fromLTRB(
                    15,
                    5,
                    15,
                    fabSpace + 10,
                  ),
                )
              : snackBar,
          child: Scaffold(
            extendBody: true,
            body: SafeArea(
              top: useRail,
              bottom: useRail,
              child: Row(
                children: [
                  if (useRail) ...[
                    NavigationRail(
                      selectedIndex: _index,
                      minWidth: 64,
                      labelType: NavigationRailLabelType.none,
                      onDestinationSelected: _selectPage,
                      destinations: _railDestinations,
                    ),
                    const VerticalDivider(width: 1),
                  ],
                  Expanded(
                    child: Builder(
                      builder: (context) => _buildPages(context, reduceMotion),
                    ),
                  ),
                ],
              ),
            ),
            bottomNavigationBar: useRail
                ? null
                : FloatingTabBar(
                    selectedIndex: _index,
                    reduceMotion: reduceMotion,
                    onSelected: _selectPage,
                  ),
          ),
        );
      },
    );
  }

  Widget _buildPages(BuildContext context, bool reduceMotion) {
    // extendBody 已将实测导航高度计入 padding。内层 Scaffold 的 FAB
    // 通过 viewPadding 定位，二者共用同一份底部避让距离。
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        viewPadding: media.viewPadding.copyWith(bottom: media.padding.bottom),
      ),
      child: AnimatedBuilder(
        animation: _entrance,
        builder: (context, child) {
          final remaining = reduceMotion
              ? 0.0
              : 1 - Curves.easeOutCubic.transform(_entrance.value);
          return Transform.translate(
            offset: Offset(_direction * 10 * remaining, 0),
            child: Opacity(opacity: 1 - 0.22 * remaining, child: child),
          );
        },
        child: IndexedStack(
          index: _index,
          sizing: StackFit.expand,
          children: [
            for (var i = 0; i < _pages.length; i++)
              if (_mountedTabs.contains(i))
                TickerMode(
                  enabled: i == _index,
                  child: HeroMode(enabled: i == _index, child: _pages[i]),
                )
              else
                const SizedBox.shrink(),
          ],
        ),
      ),
    );
  }
}

final _railDestinations = [
  for (final (label, icon, selected) in memoTabs)
    NavigationRailDestination(
      icon: Icon(icon),
      selectedIcon: Icon(selected),
      label: Text(label),
    ),
];
