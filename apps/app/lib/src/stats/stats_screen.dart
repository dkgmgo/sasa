import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import '../category_style.dart';
import '../theme/pwani.dart';
import '../theme/shapes.dart';
import 'stats_controller.dart';

/// Where the week's time went: planned vs actual vs target per category,
/// actual vs weekly time per project, a day-by-day heatmap, nudges kept or missed and papers read, with
/// navigation between weeks and a button to save the Markdown report.
class StatsScreen extends StatefulWidget {
  const StatsScreen({super.key, required this.controller, this.initialWeek});

  final StatsController controller;

  /// Shown first (e.g. from the report notification); else the current
  /// week.
  final IsoWeek? initialWeek;

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  StatsController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.show(widget.initialWeek ?? c.currentWeek);
  }

  Future<void> _save() async {
    try {
      final path = await c.saveReport();
      if (mounted) showMessage(context, 'Report saved to $path.');
    } on Object catch (e) {
      if (mounted) {
        showMessage(context, e is StateError ? e.message : 'Not saved: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final s = c.stats;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Weekly stats'),
          actions: [
            IconButton(
              tooltip: 'Reload the calendar',
              icon: const Icon(Icons.refresh),
              onPressed: c.loading ? null : () => c.load(force: true),
            ),
            IconButton(
              tooltip: 'Save the report to reports/',
              icon: const Icon(Icons.save_alt),
              onPressed: s == null ? null : _save,
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            _WeekBar(controller: c),
            if (s == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              )
            else ...[
              if (c.eventsError case final e?)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    e,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              _SummaryCard(stats: s),
              _CategoryChart(stats: s),
              if (s.projects.isNotEmpty) _ProjectChart(stats: s),
              _Heatmap(stats: s),
              if (s.nudges.isNotEmpty) _NudgesCard(stats: s),
              if (s.papersRead.isNotEmpty) _PapersCard(stats: s),
            ],
          ],
        ),
      );
    },
  );
}

class _WeekBar extends StatelessWidget {
  const _WeekBar({required this.controller});

  final StatsController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final w = c.week;
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        IconButton(
          tooltip: 'Previous week',
          icon: const Icon(Icons.chevron_left),
          onPressed: c.previous,
        ),
        Expanded(
          child: Column(
            children: [
              Text(
                c.isCurrentWeek ? 'This week · W${w.week}' : 'Week ${w.week}',
                style: text.titleMedium,
              ),
              Text(formatWeekRange(w), style: text.bodySmall),
            ],
          ),
        ),
        if (!c.isCurrentWeek)
          TextButton(onPressed: c.thisWeek, child: const Text('Today')),
        IconButton(
          tooltip: 'Next week',
          icon: const Icon(Icons.chevron_right),
          onPressed: c.isCurrentWeek ? null : c.next,
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          ...children,
          const SizedBox(height: 8),
          const WaveLine(),
        ],
      ),
    ),
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.stats});

  final WeeklyStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    Widget line(IconData icon, String text) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return _Section(
      title: s.isComplete ? 'The week' : 'The week so far',
      children: [
        line(
          Icons.timer_outlined,
          'Focus ${formatMinutes(s.actualMin)} in ${s.sessions} '
          'session${s.sessions == 1 ? '' : 's'}'
          '${s.targetMin == 0 ? '' : ' · ${formatProgress(s.actualMin, s.targetMin)} of '
                    '${formatMinutes(s.targetMin)}'}',
        ),
        line(
          Icons.event_outlined,
          s.plannedKnown
              ? 'Planned ${formatMinutes(s.plannedMin)} in the calendar'
                    '${s.unclassifiedPlannedMin == 0 ? '' : ' · ${formatMinutes(s.unclassifiedPlannedMin)} unclassified'}'
              : 'Planned time unknown',
        ),
        if (s.nudges.isNotEmpty)
          line(
            Icons.notifications_outlined,
            'Nudges: ${s.nudgesKept} kept, ${s.nudgesMissed} missed'
            '${s.nudgesOpen == 0 ? '' : ', ${s.nudgesOpen} open'}',
          ),
        line(Icons.menu_book_outlined, 'Papers read: ${s.papersRead.length}'),
      ],
    );
  }
}

/// Planned (thin bar), actual (thick bar) and target (marker) per
/// category, on one scale. Each row also says it in words.
class _CategoryChart extends StatelessWidget {
  const _CategoryChart({required this.stats});

  final WeeklyStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final scheme = Theme.of(context).colorScheme;
    final rows = [
      for (final c in s.categories)
        if (c.plannedMin > 0 || c.actualMin > 0 || c.targetMin > 0) c,
    ];
    final scale = rows.fold(
      1,
      (m, c) => math.max(
        m,
        math.max(c.actualMin, math.max(c.targetMin, c.plannedMin)),
      ),
    );
    return _Section(
      title: 'Planned · actual · target',
      children: [
        _Legend(
          items: [
            (scheme.tertiaryContainer, 'Planned'),
            (scheme.primary, 'Actual'),
            (scheme.secondary, 'Target'),
          ],
        ),
        const SizedBox(height: 8),
        if (rows.isEmpty) const Text('No categories with time or a target.'),
        for (final c in rows)
          _BarRow(
            leading: CategoryIcon(c.category),
            name: c.name,
            plannedMin: c.plannedMin,
            actualMin: c.actualMin,
            targetMin: c.targetMin,
            words: [
              formatMinutes(c.actualMin),
              if (c.targetMin > 0)
                'of ${formatMinutes(c.targetMin)} (${formatProgress(c.actualMin, c.targetMin)})',
              s.plannedKnown
                  ? '· planned ${formatMinutes(c.plannedMin)}'
                  : '· planned unknown',
            ].join(' '),
            scale: scale,
            plannedKnown: s.plannedKnown,
          ),
      ],
    );
  }
}

/// Actual (bar) against the weekly time (marker) per project, on one
/// scale. Each row also says it in words.
class _ProjectChart extends StatelessWidget {
  const _ProjectChart({required this.stats});

  final WeeklyStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final scheme = Theme.of(context).colorScheme;
    final scale = s.projects.fold(
      1,
      (m, p) => math.max(m, math.max(p.actualMin, p.targetMin)),
    );
    return _Section(
      title: 'Projects',
      children: [
        _Legend(
          items: [(scheme.primary, 'Actual'), (scheme.secondary, 'Target')],
        ),
        const SizedBox(height: 8),
        for (final p in s.projects)
          _BarRow(
            leading: switch (p.project) {
              final project? => ProjectDot(project),
              null => Icon(
                p.projectId == null
                    ? Icons.folder_off_outlined
                    : Icons.folder_outlined,
                size: 16,
                color: scheme.onSurfaceVariant,
              ),
            },
            name: p.name,
            italic: p.projectId == null,
            plannedMin: 0,
            actualMin: p.actualMin,
            targetMin: p.targetMin,
            words: [
              formatMinutes(p.actualMin),
              if (p.targetMin > 0)
                'of ${formatMinutes(p.targetMin)} (${formatProgress(p.actualMin, p.targetMin)})',
              if (p.sessions > 0)
                '· ${p.sessions} session${p.sessions == 1 ? '' : 's'}',
            ].join(' '),
            scale: scale,
            plannedKnown: false,
          ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.items});

  final List<(Color, String)> items;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 16,
    children: [
      for (final (color, label) in items)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ArchMark(color: color),
            const SizedBox(width: 6),
            Text(label, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
    ],
  );
}

/// One row of a chart: a name, the planned / actual / target bars on
/// [scale] and [words] saying the same.
class _BarRow extends StatelessWidget {
  const _BarRow({
    required this.leading,
    required this.name,
    required this.plannedMin,
    required this.actualMin,
    this.targetMin = 0,
    required this.words,
    required this.scale,
    required this.plannedKnown,
    this.italic = false,
  });

  final Widget leading;
  final String name;
  final int plannedMin;
  final int actualMin;

  /// 0: no target marker.
  final int targetMin;
  final String words;
  final int scale;
  final bool plannedKnown;
  final bool italic;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              leading,
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    fontStyle: italic ? FontStyle.italic : null,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          LayoutBuilder(
            builder: (context, box) {
              double px(int minutes) => box.maxWidth * minutes / scale;
              return SizedBox(
                height: 22,
                child: Stack(
                  children: [
                    if (plannedKnown && plannedMin > 0)
                      Positioned(
                        left: 0,
                        top: 0,
                        width: px(plannedMin),
                        height: 6,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: scheme.tertiaryContainer,
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ),
                    Positioned(
                      left: 0,
                      top: 9,
                      width: math.max(px(actualMin), actualMin > 0 ? 4 : 0),
                      height: 12,
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          color: scheme.primary,
                          shape: const StadiumBorder(),
                        ),
                      ),
                    ),
                    if (targetMin > 0)
                      Positioned(
                        left: math.min(px(targetMin), box.maxWidth - 3),
                        top: 0,
                        width: 3,
                        height: 22,
                        child: ColoredBox(color: scheme.secondary),
                      ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 2),
          Text(
            words,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// Focus minutes per category and day; the shade gives the amount, the
/// cell text says it.
class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.stats});

  final WeeklyStats stats;

  static String _short(int m) {
    if (m == 0) return '';
    if (m < 60) return '$m′';
    final h = m ~/ 60;
    final r = m % 60;
    return r == 0 ? '${h}h' : '${h}h${r.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final s = stats;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final small = theme.textTheme.labelSmall;
    final rows = [
      for (final c in s.categories)
        if (s.days.any((d) => d.minutes.containsKey(c.categoryId))) c,
    ];
    final max = s.days.fold(1, (m, d) => d.minutes.values.fold(m, math.max));
    Widget cell(int minutes, String label) {
      final t = minutes == 0 ? 0.0 : 0.25 + 0.75 * minutes / max;
      final strong = t > 0.6;
      return Expanded(
        child: Semantics(
          label: label,
          excludeSemantics: true,
          child: Container(
            height: 30,
            margin: const EdgeInsets.all(1.5),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: minutes == 0
                  ? scheme.surfaceContainerHigh
                  : Color.lerp(scheme.primaryContainer, scheme.primary, t),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              _short(minutes),
              style: small?.copyWith(
                color: strong ? scheme.onPrimary : scheme.onPrimaryContainer,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      );
    }

    const labelWidth = 84.0;
    Widget label(String text, {Widget? leading}) => SizedBox(
      width: labelWidth,
      child: Row(
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 4)],
          Expanded(
            child: Text(text, style: small, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );

    return _Section(
      title: 'Day by day',
      children: [
        Row(
          children: [
            label(''),
            for (final d in s.days)
              Expanded(
                child: Text(
                  weekdayShort(d.date.weekday),
                  textAlign: TextAlign.center,
                  style: small,
                ),
              ),
          ],
        ),
        Row(
          children: [
            label('Sessions'),
            for (final d in s.days)
              Expanded(
                child: Text(
                  d.sessions == 0 ? '–' : '${d.sessions}',
                  textAlign: TextAlign.center,
                  style: small,
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No focus sessions this week.'),
          ),
        for (final c in rows)
          Row(
            children: [
              label(c.name, leading: CategoryIcon(c.category, size: 14)),
              for (final d in s.days)
                cell(
                  d.minutes[c.categoryId] ?? 0,
                  '${c.name}, ${weekdayShort(d.date.weekday)}: '
                  '${formatMinutes(d.minutes[c.categoryId] ?? 0)}',
                ),
            ],
          ),
      ],
    );
  }
}

class _NudgesCard extends StatelessWidget {
  const _NudgesCard({required this.stats});

  final WeeklyStats stats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pwani = PwaniColors.of(context);
    (IconData, Color, String) look(NudgeOutcome o) => switch (o) {
      NudgeOutcome.kept => (Icons.check_circle, scheme.primary, 'kept'),
      NudgeOutcome.missed => (Icons.cancel_outlined, pwani.now, 'missed'),
      NudgeOutcome.open => (Icons.schedule, scheme.onSurfaceVariant, 'open'),
    };
    return _Section(
      title: 'Nudges',
      children: [
        for (final n in stats.nudges)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  n.nudge.title,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  n.periods.isEmpty
                      ? 'Not due this week'
                      : '${n.kept} kept · ${n.missed} missed'
                            '${n.open == 0 ? '' : ' · ${n.open} open'}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final p in n.periods)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: Icon(
                          look(p.outcome).$1,
                          size: 16,
                          color: look(p.outcome).$2,
                        ),
                        label: Text(
                          n.nudge.schedule.period == SchedulePeriod.week
                              ? '${look(p.outcome).$3} · '
                                    '${formatMinutes(p.doneMin)}'
                              : '${weekdayShort(p.date.weekday)} '
                                    '${look(p.outcome).$3}',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _PapersCard extends StatelessWidget {
  const _PapersCard({required this.stats});

  final WeeklyStats stats;

  @override
  Widget build(BuildContext context) => _Section(
    title: 'Papers read',
    children: [
      for (final p in stats.papersRead)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text('· ${p.title}'),
        ),
    ],
  );
}
