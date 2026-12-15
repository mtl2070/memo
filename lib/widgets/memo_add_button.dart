import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import 'floating_glass.dart';

class MemoAddButton extends StatelessWidget {
  const MemoAddButton({
    super.key,
    required this.onPressed,
    required this.tooltip,
    required this.heroTag,
  });

  final VoidCallback onPressed;
  final String tooltip;
  final String heroTag;

  @override
  Widget build(BuildContext context) {
    return FloatingGlass(
      circle: true,
      child: FloatingActionButton(
        heroTag: heroTag,
        onPressed: onPressed,
        tooltip: tooltip,
        shape: const CircleBorder(),
        backgroundColor: Colors.transparent,
        foregroundColor: Theme.of(context).colorScheme.primary,
        elevation: 0,
        highlightElevation: 0,
        hoverElevation: 0,
        focusElevation: 0,
        child: const Icon(CupertinoIcons.plus, size: 28),
      ),
    );
  }
}
