import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import 'core/chat.dart';
import 'core/progress.dart';

const _accent = Color(0xFFCC7A5C);

/// The running task: its name and time, the plan as a segmented bar, and what
/// is happening right now. A tap on the last line opens the details.
class TaskProgressView extends StatefulWidget {
  const TaskProgressView(this.chat, this.changes, {super.key});
  final Chat chat;
  final Listenable changes;

  @override
  State<TaskProgressView> createState() => _TaskProgressViewState();
}

class _TaskProgressViewState extends State<TaskProgressView>
    with SingleTickerProviderStateMixin {
  late final motion = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1400));
  late final Timer clock;

  @override
  void initState() {
    super.initState();
    clock = Timer.periodic(
        const Duration(seconds: 1), (_) => setState(() {}));
  }

  bool get waiting =>
      widget.chat.items.any((i) => i.kind == 'ask' && i.answer.isEmpty);

  @override
  void dispose() {
    clock.cancel();
    motion.dispose();
    super.dispose();
  }

  Widget segment(double? value, Color track) => Expanded(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: SizedBox(
            height: 3,
            child: ColoredBox(
              color: track,
              child: value != null
                  ? FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: value,
                      child: const ColoredBox(color: _accent),
                    )
                  // No plan: a piece slides along instead of a made-up share.
                  : AnimatedBuilder(
                      animation: motion,
                      builder: (_, __) => FractionallySizedBox(
                        alignment: Alignment(motion.value * 2 - 1, 0),
                        widthFactor: 0.3,
                        child: const ColoredBox(color: _accent),
                      ),
                    ),
            ),
          ),
        ),
      );

  void details() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListenableBuilder(
        listenable: widget.changes,
        builder: (context, _) {
          final progress = widget.chat.progress;
          return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: 16),
              children: [
                for (final step in progress.plan)
                  ListTile(
                    dense: true,
                    leading: Icon(
                        step.done
                            ? Icons.check_circle
                            : step.status == 'in_progress'
                                ? Icons.timelapse
                                : Icons.circle_outlined,
                        color: step.status == 'pending' ? null : _accent),
                    title: Text(step.title),
                  ),
                if (progress.plan.isNotEmpty && progress.actions.isNotEmpty)
                  const Divider(),
                for (final action in progress.actions.reversed)
                  ListTile(dense: true, title: Text(action)),
                if (progress.plan.isEmpty && progress.actions.isEmpty)
                  const ListTile(title: Text('Действий пока не было')),
              ]);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final progress = widget.chat.progress;
    final still = MediaQuery.disableAnimationsOf(context) || waiting;
    if (still) {
      motion.stop();
    } else if (!motion.isAnimating) {
      motion.repeat();
    }
    final track = colors.onSurface.withValues(alpha: 0.2);
    final muted = colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(children: [
        Row(children: [
          Expanded(
            child: Text(progress.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15)),
          ),
          const SizedBox(width: 8),
          Text(
              elapsedLabel(DateTime.now().difference(progress.started)),
              style: TextStyle(
                  fontSize: 15,
                  color: muted,
                  fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 8),
        Row(spacing: 4, children: [
          if (progress.plan.isEmpty)
            segment(null, track)
          else
            for (final step in progress.plan)
              segment(step.done ? 1 : 0, track),
        ]),
        InkWell(
          onTap: details,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              const SizedBox(width: 4),
              AnimatedBuilder(
                animation: motion,
                builder: (_, __) => CustomPaint(
                    size: const Size.square(18),
                    painter: _Dots(still ? null : motion.value)),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                    waiting ? 'Ждёт вашего разрешения' : progress.current,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: muted)),
              ),
              Icon(Icons.chevron_right, size: 20, color: muted),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Four dots that light up one after another, going round.
class _Dots extends CustomPainter {
  const _Dots(this.phase);
  final double? phase;

  @override
  void paint(Canvas canvas, Size size) {
    // Clockwise; the right pair sits a little lower.
    const places = [
      Offset(0.18, 0.18),
      Offset(0.82, 0.24),
      Offset(0.82, 0.82),
      Offset(0.22, 0.76),
    ];
    for (var i = 0; i < places.length; i++) {
      final phase = this.phase;
      final glow =
          phase == null ? 1.0 : (cos(2 * pi * (phase - i / 4)) + 1) / 2;
      canvas.drawCircle(
        Offset(places[i].dx * size.width, places[i].dy * size.height),
        size.width * (0.11 + 0.05 * glow),
        Paint()..color = _accent.withValues(alpha: 0.45 + 0.55 * glow),
      );
    }
  }

  @override
  bool shouldRepaint(_Dots old) => old.phase != phase;
}
