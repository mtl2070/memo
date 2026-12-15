import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../../widgets/memo_app_bar.dart';

/// 两行工具覆盖在滚动内容上。内容只在起点留白，推拉时不改变视口和拖放坐标。
class TodayViewport extends StatefulWidget {
  const TodayViewport({
    super.key,
    required this.dateBar,
    required this.leading,
    required this.viewSwitch,
    required this.actions,
    this.tray,
    required this.child,
  });

  static const dateHeight = MemoAppBar.toolbarHeight;
  static const toolbarHeight = 44.0;
  static const height = dateHeight + toolbarHeight;
  static const trayHeight = 54.0;

  final Widget dateBar;
  final Widget? leading;
  final Widget viewSwitch;
  final List<Widget> actions;
  final Widget? tray;
  final Widget child;

  @override
  State<TodayViewport> createState() => _TodayViewportState();
}

class _TodayViewportState extends State<TodayViewport>
    with SingleTickerProviderStateMixin {
  late final _hidden = AnimationController.unbounded(vsync: this);
  bool _browsing = false;
  double get _extent =>
      TodayViewport.height +
      (widget.tray == null ? 0 : TodayViewport.trayHeight);

  @override
  void didUpdateWidget(TodayViewport oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tray != null &&
        widget.tray == null &&
        _hidden.value > _extent) {
      _hidden.value = _extent;
    }
  }

  @override
  void dispose() {
    _hidden.dispose();
    super.dispose();
  }

  void _settle(double offset) {
    const first = TodayViewport.dateHeight;
    final value = _hidden.value;
    final target = offset < first || value < first / 2
        ? 0.0
        : offset < _extent || value < (first + _extent) / 2
        ? first
        : _extent;
    if (value == target) return;
    if (MediaQuery.disableAnimationsOf(context) ||
        View.of(
          context,
        ).platformDispatcher.accessibilityFeatures.reduceMotion) {
      _hidden.value = target;
    } else {
      _hidden.animateTo(
        target,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOutCubic,
      );
    }
  }

  bool _scroll(ScrollNotification event) {
    final metrics = event.metrics;
    if (event.depth != 0 || metrics.axis != Axis.vertical) return false;
    // 只跟随用户浏览及其惯性，忽略定位到当前时间、程序跳转和排序时的自动滚动。
    if (event is UserScrollNotification &&
        event.direction != ScrollDirection.idle) {
      _browsing = true;
    }
    final offset = metrics.pixels - metrics.minScrollExtent;
    if (event is ScrollUpdateNotification) {
      if (event.dragDetails != null) _browsing = true;
      if (offset <= 0) {
        if (_hidden.value != 0) _hidden.value = 0;
      } else if (_browsing) {
        final max = metrics.maxScrollExtent - metrics.minScrollExtent;
        final before = offset - (event.scrollDelta ?? 0);
        final delta = offset.clamp(0.0, max) - before.clamp(0.0, max);
        final next = (_hidden.value + delta).clamp(
          0.0,
          offset.clamp(0.0, _extent),
        );
        if (next != _hidden.value) _hidden.value = next;
      }
    } else if (event is ScrollEndNotification && _browsing) {
      _browsing = false;
      _settle(offset);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (event) {
        // 勾完或移除多项后，列表可能直接缩回起点，不产生滚动手势。
        if (event.depth == 0 &&
            event.metrics.axis == Axis.vertical &&
            event.metrics.extentBefore == 0 &&
            _hidden.value != 0) {
          _hidden.value = 0;
        }
        return false;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _scroll,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            widget.child,
            AnimatedBuilder(
              animation: _hidden,
              builder: (context, child) => Positioned(
                top: -_hidden.value,
                left: 0,
                right: 0,
                child: child!,
              ),
              child: Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: TodayViewport.dateHeight,
                      child: widget.dateBar,
                    ),
                    SizedBox(
                      height: TodayViewport.toolbarHeight,
                      child: Row(
                        children: [
                          SizedBox(
                            width: 96,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: widget.leading,
                            ),
                          ),
                          Expanded(child: Center(child: widget.viewSwitch)),
                          SizedBox(
                            width: 96,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: widget.actions,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (widget.tray != null)
                      SizedBox(
                        height: TodayViewport.trayHeight,
                        child: widget.tray,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
