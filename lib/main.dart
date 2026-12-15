import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'core/theme.dart';
import 'database/database_helper.dart';
import 'providers/providers.dart';
import 'screens/goals/goal_detail_screen.dart';
import 'screens/goals/goal_form_screen.dart';
import 'screens/shell_screen.dart';
import 'screens/trash/trash_screen.dart';
import 'utils/date_utils.dart';

const _launchLogo = ExactAssetImage('assets/launch_logo.png');

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrintStack(stackTrace: details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('未处理的异步异常: $error');
    debugPrintStack(stackTrace: stack);
    return true;
  };
  ErrorWidget.builder = (details) => const _FriendlyErrorWidget();

  // Keep the native launch surface until Flutter can paint the same icon.
  binding.deferFirstFrame();
  runApp(ProviderScope(child: MemoApp(initialization: _initializeApp())));
  binding.addPostFrameCallback((_) async {
    try {
      await precacheImage(_launchLogo, binding.rootElement!);
    } finally {
      binding.allowFirstFrame();
    }
  });
}

Future<void> _initializeApp() async {
  if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  await DatabaseHelper.instance.database;
}

class MemoApp extends ConsumerStatefulWidget {
  const MemoApp({
    super.key,
    required this.initialization,
    this.startBackgroundServices = true,
  });

  final Future<void> initialization;
  final bool startBackgroundServices;

  @override
  ConsumerState<MemoApp> createState() => _MemoAppState();
}

class _MemoAppState extends ConsumerState<MemoApp> {
  late Future<void> _initialization;
  var _servicesBootstrapped = false;

  @override
  void initState() {
    super.initState();
    _initialization = widget.initialization;
  }

  void _retryInitialization() {
    setState(() {
      _initialization = _initializeApp();
    });
  }

  Future<void> _bootstrapServices() async {
    try {
      await ref.read(trashRepositoryProvider).purgeExpired();
    } catch (error) {
      debugPrint('回收站清理失败: $error');
    }
    try {
      final notifications = ref.read(notificationServiceProvider);
      await notifications.initialize();
      if (await notifications.isEnabled()) {
        final result = await notifications.rescheduleAll();
        if (!result.isSuccess) {
          debugPrint('通知恢复失败: ${result.message}');
        }
      }
    } catch (error) {
      debugPrint('通知初始化失败: $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Memo 目标待办',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeMode.system,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      routerConfig: _router,
      builder: (context, router) => FutureBuilder<void>(
        future: _initialization,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const _LaunchSurface();
          }
          if (snapshot.hasError) {
            return _StartupErrorScreen(
              error: snapshot.error!,
              onRetry: _retryInitialization,
            );
          }
          if (widget.startBackgroundServices && !_servicesBootstrapped) {
            _servicesBootstrapped = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _bootstrapServices();
            });
          }
          return _LaunchTransition(child: router!);
        },
      ),
    );
  }
}

class _LaunchTransition extends ConsumerStatefulWidget {
  const _LaunchTransition({required this.child});

  final Widget child;

  @override
  ConsumerState<_LaunchTransition> createState() => _LaunchTransitionState();
}

class _LaunchTransitionState extends ConsumerState<_LaunchTransition> {
  bool _ready = false;

  @override
  Widget build(BuildContext context) {
    // Only gate the first read. Refreshes and resumed sessions keep their route.
    if (!_ready) {
      final today = ref.watch(
        todaySummaryProvider(DateUtilsHelper.todayString()),
      );
      _ready = today.hasValue || today.hasError;
    }
    final reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        View.of(context).platformDispatcher.accessibilityFeatures.reduceMotion;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: _ready ? 1 : 0),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 320),
      builder: (context, progress, child) =>
          _LaunchSurface(progress: progress, child: child),
      child: widget.child,
    );
  }
}

class _LaunchSurface extends StatelessWidget {
  const _LaunchSurface({this.progress = 0, this.child});

  final double progress;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    const reveal = Interval(.1, 1, curve: Cubic(.2, .73, .22, 1));
    final enter = reveal.transform(progress);
    final exit = const Interval(
      0,
      .65,
      curve: Curves.easeInOut,
    ).transform(progress);
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (exit < 1)
            Center(
              child: Transform.scale(
                scale: 1 - exit * .16,
                child: Opacity(
                  opacity: 1 - exit,
                  child: const Image(
                    image: _launchLogo,
                    width: 88,
                    height: 88,
                    semanticLabel: '正在准备 Memo',
                  ),
                ),
              ),
            ),
          if (child != null)
            IgnorePointer(
              ignoring: enter == 0,
              child: Opacity(
                opacity: enter,
                child: Transform.translate(
                  offset: Offset(0, 8 * (1 - enter)),
                  child: child,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StartupErrorScreen extends StatelessWidget {
  const _StartupErrorScreen({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.storage_rounded,
                    size: 52,
                    color: Theme.of(context).colorScheme.error,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    'Memo 暂时无法启动',
                    style: Theme.of(context).textTheme.headlineSmall,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    '本地数据没有被删除。请重试；如果问题持续，可保留数据文件后再联系支持。',
                    textAlign: TextAlign.center,
                  ),
                  if (kDebugMode) ...[
                    const SizedBox(height: 12),
                    SelectableText(
                      '$error',
                      maxLines: 4,
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh),
                    label: const Text('重新尝试'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FriendlyErrorWidget extends StatelessWidget {
  const _FriendlyErrorWidget();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFFF8FAFC),
      child: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            '这个页面暂时遇到了问题，请返回后重试。',
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }
}

final _router = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(path: '/', builder: (context, state) => const ShellScreen()),
    GoRoute(
      path: '/goals/new',
      builder: (context, state) => const GoalFormScreen(),
    ),
    GoRoute(
      path: '/goals/:id/edit',
      builder: (context, state) {
        final id = state.pathParameters['id']!;
        return GoalFormScreen(goalId: id);
      },
    ),
    GoRoute(
      path: '/goals/:id',
      builder: (context, state) {
        final id = state.pathParameters['id']!;
        return GoalDetailScreen(goalId: id);
      },
    ),
    GoRoute(path: '/trash', builder: (context, state) => const TrashScreen()),
  ],
);
