import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/ui_feedback.dart';

/// 下拉与 F5 共用同一个 RefreshIndicator，由它合并尚未结束的刷新。
class MemoRefreshIndicator extends StatefulWidget {
  const MemoRefreshIndicator({
    super.key,
    required this.action,
    required this.onRefresh,
    required this.child,
    this.edgeOffset = 0,
  });

  final String action;
  final RefreshCallback onRefresh;
  final Widget child;
  final double edgeOffset;

  /// 只在本页的手动刷新已接管错误提示时，才允许继续展示之前的数据。
  static bool handlesError(BuildContext context, Object error) {
    final refresh = context
        .dependOnInheritedWidgetOfExactType<_RefreshStatus>();
    return refresh != null &&
        (refresh.pending || identical(refresh.error, error));
  }

  @override
  State<MemoRefreshIndicator> createState() => _MemoRefreshIndicatorState();
}

class _MemoRefreshIndicatorState extends State<MemoRefreshIndicator> {
  static const _shortcut = SingleActivator(
    LogicalKeyboardKey.f5,
    includeRepeats: false,
  );
  final _indicator = GlobalKey<RefreshIndicatorState>();
  bool _listening = false;
  bool _visible = false;
  bool _pending = false;
  Object? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // IndexedStack 保留后台标签页，弹窗和二级路由也会覆盖原页面。
    _visible =
        TickerMode.valuesOf(context).enabled &&
        ModalRoute.isCurrentOf(context) != false;
    final listen = _visible && defaultTargetPlatform == TargetPlatform.windows;
    if (_listening == listen) return;
    _listening = listen;
    if (listen) {
      HardwareKeyboard.instance.addHandler(_handleKey);
    } else {
      HardwareKeyboard.instance.removeHandler(_handleKey);
    }
  }

  @override
  void dispose() {
    if (_listening) HardwareKeyboard.instance.removeHandler(_handleKey);
    super.dispose();
  }

  bool _handleKey(KeyEvent event) {
    if (!_shortcut.accepts(event, HardwareKeyboard.instance)) return false;
    _indicator.currentState?.show();
    return true;
  }

  Future<void> _refresh() async {
    setState(() => _pending = true);
    Object? failure;
    try {
      await widget.onRefresh();
    } catch (error) {
      if (mounted && _visible) {
        failure = error;
        showOperationError(context, action: widget.action, error: error);
      }
    } finally {
      if (mounted) {
        setState(() {
          _pending = false;
          _error = failure;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      key: _indicator,
      edgeOffset: widget.edgeOffset,
      onRefresh: _refresh,
      child: _RefreshStatus(
        pending: _pending,
        error: _error,
        child: widget.child,
      ),
    );
  }
}

class _RefreshStatus extends InheritedWidget {
  const _RefreshStatus({
    required this.pending,
    required this.error,
    required super.child,
  });

  final bool pending;
  final Object? error;

  @override
  bool updateShouldNotify(_RefreshStatus oldWidget) =>
      pending != oldWidget.pending || !identical(error, oldWidget.error);
}

/// 让空态也能从任意位置下拉，同时保留原有的居中布局。
class MemoRefreshBody extends StatelessWidget {
  const MemoRefreshBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [SliverFillRemaining(hasScrollBody: false, child: child)],
    );
  }
}
