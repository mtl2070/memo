import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

void showOperationError(
  BuildContext context, {
  required String action,
  required Object error,
}) {
  if (!context.mounted) return;
  final details = kDebugMode ? '：$error' : '，请稍后重试';
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text('$action失败$details'),
        behavior: SnackBarBehavior.floating,
      ),
    );
}
