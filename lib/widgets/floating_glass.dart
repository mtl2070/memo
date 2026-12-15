import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// 导航栏和新增按钮共用的磨砂背景。高对比度模式使用不透明底色。
class FloatingGlass extends StatelessWidget {
  const FloatingGlass({super.key, required this.child, this.circle = false});

  static const borderWidth = 0.75;
  final Widget child;
  final bool circle;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final contrast = MediaQuery.highContrastOf(context);
    final surface = dark ? colors.surfaceContainerHigh : Colors.white;
    const radius = BorderRadius.all(Radius.circular(32));
    final shape = circle ? BoxShape.circle : BoxShape.rectangle;
    final glass = BackdropFilter(
      enabled: !contrast,
      filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: shape,
          borderRadius: circle ? null : radius,
          border: Border.all(
            width: borderWidth,
            color: contrast
                ? colors.outline
                : Colors.white.withValues(alpha: dark ? 0.18 : 0.86),
          ),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              surface.withValues(alpha: contrast ? 1 : 0.78),
              colors.surface.withValues(alpha: contrast ? 1 : 0.58),
            ],
          ),
        ),
        child: child,
      ),
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: circle ? null : radius,
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: dark ? 0.32 : 0.12),
            blurRadius: 22,
            offset: const Offset(0, 7),
          ),
          BoxShadow(
            color: colors.shadow.withValues(alpha: 0.08),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: circle
          ? ClipOval(child: glass)
          : ClipRRect(borderRadius: radius, child: glass),
    );
  }
}
