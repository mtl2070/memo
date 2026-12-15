import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../models/day_plan.dart';
import '../../models/models.dart';

enum _Gesture { move, start, end }

class RemovePlanItemButton extends StatelessWidget {
  const RemovePlanItemButton({
    super.key,
    required this.item,
    required this.onPressed,
  });
  final TodayItem item;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '移除「${item.title}」的安排',
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    icon: const Icon(CupertinoIcons.minus_circle, size: 20),
    padding: EdgeInsets.zero,
    onPressed: onPressed,
  );
}

class PlanTimeline extends StatefulWidget {
  const PlanTimeline({
    super.key,
    required this.controller,
    required this.topInset,
    required this.now,
    required this.blocks,
    required this.items,
    required this.onReady,
    required this.onAdd,
    required this.onEdit,
    required this.onDrop,
    required this.onChange,
    required this.onChecklist,
    required this.onComplete,
    this.onRemoveEarly,
    this.readOnly = false,
  });
  final ScrollController controller;
  final double topInset;
  final int? now;
  final List<PlanBlock> blocks;
  final Map<String, TodayItem> items;
  final VoidCallback onReady;
  final ValueChanged<int> onAdd;
  final ValueChanged<PlanBlock> onEdit;
  final void Function(String, int) onDrop;
  final void Function(PlanBlock, PlanBlock) onChange;
  final ValueChanged<PlanBlock> onChecklist;
  final ValueChanged<TodayItem>? onComplete;
  final void Function(PlanBlock, TodayItem)? onRemoveEarly;
  final bool readOnly;

  static const _scale = 2.0;
  static double y(int minute) => 16 + minute * _scale;
  static int minuteAt(double yOffset) =>
      ((yOffset - y(0)) / _scale).floor().clamp(0, 1440);

  @override
  State<PlanTimeline> createState() => _PlanTimelineState();
}

class _PlanTimelineState extends State<PlanTimeline> {
  final _canvas = GlobalKey();
  int? _hover;
  int? _selectedStart;
  PlanBlock? _original;
  PlanBlock? _preview;
  double _origin = 0;
  _Gesture _gesture = _Gesture.move;

  @override
  void initState() {
    super.initState();
    widget.onReady();
  }

  @override
  void didUpdateWidget(PlanTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.readOnly) {
      _hover = _selectedStart = null;
      _clear();
      return;
    }
    if (_original != null && !widget.blocks.contains(_original)) _clear();
    if (_selectedStart != null &&
        !widget.blocks.any((b) => b.start == _selectedStart)) {
      _selectedStart = null;
    }
  }

  int _minute(double dy) => PlanTimeline.minuteAt(dy).clamp(0, 1439);
  int _dropMinute(Offset offset) {
    final box = _canvas.currentContext!.findRenderObject() as RenderBox;
    return _minute(box.globalToLocal(offset).dy);
  }

  void _begin(PlanBlock block, _Gesture gesture, double y) {
    setState(() {
      _selectedStart = block.start;
      _original = _preview = block;
      _origin = y;
      _gesture = gesture;
    });
  }

  void _drag(double y) {
    final b = _original;
    if (b == null) return;
    final delta = ((y - _origin) / (15 * PlanTimeline._scale)).round() * 15;
    final start = (b.start + delta).clamp(0, 1440 - b.duration);
    setState(
      () => _preview = switch (_gesture) {
        _Gesture.move => b.at(start, start + b.duration),
        _Gesture.start => b.at((b.start + delta).clamp(0, b.end - 15), b.end),
        _Gesture.end => b.at(
          b.start,
          (b.end + delta).clamp(b.start + 15, 1440),
        ),
      },
    );
  }

  void _clear() {
    _original = null;
    _preview = null;
  }

  void _finish() {
    final old = _original, next = _preview;
    setState(_clear);
    if (old != null &&
        next != null &&
        (old.start != next.start || old.end != next.end)) {
      if (next.issue(widget.blocks.where((b) => b != old)) == null) {
        _selectedStart = next.start;
      }
      widget.onChange(old, next);
    }
  }

  Widget _handle(PlanBlock block, bool start, Color color) {
    return Positioned(
      top: start ? 0 : null,
      bottom: start ? null : 0,
      left: start ? 8 : null,
      // 短时间段的右侧仍要能独立勾选，手柄不占用按钮的触控区域。
      right: start ? null : 72,
      child: GestureDetector(
        key: ValueKey('plan-${start ? 'start' : 'end'}-${block.start}'),
        dragStartBehavior: DragStartBehavior.down,
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: (event) => _begin(
          block,
          start ? _Gesture.start : _Gesture.end,
          event.globalPosition.dy,
        ),
        onVerticalDragUpdate: (event) => _drag(event.globalPosition.dy),
        onVerticalDragEnd: (_) => _finish(),
        onVerticalDragCancel: () => setState(_clear),
        child: SizedBox(
          width: 40,
          height: 20,
          child: Align(
            alignment: start ? Alignment.topCenter : Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 3),
              width: 24,
              height: 3,
              decoration: BoxDecoration(
                color: color.withValues(alpha: .48),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _checkbox(TodayItem item, PlanBlock block) {
    final remove = widget.onRemoveEarly;
    if (item.completedEarly && remove != null && !widget.readOnly) {
      return RemovePlanItemButton(
        item: item,
        onPressed: () => remove(block, item),
      );
    }
    final complete = widget.readOnly || item.completedEarly
        ? null
        : widget.onComplete;
    final label = '${item.title} ${block.range}';
    final checkbox = Checkbox(
      value: item.completed,
      semanticLabel: complete == null
          ? label
          : '${item.completed ? '撤销完成' : '完成'}$label',
      onChanged: complete == null ? null : (_) => complete(item),
    );
    if (complete != null) return checkbox;
    // 禁用的勾选框不消费轻触，避免误触下层时间段的编辑入口。
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: () {},
      child: checkbox,
    );
  }

  Widget _expandedBlock(PlanBlock block, List<TodayItem> items, Color accent) {
    final theme = Theme.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          block.range,
          maxLines: 1,
          style: theme.textTheme.labelSmall?.copyWith(
            color: accent,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        if (block.name.isNotEmpty)
          Text(
            block.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        for (final item in items)
          SizedBox(
            height: 44,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      decoration: item.completed
                          ? TextDecoration.lineThrough
                          : null,
                      color: item.completed
                          ? theme.colorScheme.onSurfaceVariant
                          : null,
                    ),
                  ),
                ),
                _checkbox(item, block),
              ],
            ),
          ),
      ],
    );
  }

  Widget _details(Iterable<TodayItem> items) => Text.rich(
    TextSpan(
      children: [
        for (final (i, item) in items.indexed) ...[
          if (i > 0) const TextSpan(text: ' · '),
          TextSpan(
            text: item.title,
            style: item.completedEarly
                ? const TextStyle(decoration: TextDecoration.lineThrough)
                : null,
          ),
        ],
      ],
    ),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: Theme.of(context).textTheme.bodySmall,
  );

  Widget _tile(PlanBlock original) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dragging = original == _original;
    final block = dragging ? _preview! : original;
    final now = widget.now;
    final current = now != null && block.start <= now && now < block.end;
    final invalid =
        dragging &&
        block.issue(widget.blocks.where((b) => b != original)) != null;
    final entries = [
      for (final key in block.keys)
        if (widget.items[key] case final item?) item,
    ];
    final done = entries.isNotEmpty && entries.every((item) => item.completed);
    final accent = invalid
        ? colors.error
        : done
        ? colors.tertiary
        : colors.primary;
    final background = Color.alphaBlend(
      accent.withValues(
        alpha: dragging
            ? .22
            : current
            ? .16
            : .065,
      ),
      colors.surface,
    );
    final title = block.name.isNotEmpty
        ? block.name
        : entries.isEmpty
        ? '自由安排'
        : entries.first.title;
    final height = block.duration * PlanTimeline._scale - 3;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final expanded =
        !dragging &&
        entries.length > 1 &&
        height >=
            (64 + entries.length * 44) * scale.clamp(1.0, double.infinity);
    final showRange = height >= 56 * scale;
    final showDetails =
        height >= 84 * scale &&
        entries.isNotEmpty &&
        (entries.length > 1 || entries.first.title != title);
    final label = dragging ? block.range : title;
    final strike =
        done ||
        (block.name.isEmpty && entries.firstOrNull?.completedEarly == true);
    final style = theme.textTheme.titleSmall?.copyWith(
      fontWeight: FontWeight.w600,
      color: strike ? colors.onSurfaceVariant : colors.onSurface,
      decoration: strike ? TextDecoration.lineThrough : null,
    );
    return Positioned(
      key: ValueKey('plan-block-${original.start}'),
      top: PlanTimeline.y(block.start) + 1.5,
      left: 64,
      right: 14,
      height: height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.readOnly
            ? (entries.isEmpty ? null : () => widget.onChecklist(original))
            : () {
                _deselect();
                widget.onEdit(original);
              },
        onLongPressStart: widget.readOnly
            ? null
            : (e) => _begin(original, _Gesture.move, e.globalPosition.dy),
        onLongPressMoveUpdate: widget.readOnly
            ? null
            : (e) => _drag(e.globalPosition.dy),
        onLongPressEnd: widget.readOnly ? null : (_) => _finish(),
        onLongPressCancel: widget.readOnly
            ? null
            : () {
                if (_gesture == _Gesture.move && _original == original) {
                  setState(_clear);
                }
              },
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(11),
            side: BorderSide(
              color: accent.withValues(alpha: dragging || current ? .8 : .14),
              width: current ? 1.4 : 1,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                left: 12,
                right: 4,
                child: expanded
                    ? _expandedBlock(block, entries, accent)
                    : Row(
                        children: [
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (showRange && !dragging)
                                  Text(
                                    block.range,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: accent,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                Flexible(
                                  child: Align(
                                    alignment: Alignment.centerLeft,
                                    heightFactor: 1,
                                    child: Text(
                                      label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: style,
                                    ),
                                  ),
                                ),
                                if (showDetails && !dragging)
                                  _details(
                                    entries.skip(block.name.isEmpty ? 1 : 0),
                                  ),
                              ],
                            ),
                          ),
                          if (entries.length == 1)
                            _checkbox(entries.first, block)
                          else if (entries.length > 1)
                            TextButton(
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: const Size(44, 28),
                              ),
                              onPressed: () => widget.onChecklist(original),
                              child: Text(
                                '${entries.where((e) => e.completed).length}/${entries.length}',
                                semanticsLabel: '查看${entries.length}项待办',
                                maxLines: 1,
                              ),
                            ),
                        ],
                      ),
              ),
              if (dragging || _selectedStart == original.start) ...[
                _handle(original, true, accent),
                _handle(original, false, accent),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _deselect() {
    if (_selectedStart != null) setState(() => _selectedStart = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final y = PlanTimeline.y;
    final now = widget.now;
    final hover = _hover;
    final target = hover == null
        ? null
        : widget.blocks
                  .where((b) => b.start <= hover && hover < b.end)
                  .firstOrNull ??
              PlanBlock.freeAt(widget.blocks, hover ~/ 15 * 15);
    final timeStyle = theme.textTheme.labelSmall?.copyWith(
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return NotificationListener<ScrollStartNotification>(
      onNotification: (_) {
        _deselect();
        return false;
      },
      child: SingleChildScrollView(
        controller: widget.controller,
        padding: EdgeInsets.only(
          top: widget.topInset,
          bottom: MediaQuery.paddingOf(context).bottom + 12,
        ),
        child: DragTarget<String>(
          onWillAcceptWithDetails: (_) => !widget.readOnly,
          onMove: (event) {
            if (widget.readOnly) return;
            final minute = _dropMinute(event.offset);
            if (_hover != minute) setState(() => _hover = minute);
          },
          onLeave: (_) => setState(() => _hover = null),
          onAcceptWithDetails: (event) {
            if (widget.readOnly) return;
            setState(() => _hover = null);
            widget.onDrop(event.data, _dropMinute(event.offset));
          },
          builder: (context, _, _) => SizedBox(
            key: _canvas,
            height: y(1440) + 16,
            width: double.infinity,
            child: Stack(
              children: [
                if (!widget.readOnly)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (e) {
                        _deselect();
                        widget.onAdd(_minute(e.localPosition.dy) ~/ 15 * 15);
                      },
                    ),
                  ),
                IgnorePointer(
                  child: Stack(
                    children: [
                      for (var hour = 0; hour <= 24; hour++) ...[
                        Positioned(
                          left: 64,
                          right: 14,
                          top: y(hour * 60),
                          child: const Divider(),
                        ),
                        if (hour < 24)
                          Positioned(
                            left: 64,
                            right: 14,
                            top: y(hour * 60 + 30),
                            child: Divider(
                              color: colors.outlineVariant.withValues(
                                alpha: .45,
                              ),
                            ),
                          ),
                        if (now == null || (hour * 60 - now).abs() > 11)
                          Positioned(
                            top: y(hour * 60) - 12,
                            left: 6,
                            width: 52,
                            height: 24,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  planTime(hour * 60),
                                  style: timeStyle,
                                ),
                              ),
                            ),
                          ),
                      ],
                      if (now != null)
                        Positioned(
                          top: y(now),
                          left: 55,
                          right: 14,
                          child: ColoredBox(
                            color: colors.error,
                            child: const SizedBox(height: 1),
                          ),
                        ),
                    ],
                  ),
                ),
                for (final b in widget.blocks)
                  if (b != _original) _tile(b),
                if (_original != null) _tile(_original!),
                if (target != null)
                  Positioned(
                    top: y(target.start),
                    height: target.duration * PlanTimeline._scale,
                    left: 64,
                    right: 14,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(11),
                          color: colors.primary.withValues(alpha: .15),
                          border: Border.all(color: colors.primary, width: 2),
                        ),
                      ),
                    ),
                  ),
                if (now != null)
                  Positioned(
                    left: 5,
                    top: y(now) - 11,
                    height: 22,
                    width: 54,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.error,
                          borderRadius: BorderRadius.circular(9),
                        ),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              planTime(now),
                              style: timeStyle?.copyWith(
                                color: colors.onError,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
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
