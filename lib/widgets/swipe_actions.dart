import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

class RowAction {
  const RowAction({
    required this.label,
    required this.semanticLabel,
    required this.icon,
    required this.onPressed,
    this.destructive = false,
  });

  final String label;
  final String semanticLabel;
  final IconData icon;
  final VoidCallback onPressed;
  final bool destructive;
}

/// A horizontal swipe only opens the buttons. Touch, mouse, keyboard and
/// screen-reader shortcuts all invoke the same [RowAction] callbacks.
class SwipeActions extends StatefulWidget {
  const SwipeActions({
    super.key,
    required this.label,
    required this.actions,
    required this.child,
    this.onTap,
  });

  final String label;
  final List<RowAction> actions;
  final Widget child;
  final VoidCallback? onTap;

  @override
  State<SwipeActions> createState() => _SwipeActionsState();
}

class _SwipeActionsState extends State<SwipeActions>
    with SingleTickerProviderStateMixin {
  static const double _actionExtent = 48;
  static const double _edgeInset = 4;
  late final AnimationController _motion;
  bool _open = false;
  bool _showFocus = false;

  @override
  void initState() {
    super.initState();
    _motion = AnimationController(vsync: this);
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  void _setOpen(bool open) {
    if (open != _open) setState(() => _open = open);
    final target = open ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _motion.value = target;
      return;
    }
    final remaining = (target - _motion.value).abs();
    _motion.animateTo(
      target,
      duration: Duration(milliseconds: (100 + 110 * remaining).round()),
      curve: Curves.easeOutCubic,
    );
  }

  void _invoke(RowAction action) {
    _setOpen(false);
    action.onPressed();
  }

  void _activate() {
    final onTap = widget.onTap;
    if (onTap == null) {
      _setOpen(!_open);
    } else {
      if (_open) _setOpen(false);
      onTap();
    }
  }

  Future<void> _showAllActions() async {
    final selected = await showModalBottomSheet<RowAction>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              widget.label,
              style: Theme.of(sheetContext).textTheme.titleMedium,
            ),
          ),
          for (final action in widget.actions)
            ListTile(
              leading: Icon(action.icon),
              title: Text(action.label, semanticsLabel: action.semanticLabel),
              textColor: action.destructive
                  ? Theme.of(sheetContext).colorScheme.error
                  : null,
              onTap: () => Navigator.pop(sheetContext, action),
            ),
        ],
      ),
    );
    if (mounted && selected != null) _invoke(selected);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.actions.isEmpty) {
      return widget.onTap == null
          ? widget.child
          : InkWell(onTap: widget.onTap, child: widget.child);
    }
    final colors = Theme.of(context).colorScheme;
    final cardShape =
        CardTheme.of(context).shape ??
        const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12)),
        );
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth =
            widget.actions.length * _actionExtent + 2 * _edgeInset;
        final useSheet =
            totalWidth + _actionExtent > constraints.maxWidth ||
            MediaQuery.textScalerOf(context).scale(14) > 24;
        final width = math.min(
          constraints.maxWidth,
          useSheet ? _actionExtent + 2 * _edgeInset : totalWidth,
        );
        final actions = useSheet
            ? [
                RowAction(
                  label: '操作',
                  semanticLabel: '${widget.label}的操作',
                  icon: CupertinoIcons.ellipsis,
                  onPressed: _showAllActions,
                ),
              ]
            : widget.actions;
        final buttons = Padding(
          padding: const EdgeInsets.symmetric(horizontal: _edgeInset),
          child: Row(
            children: [
              for (final action in actions)
                Expanded(
                  child: Center(
                    child: Tooltip(
                      message: action.label,
                      excludeFromSemantics: true,
                      child: IconButton(
                        onPressed: useSheet
                            ? action.onPressed
                            : () => _invoke(action),
                        icon: Icon(
                          action.icon,
                          semanticLabel: action.semanticLabel,
                        ),
                        iconSize: 19,
                        style: IconButton.styleFrom(
                          foregroundColor: action.destructive
                              ? colors.error
                              : colors.onSurfaceVariant,
                          backgroundColor: action.destructive
                              ? Color.alphaBlend(
                                  colors.error.withValues(alpha: 0.09),
                                  colors.surface,
                                )
                              : colors.surfaceContainerHigh,
                          shape: const CircleBorder(),
                          minimumSize: const Size.square(36),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.padded,
                          visualDensity: VisualDensity.standard,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
        return TapRegion(
          onTapOutside: _open ? (_) => _setOpen(false) : null,
          child: FocusableActionDetector(
            onShowFocusHighlight: (value) => setState(() => _showFocus = value),
            shortcuts: const {
              SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
              SingleActivator(LogicalKeyboardKey.f10, shift: true):
                  _ShowActionsIntent(),
              SingleActivator(LogicalKeyboardKey.contextMenu):
                  _ShowActionsIntent(),
              SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(
                onInvoke: (_) {
                  _activate();
                  return null;
                },
              ),
              _ShowActionsIntent: CallbackAction<_ShowActionsIntent>(
                onInvoke: (_) {
                  _setOpen(true);
                  return null;
                },
              ),
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  _setOpen(false);
                  return null;
                },
              ),
            },
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              label: widget.label,
              onTap: widget.onTap == null ? null : _activate,
              customSemanticsActions: {
                for (final action in widget.actions)
                  CustomSemanticsAction(label: action.semanticLabel): () =>
                      _invoke(action),
              },
              child: ClipPath(
                clipper: ShapeBorderClipper(shape: cardShape),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  onTap: _activate,
                  onSecondaryTap: () => _setOpen(true),
                  onHorizontalDragStart: (_) => _motion.stop(),
                  onHorizontalDragUpdate: (details) {
                    final delta = details.primaryDelta ?? 0;
                    _motion.value = (_motion.value - delta / width).clamp(
                      0.0,
                      1.0,
                    );
                  },
                  onHorizontalDragCancel: () => _setOpen(_open),
                  onHorizontalDragEnd: (details) {
                    final velocity = details.primaryVelocity ?? 0;
                    _setOpen(
                      velocity.abs() >= 400
                          ? velocity < 0
                          : _motion.value >= (_open ? 0.65 : 0.35),
                    );
                  },
                  child: Container(
                    foregroundDecoration:
                        _showFocus && cardShape is OutlinedBorder
                        ? ShapeDecoration(
                            shape: cardShape.copyWith(
                              side: BorderSide(color: colors.primary, width: 2),
                            ),
                          )
                        : null,
                    child: AnimatedBuilder(
                      animation: _motion,
                      child: widget.child,
                      builder: (context, child) {
                        final reveal = width * _motion.value;
                        return Stack(
                          children: [
                            ExcludeFocus(
                              excluding: _open,
                              child: ClipRect(
                                clipper: _ContentClipper(reveal),
                                child: Transform.translate(
                                  offset: Offset(-8 * _motion.value, 0),
                                  child: child,
                                ),
                              ),
                            ),
                            if (reveal > 0)
                              Positioned(
                                top: 0,
                                bottom: 0,
                                right: reveal - width,
                                width: width,
                                child: ExcludeFocus(
                                  excluding: !_open,
                                  child: ExcludeSemantics(
                                    excluding: !_open,
                                    child: IgnorePointer(
                                      ignoring: !_open,
                                      child: buttons,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ShowActionsIntent extends Intent {
  const _ShowActionsIntent();
}

class _ContentClipper extends CustomClipper<Rect> {
  const _ContentClipper(this.reveal);

  final double reveal;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width - reveal, size.height);

  @override
  bool shouldReclip(_ContentClipper oldClipper) => oldClipper.reveal != reveal;
}
