import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../providers/providers.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/memo_add_button.dart';
import '../../widgets/memo_app_bar.dart';
import '../../widgets/memo_refresh_indicator.dart';
import 'goal_components.dart';

class GoalsScreen extends ConsumerWidget {
  const GoalsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final goalsAsync = ref.watch(goalsWithProgressProvider);

    return Scaffold(
      appBar: const MemoAppBar(title: Text('长期目标')),
      floatingActionButton: MemoAddButton(
        heroTag: 'goals_fab',
        onPressed: () => context.push('/goals/new'),
        tooltip: '新建目标',
      ),
      body: MemoRefreshIndicator(
        action: '刷新目标',
        onRefresh: () => ref.refresh(goalsWithProgressProvider.future),
        child: goalsAsync.whenStable(
          keepDataOnError: true,
          onRetry: () => ref.invalidate(goalsWithProgressProvider),
          data: (goals) {
            if (goals.isEmpty) {
              return const MemoRefreshBody(
                child: EmptyState(icon: CupertinoIcons.flag, title: '暂无长期目标'),
              );
            }
            return ListView.separated(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                MediaQuery.paddingOf(context).bottom + 72,
              ),
              itemCount: goals.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final item = goals[index];
                return GoalSummary(
                  goal: item.goal,
                  progress: item.progress,
                  phaseCount: item.phaseCount,
                  completedPhaseCount: item.completedPhaseCount,
                  habitCount: item.habitCount,
                  onTap: () => context.push('/goals/${item.goal.id}'),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
