import '../core/enums.dart';
import '../models/models.dart';
import '../repositories/habit_repository.dart';

class CompletedService {
  CompletedService(this._habitRepo);

  static const pageSize = 50;
  final HabitRepository _habitRepo;

  Future<Map<String, List<CompletedHistoryItem>>> getGroupedByDate({
    int? limit,
    int offset = 0,
  }) async {
    final grouped = <String, List<CompletedHistoryItem>>{};
    final rows = await _habitRepo.completedRecords(
      limit: limit,
      offset: offset,
    );
    for (final row in rows) {
      final date = row['completed_date'] as String;
      final isHabit = row['is_habit'] == 1;
      grouped
          .putIfAbsent(date, () => [])
          .add(
            CompletedHistoryItem(
              id: row['id'] as String,
              title: row['title'] as String,
              isHabit: isHabit,
              completedDate: date,
              goalName: row['goal_name'] as String?,
              priority: isHabit
                  ? null
                  : TaskPriority.fromString(row['priority'] as String),
            ),
          );
    }
    return grouped;
  }
}
