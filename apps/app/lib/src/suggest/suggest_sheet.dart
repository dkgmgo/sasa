import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../category_style.dart';
import '../focus/focus_controller.dart';
import '../focus/focus_screen.dart';
import 'suggest_controller.dart';

/// Free time the user can pick when the calendar says they are busy or is
/// unknown.
const List<int> freeMinuteChoices = [15, 30, 45, 60, 90];

/// Opens the "I'm free" sheet; starting a suggestion opens the timer.
Future<void> openSuggestions(
  BuildContext context, {
  required SuggestController suggest,
  required FocusController focus,
  required tz.Location zone,
}) async {
  final started = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => SuggestSheet(suggest: suggest, focus: focus, zone: zone),
  );
  if (started == true && context.mounted) {
    await openFocus(context, focus: focus);
  }
}

/// One suggestion with its "why" chips, plus Start / Start just 10 min /
/// Another one; after the rerolls, a choice among the three seen.
class SuggestSheet extends StatefulWidget {
  const SuggestSheet({
    super.key,
    required this.suggest,
    required this.focus,
    required this.zone,
  });

  final SuggestController suggest;
  final FocusController focus;
  final tz.Location zone;

  @override
  State<SuggestSheet> createState() => _SuggestSheetState();
}

class _SuggestSheetState extends State<SuggestSheet> {
  SuggestController get _s => widget.suggest;
  bool _starting = false;

  @override
  void initState() {
    super.initState();
    _s.open();
  }

  Future<void> _start(Suggestion s, {bool justTen = false}) async {
    setState(() => _starting = true);
    await widget.focus.start(s, justTen: justTen);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_s, widget.focus]),
    builder: (context, _) => SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: _content(context),
      ),
    ),
  );

  List<Widget> _content(BuildContext context) {
    final text = Theme.of(context).textTheme;
    switch (_s.status) {
      case SuggestStatus.idle:
        return const [Center(child: CircularProgressIndicator())];
      case SuggestStatus.notLoaded:
        return const [Text('Your day is not loaded yet. Try again shortly.')];
      case SuggestStatus.freeUnknown:
        return [
          const Text('Free time unknown: your calendar did not load.'),
          ..._askMinutes(context),
        ];
      case SuggestStatus.busy:
        final next = _s.nextBlock;
        return [
          Text(
            next == null
                ? 'Your calendar says you are busy now, and there is no '
                      'more free time today.'
                : 'Your calendar says you are busy now. Next free: '
                      '${formatTimeRange(next.start, next.end, widget.zone)}.',
          ),
          ..._askMinutes(context),
        ];
      case SuggestStatus.ready:
    }
    final deck = _s.deck!;
    final free = _s.userMinutes
        ? 'Free for ${formatMinutes(_s.freeMin!)}'
        : 'Free now · ${formatMinutes(_s.freeMin!)}, until '
              '${formatClock(_s.block!.end, widget.zone)}';
    final header = Text(free, style: text.titleMedium);
    if (deck.isEmpty) {
      return [
        header,
        const SizedBox(height: 12),
        Text(
          'Nothing fits ${formatMinutes(_s.freeMin!)}. A short break is a '
          'fine choice too.',
        ),
        ..._askMinutes(context),
      ];
    }
    if (deck.choosing) {
      return [
        header,
        const SizedBox(height: 8),
        Text(
          'Pick one of these ${deck.choices.length}',
          style: text.titleLarge,
        ),
        const SizedBox(height: 4),
        const Text('No more rerolls: one of them will do nicely.'),
        const SizedBox(height: 12),
        for (final s in deck.choices)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SuggestionBody(s),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: _starting ? null : () => _start(s),
                      child: const Text('Start'),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ];
    }
    final s = deck.current!;
    return [
      header,
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: _SuggestionBody(s),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Pomodoro 25/5'),
        value: widget.focus.pomodoro,
        onChanged: (v) => widget.focus.pomodoro = v,
      ),
      const SizedBox(height: 4),
      FilledButton.icon(
        onPressed: _starting ? null : () => _start(s),
        icon: const Icon(Icons.play_arrow),
        label: const Text('Start'),
      ),
      const SizedBox(height: 8),
      FilledButton.tonal(
        onPressed: _starting ? null : () => _start(s, justTen: true),
        child: const Text('Start just 10 min'),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: _starting || !deck.canReroll ? null : _s.another,
        icon: const Icon(Icons.refresh),
        label: Text(deck.nextIsChoice ? 'Show me the choices' : 'Another one'),
      ),
    ];
  }

  List<Widget> _askMinutes(BuildContext context) => [
    const SizedBox(height: 16),
    Text(
      'Free anyway? How long?',
      style: Theme.of(context).textTheme.titleSmall,
    ),
    const SizedBox(height: 8),
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final m in freeMinuteChoices)
          ActionChip(
            label: Text(formatMinutes(m)),
            onPressed: () => _s.open(minutes: m),
          ),
      ],
    ),
  ];
}

/// Title, category, length and the "why" chips of one suggestion.
class _SuggestionBody extends StatelessWidget {
  const _SuggestionBody(this.s);
  final Suggestion s;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final length = s.isChunk
        ? '${formatMinutes(s.plannedMin)} of ${formatMinutes(s.activity.durationMin)}'
        : formatMinutes(s.plannedMin);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(s.activity.title, style: theme.textTheme.titleLarge),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: CategoryTag(s.category),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(length, style: theme.textTheme.bodyMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final r in s.reasons)
              Chip(
                avatar: Icon(
                  _icon(r.kind),
                  size: 16,
                  color: r.negative ? scheme.error : null,
                ),
                label: Text(r.text),
                labelStyle: r.negative ? TextStyle(color: scheme.error) : null,
              ),
          ],
        ),
      ],
    );
  }

  static IconData _icon(ReasonKind k) => switch (k) {
    ReasonKind.nudge => Icons.notifications_none,
    ReasonKind.paper => Icons.menu_book_outlined,
    ReasonKind.project => Icons.work_outline,
    ReasonKind.due => Icons.event,
    ReasonKind.neglect => Icons.balance,
    ReasonKind.fit => Icons.straighten,
    ReasonKind.chunk => Icons.content_cut,
    ReasonKind.timeOfDay => Icons.wb_sunny_outlined,
    ReasonKind.energy => Icons.bolt,
    ReasonKind.skipped => Icons.skip_next,
  };
}
