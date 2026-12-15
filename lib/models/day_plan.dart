import 'dart:convert';

String planTime(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

class PlanBlock {
  const PlanBlock(this.start, this.end, {this.name = '', this.keys = const []});

  // 本地当天的分钟数，结束点可为 24:00。关联键沿用 TodayOrderService.itemKey。
  final int start;
  final int end;
  final String name;
  final List<String> keys;

  int get duration => end - start;
  String get range => '${planTime(start)}–${planTime(end)}';

  PlanBlock at(int from, int to) => PlanBlock(from, to, name: name, keys: keys);
  PlanBlock withKeys(List<String> items) =>
      PlanBlock(start, end, name: name, keys: items);

  String? issue(Iterable<PlanBlock> others) {
    if (start < 0 || end > 1440 || end <= start) return '结束时间须晚于开始时间，且不跨天';
    if (duration < 15) return '时间段至少 15 分钟';
    for (final other in others) {
      if (start < other.end && end > other.start) {
        return '与 ${other.range} 重叠，请调整时间';
      }
    }
    return null;
  }

  static List<PlanBlock> replace(
    List<PlanBlock> blocks,
    PlanBlock? old,
    PlanBlock? next,
  ) => [
    for (final b in blocks)
      if (b != old) b,
    ?next,
  ]..sort((a, b) => a.start.compareTo(b.start));

  // 在选定时间附近找不跨越下一个安排的空位。
  static PlanBlock? freeAt(List<PlanBlock> blocks, int start) {
    if (start < 0 || start > 1425) return null;
    var end = (start + 60).clamp(0, 1440);
    for (final block in blocks) {
      if (block.end <= start) continue;
      if (block.start < start + 15) return null;
      end = end.clamp(start, block.start);
      break;
    }
    return PlanBlock(start, end);
  }

  static PlanBlock? nextFree(List<PlanBlock> blocks, int now) {
    final from = (now ~/ 15) * 15;
    for (var i = 0; i < 96; i++) {
      final slot = freeAt(blocks, (from + i * 15) % 1440);
      if (slot != null) return slot;
    }
    return null;
  }

  // 优先向后找屏内空档。若下一段已在屏外，取较近的一侧，避免深夜跳回零点。
  static PlanBlock? nearView(
    List<PlanBlock> blocks,
    int minute,
    int visibleEnd,
  ) {
    final anchor = minute ~/ 15 * 15;
    PlanBlock? before;
    for (var at = 0; at <= 1425; at += 15) {
      final slot = freeAt(blocks, at);
      if (slot == null) continue;
      if (at < anchor) {
        // 相同结束时间保留时长较长的候选段。
        if (before == null || slot.end > before.end) before = slot;
        continue;
      }
      if (at + 15 <= visibleEnd ||
          before == null ||
          at - anchor <= anchor - before.end) {
        return slot;
      }
      break;
    }
    return before;
  }

  static String encode(List<PlanBlock> blocks, {bool template = false}) {
    final json = jsonEncode([
      for (final b in blocks)
        {
          'start': b.start,
          'end': b.end,
          'name': b.name,
          if (!template) 'keys': b.keys,
        },
    ]);
    decode(json, template: template);
    return json;
  }

  static List<PlanBlock> decode(String json, {bool template = false}) {
    const error = FormatException('时间段或关联事项无效');
    final data = jsonDecode(json);
    if (data is! List || data.length > 96 || (template && data.isEmpty)) {
      throw error;
    }
    final result = <PlanBlock>[];
    for (final row in data) {
      if (row is! Map || row.length != (template ? 3 : 4)) throw error;
      final start = row['start'], end = row['end'], name = row['name'];
      final keys = template ? const [] : row['keys'];
      if (start is! int ||
          end is! int ||
          name is! String ||
          keys is! List ||
          keys.any(
            (key) =>
                key is! String ||
                key.length < 3 ||
                !(key.startsWith('t:') || key.startsWith('h:')),
          ) ||
          keys.toSet().length != keys.length) {
        throw error;
      }
      final block = PlanBlock(
        start,
        end,
        name: name,
        keys: List<String>.from(keys),
      );
      if (block.issue(const []) != null ||
          (result.isNotEmpty && start < result.last.end)) {
        throw error;
      }
      result.add(block);
    }
    return result;
  }
}
