import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/focus_session.dart';

class FocusDial extends StatelessWidget {
  const FocusDial({
    super.key,
    required this.session,
    required this.remaining,
    required this.accent,
  });

  final FocusSession session;
  final Duration remaining;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final seconds = (remaining.inMilliseconds + 999) ~/ 1000;
    final minutes = seconds ~/ 60;
    final rest = seconds % 60;
    final time =
        "${minutes.toString().padLeft(2, '0')}:${rest.toString().padLeft(2, '0')}";
    final phase = session.pausedTime == null
        ? session.phaseName
        : '${session.phaseName}已暂停';
    final round = '${session.round} / ${session.plan.rounds}';
    final diameter = (MediaQuery.sizeOf(context).height * .37).clamp(
      226.0,
      302.0,
    );
    final fraction = remaining.inMilliseconds / session.duration.inMilliseconds;
    return RepaintBoundary(
      child: Semantics(
        label: '$phase，第 ${session.round} 轮，共 ${session.plan.rounds} 轮',
        value: '剩余 $minutes 分 $rest 秒',
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: diameter),
          child: AspectRatio(
            aspectRatio: 1,
            child: CustomPaint(
              painter: _ClockFace(
                progress: fraction,
                accent: accent,
                track: theme.colorScheme.surfaceContainerHighest,
                mark: theme.colorScheme.outline,
              ),
              child: FractionallySizedBox(
                widthFactor: .70,
                heightFactor: .62,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        phase,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: accent,
                          letterSpacing: 1.2,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        time,
                        style: theme.textTheme.displayLarge?.copyWith(
                          fontSize: 70,
                          height: 1.09,
                          fontWeight: FontWeight.w400,
                          letterSpacing: -2.4,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        round,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ClockFace extends CustomPainter {
  const _ClockFace({
    required this.progress,
    required this.accent,
    required this.track,
    required this.mark,
  });

  final double progress;
  final Color accent;
  final Color track;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 5;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 7
      ..color = track;
    canvas.drawCircle(center, radius, stroke);
    if (progress > 0) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        math.pi * 2 * progress,
        false,
        stroke..color = accent,
      );
    }
    final tick = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < 60; i++) {
      final hour = i % 5 == 0;
      final direction = Offset.fromDirection(math.pi * i / 30);
      tick
        ..color = mark.withValues(alpha: hour ? .65 : .28)
        ..strokeWidth = hour ? 1.5 : 1;
      canvas.drawLine(
        center + direction * (radius - 13),
        center + direction * (radius - (hour ? 20 : 16)),
        tick,
      );
    }
  }

  @override
  bool shouldRepaint(_ClockFace oldDelegate) =>
      progress != oldDelegate.progress ||
      accent != oldDelegate.accent ||
      track != oldDelegate.track ||
      mark != oldDelegate.mark;
}
