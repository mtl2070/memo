import 'dart:ui' show SemanticsRole;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import 'floating_glass.dart';

const memoTabs = [
  ('今日', CupertinoIcons.calendar, CupertinoIcons.calendar_today),
  ('专注', CupertinoIcons.stopwatch, CupertinoIcons.stopwatch_fill),
  ('目标', CupertinoIcons.flag, CupertinoIcons.flag_fill),
  ('统计', CupertinoIcons.chart_bar, CupertinoIcons.chart_bar_fill),
  ('设置', CupertinoIcons.gear_alt, CupertinoIcons.gear_alt_fill),
];

class FloatingTabBar extends StatefulWidget {
  const FloatingTabBar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
    required this.reduceMotion,
  });

  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final bool reduceMotion;

  @override
  State<FloatingTabBar> createState() => _FloatingTabBarState();
}

class _FloatingTabBarState extends State<FloatingTabBar>
    with SingleTickerProviderStateMixin {
  // 以标签间距为单位。拖动只移动指示器，松手才切换页面。
  late final _position = AnimationController(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
    upperBound: memoTabs.length - 1.0,
  );
  bool _dragging = false;

  @override
  void didUpdateWidget(FloatingTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedIndex != oldWidget.selectedIndex ||
        (widget.reduceMotion && !_dragging)) {
      _settle();
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  void _settle() {
    final target = widget.selectedIndex.toDouble();
    if (widget.reduceMotion) {
      _position.value = target;
      return;
    }
    final distance = (_position.value - target).abs();
    _position.animateTo(
      target,
      duration: Duration(milliseconds: 150 + (distance * 30).round()),
      curve: Curves.easeOutCubic,
    );
  }

  void _endDrag({required bool commit}) {
    if (!_dragging) return;
    _dragging = false;
    final destination = _position.value.round();
    if (commit && destination != widget.selectedIndex) {
      widget.onSelected(destination);
    } else {
      _settle();
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: FloatingGlass(
            child: SizedBox(
              height: 60,
              child: Padding(
                padding: const EdgeInsets.all(5 + FloatingGlass.borderWidth),
                child: LayoutBuilder(builder: _buildTrack),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTrack(BuildContext context, BoxConstraints constraints) {
    final colors = Theme.of(context).colorScheme;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    void follow(double x) {
      final dx = rtl ? constraints.maxWidth - x : x;
      _position.value = dx / constraints.maxWidth * memoTabs.length - 0.5;
    }

    return Semantics(
      container: true,
      explicitChildNodes: true,
      role: SemanticsRole.tabBar,
      // Flutter 已接受的横拖在系统取消时仍会发出 onEnd，先拦下取消事件。
      child: Listener(
        onPointerCancel: (_) => _endDrag(commit: false),
        child: GestureDetector(
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (details) {
            _dragging = true;
            follow(details.localPosition.dx);
          },
          onHorizontalDragUpdate: (details) {
            if (_dragging) follow(details.localPosition.dx);
          },
          onHorizontalDragEnd: (_) => _endDrag(commit: true),
          onHorizontalDragCancel: () => _endDrag(commit: false),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _icons(selected: false, color: colors.onSurfaceVariant),
              // 同一层裁切选中色和实心图标。指示器经过图标中途也保持对比度。
              ClipRRect(
                clipper: _IndicatorClipper(_position, rtl),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color.lerp(colors.primary, Colors.white, 0.10)!,
                        colors.primary,
                      ],
                    ),
                  ),
                  child: _icons(selected: true, color: colors.onPrimary),
                ),
              ),
              Material(
                type: MaterialType.transparency,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < memoTabs.length; i++)
                      Expanded(child: _button(i)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _icons({required bool selected, required Color color}) {
    return ExcludeSemantics(
      child: Row(
        children: [
          for (final (_, icon, filled) in memoTabs)
            Expanded(
              child: Icon(selected ? filled : icon, color: color, size: 25),
            ),
        ],
      ),
    );
  }

  Widget _button(int index) {
    final label = memoTabs[index].$1;
    return Semantics(
      container: true,
      role: SemanticsRole.tab,
      label: label,
      selected: index == widget.selectedIndex,
      button: true,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        // 长按后仍可横拖，鼠标悬停时显示名称。
        triggerMode: TooltipTriggerMode.manual,
        child: InkWell(
          customBorder: const StadiumBorder(),
          splashFactory: NoSplash.splashFactory,
          onTap: () => widget.onSelected(index),
        ),
      ),
    );
  }
}

class _IndicatorClipper extends CustomClipper<RRect> {
  _IndicatorClipper(this.position, this.rtl) : super(reclip: position);

  final Animation<double> position;
  final bool rtl;

  @override
  RRect getClip(Size size) {
    final width = size.width / memoTabs.length;
    final index = rtl ? memoTabs.length - 1 - position.value : position.value;
    return RRect.fromRectAndRadius(
      Rect.fromLTWH(index * width, 0, width, size.height),
      Radius.circular(size.height / 2),
    );
  }

  @override
  bool shouldReclip(_IndicatorClipper oldClipper) =>
      rtl != oldClipper.rtl || position != oldClipper.position;
}
