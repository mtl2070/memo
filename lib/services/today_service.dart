import '../models/models.dart';
import '../repositories/goal_repository.dart';
import '../repositories/habit_repository.dart';
import '../repositories/task_repository.dart';
import '../services/today_order_service.dart';
import '../utils/date_utils.dart';

class TodayService {
  TodayService(
    this._taskRepo,
    this._habitRepo,
    this._goalRepo,
    this._orderService,
  );

  final TaskRepository _taskRepo;
  final HabitRepository _habitRepo;
  final GoalRepository _goalRepo;
  final TodayOrderService _orderService;

  Future<List<TodayItem>> getTodayItems([String? date]) async {
    final today = date ?? DateUtilsHelper.todayString();
    final day = DateTime.parse(today);
    final yesterday = DateUtilsHelper.todayString(
      DateTime(day.year, day.month, day.day - 1),
    );
    final tasks = await _taskRepo.getTasksForToday(today);
    final habits = await _habitRepo.getDueWithGoals(today);
    final goalNames = tasks.any((t) => t.goalId != null)
        ? {for (final g in await _goalRepo.getAllGoals()) g.id: g.name}
        : const <String, String>{};

    final items = <TodayItem>[];

    for (final task in tasks) {
      items.add(
        TodayItem(
          id: task.id,
          title: task.title,
          isHabit: false,
          completed: false,
          goalName: goalNames[task.goalId],
          priority: task.priority,
          createdAt: task.createdAt,
          updatedAt: task.updatedAt,
          startDate: task.startDate,
          dueDate: task.dueDate,
          tags: task.tags,
          startsToday: task.startDate == today,
          isDueToday: task.dueDate == today,
          justTurnedOverdue: task.dueDate == yesterday,
          isOverdue: task.dueDate != null && task.dueDate!.compareTo(today) < 0,
        ),
      );
    }

    for (final (:habit, :goalName) in habits) {
      items.add(
        TodayItem(
          id: habit.id,
          title: habit.title,
          isHabit: true,
          completed: false,
          goalName: goalName,
          createdAt: habit.createdAt,
        ),
      );
    }

    final orderKeys = await _orderService.loadOrderKeys();
    return _orderService.applyOrder(items, orderKeys);
  }

  Future<int> getTodayCompletedCount([String? date]) async {
    final today = date ?? DateUtilsHelper.todayString();
    final tasksCompleted = await _taskRepo.countTodayTasksCompletedOn(today);
    final habitsCompleted = await _habitRepo.countCompletionsOn(today);
    return tasksCompleted + habitsCompleted;
  }

  Future<int> getTodayTotalCount([String? date]) async {
    final today = date ?? DateUtilsHelper.todayString();
    final incomplete = await getTodayItems(today);
    final completed = await getTodayCompletedCount(today);
    return incomplete.length + completed;
  }

  Future<void> saveItemOrder(List<TodayItem> items, TodayItem moved) =>
      _orderService.saveGroupOrder(items, moved);

  Future<void> clearItemOrder(TodayItem item) async {
    await _orderService.removeItemKey(item);
  }
}
