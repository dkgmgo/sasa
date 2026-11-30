import 'dart:async';

import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import 'focus_controller.dart';

/// Opens the timer of the running session.
Future<void> openFocus(
  BuildContext context, {
  required FocusController focus,
}) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => FocusScreen(focus: focus)));

/// `mm:ss`, or `h:mm:ss` from an hour.
String formatCountdown(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final s = d.inSeconds;
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  final sec = s % 60;
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
}

/// The focus timer: a countdown, then **Done / Extend 15 min / Abandon**
/// with an optional one-line note. Done and Abandon are available early too.
class FocusScreen extends StatefulWidget {
  const FocusScreen({super.key, required this.focus});

  final FocusController focus;

  @override
  State<FocusScreen> createState() => _FocusScreenState();
}

class _FocusScreenState extends State<FocusScreen> {
  final _note = TextEditingController();
  Timer? _ticker;
  bool _ending = false;

  FocusController get _f => widget.focus;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(
      const Duration(seconds: 1),
      (_) => setState(() {}),
    );
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _end({required bool done}) async {
    setState(() => _ending = true);
    final note = _note.text;
    done ? await _f.done(note: note) : await _f.abandon(note: note);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          done ? 'Session saved. Well done!' : 'Session abandoned.',
        ),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _f,
    builder: (context, _) {
      final run = _f.run;
      return Scaffold(
        appBar: AppBar(title: const Text('Focus')),
        body: run == null
            ? const Center(child: Text('No focus session is running.'))
            : _body(context, run),
      );
    },
  );

  Widget _body(BuildContext context, FocusRun run) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = _f.clock.now();
    final t = run.timer;
    final over = t.isOver(now);
    final total = t.end.difference(t.start).inSeconds;
    final progress = total == 0
        ? 1.0
        : (t.elapsed(now).inSeconds / total).clamp(0.0, 1.0);
    final phase = t.phaseAt(now);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          run.title,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 24),
        Center(
          child: SizedBox.square(
            dimension: 220,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CircularProgressIndicator(
                  value: progress,
                  strokeWidth: 10,
                  backgroundColor: scheme.primaryContainer,
                ),
                Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        over ? "Time's up" : formatCountdown(t.remaining(now)),
                        style: theme.textTheme.displaySmall?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (phase != null)
                        Text(
                          phase.rest
                              ? 'Break · until ${formatCountdown(phase.end.difference(now))}'
                              : 'Focus round ${phase.round}',
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 24),
        if (_f.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(_f.error!, style: TextStyle(color: scheme.error)),
          ),
        TextField(
          controller: _note,
          maxLines: 1,
          textInputAction: TextInputAction.done,
          decoration: const InputDecoration(
            labelText: 'Note (optional)',
            hintText: 'One line about this session',
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _ending ? null : () => _end(done: true),
          icon: const Icon(Icons.check),
          label: const Text('Done'),
        ),
        const SizedBox(height: 8),
        FilledButton.tonal(
          onPressed: _ending ? null : _f.extend,
          child: const Text('Extend $extendStepMin min'),
        ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: _ending ? null : () => _end(done: false),
          child: const Text('Abandon'),
        ),
      ],
    );
  }
}
