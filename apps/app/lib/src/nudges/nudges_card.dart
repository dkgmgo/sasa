import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../category_style.dart';
import 'nudge_controller.dart';

/// Today's open nudges (due or snoozed), with **Snooze** to the next free
/// block and **Dismiss** for the day or week. Nothing when there are none.
class NudgesCard extends StatelessWidget {
  const NudgesCard({super.key, required this.controller, required this.zone});

  final NudgeController controller;
  final tz.Location zone;

  Future<void> _snooze(BuildContext context, Nudge n) async {
    final ok = await controller.snooze(n);
    if (!context.mounted) return;
    showMessage(
      context,
      ok
          ? '“${n.title}” is snoozed.'
          : controller.error ?? 'No free time left today.',
    );
  }

  Future<void> _dismiss(BuildContext context, Nudge n) async {
    final ok = await controller.dismiss(n);
    if (!context.mounted || ok) return;
    showMessage(context, controller.error ?? 'Not saved.');
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final open = controller.open;
      if (open.isEmpty) return const SizedBox.shrink();
      final until = controller.snoozeUntil;
      final paper = controller.paperToRead;
      final busy = controller.busy;
      final theme = Theme.of(context);
      return Card(
        elevation: 0,
        color: theme.colorScheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final c in open) ...[
                ListTile(
                  leading: Icon(
                    c.isDue
                        ? Icons.notifications_active_outlined
                        : Icons.snooze,
                  ),
                  title: Text(c.nudge.title),
                  subtitle: Text(
                    [
                      if (c.nudge.paperQueue)
                        if (paper case final p?)
                          'Next: “${shortTitle(p.title)}”',
                      describeNudgeCheck(c, zone),
                    ].join('\n'),
                  ),
                ),
                if (c.isDue)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(56, 0, 8, 4),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: busy || until == null
                              ? null
                              : () => _snooze(context, c.nudge),
                          icon: const Icon(Icons.snooze),
                          label: Text(
                            until == null
                                ? 'No free time left'
                                : 'Snooze to ${formatClock(until, zone)}',
                          ),
                        ),
                        TextButton.icon(
                          onPressed: busy
                              ? null
                              : () => _dismiss(context, c.nudge),
                          icon: const Icon(Icons.close),
                          label: Text('Not ${nudgePeriodText(c.nudge)}'),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      );
    },
  );
}
