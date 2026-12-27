/// What the running task is doing, collected from Claude Code's tool calls.
class PlanStep {
  PlanStep(this.id, this.title, this.active, this.status);
  String id;
  String title;

  /// The wording to show while the step is running.
  String active;
  String status; // pending | in_progress | completed

  bool get done => status == 'completed';
}

class TaskProgress {
  /// The request being worked on.
  String title = '';
  DateTime started = DateTime.now();

  /// Claude Code's own plan; empty when it did not make one.
  final plan = <PlanStep>[];

  /// Tool calls of this run, oldest first.
  final actions = <String>[];

  void start(String request) {
    title = request;
    started = DateTime.now();
    actions.clear();
    // An unfinished plan carries over to the next message of the session.
    if (plan.every((s) => s.done)) plan.clear();
  }

  void clear() {
    plan.clear();
    actions.clear();
    title = '';
  }

  int get done => plan.where((s) => s.done).length;

  String get current {
    if (actions.isNotEmpty) return actions.last;
    for (final step in plan) {
      if (step.status == 'in_progress') return step.active;
    }
    return 'Думает…';
  }

  /// A tool_use block. Subagents keep plans of their own, which are skipped.
  void tool(Map block, {bool subagent = false}) {
    final name = '${block['name']}';
    final input = block['input'] as Map? ?? const {};
    switch (name) {
      case 'TodoWrite':
        final todos = input['todos'];
        if (subagent || todos is! List) return;
        plan
          ..clear()
          ..addAll([
            for (final t in todos.whereType<Map>())
              PlanStep('', '${t['content']}',
                  '${t['activeForm'] ?? t['content']}', '${t['status']}'),
          ]);
      case 'TaskCreate':
        if (subagent) return;
        // The real number arrives with the result; see [result].
        plan.add(PlanStep('${block['id']}', '${input['subject']}',
            '${input['activeForm'] ?? input['subject']}', 'pending'));
      case 'TaskUpdate':
        if (subagent) return;
        final id = '${input['taskId']}';
        if (input['status'] == 'deleted') {
          plan.removeWhere((s) => s.id == id);
          return;
        }
        for (final step in plan.where((s) => s.id == id)) {
          step.status = '${input['status'] ?? step.status}';
          step.title = '${input['subject'] ?? step.title}';
          step.active = '${input['activeForm'] ?? step.active}';
        }
      case 'TaskList' || 'TaskGet':
        return;
      default:
        final detail = '${input['description'] ?? ''}'.trim();
        final target = '${input['file_path'] ?? input['pattern'] ?? input['command'] ?? input['url'] ?? ''}'
            .split('\n')
            .first;
        actions.add(detail.isNotEmpty
            ? detail
            : '$name ${name == 'Read' || name == 'Edit' || name == 'Write' ? target.split('/').last : target}'
                .trim());
        if (actions.length > 50) actions.removeAt(0);
    }
  }

  /// A tool_result block: gives a created task its number.
  void result(Map block) {
    final id = block['tool_use_id'];
    for (final step in plan.where((s) => s.id == id).toList()) {
      if (block['is_error'] == true) {
        plan.remove(step);
        continue;
      }
      final number = RegExp(r'#(\d+)').firstMatch('${block['content']}');
      if (number != null) step.id = number.group(1)!;
    }
  }
}

/// "38 с", "1 мин 38 с", "1 ч 2 мин".
String elapsedLabel(Duration time) {
  if (time.inHours > 0) {
    return '${time.inHours} ч ${time.inMinutes % 60} мин';
  }
  if (time.inMinutes > 0) {
    return '${time.inMinutes} мин ${time.inSeconds % 60} с';
  }
  return '${time.inSeconds} с';
}
