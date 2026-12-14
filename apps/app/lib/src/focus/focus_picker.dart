import 'dart:math';

import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../category_style.dart';
import '../data_controller.dart';
import '../today_controller.dart';
import 'focus_controller.dart';
import 'focus_screen.dart';

/// Opens "Focus on…": pick a task, paper or routine, or type something,
/// choose a length and start. Starting opens the timer.
Future<void> openFocusPicker(
  BuildContext context, {
  required DataController data,
  required TodayController today,
  required FocusController focus,
}) async {
  final started = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => FocusPickerSheet(data: data, today: today, focus: focus),
  );
  if (started == true && context.mounted) {
    await openFocus(context, focus: focus);
  }
}

/// The list of choices with a search field, then the length and Start.
class FocusPickerSheet extends StatefulWidget {
  const FocusPickerSheet({
    super.key,
    required this.data,
    required this.today,
    required this.focus,
    this.random,
  });

  final DataController data;
  final TodayController today;
  final FocusController focus;

  /// For the id of a typed-in activity; secure by default.
  final Random? random;

  @override
  State<FocusPickerSheet> createState() => _FocusPickerSheetState();
}

class _FocusPickerSheetState extends State<FocusPickerSheet> {
  final _query = TextEditingController();
  final _title = TextEditingController();
  late final Random _random = widget.random ?? Random.secure();

  /// The choice being set up; null while picking.
  FocusChoice? _picked;

  /// True when typing something else (then [_category] applies).
  bool _manual = false;
  Category? _category;

  /// Project of a typed-in activity; null: none.
  Project? _project;
  int? _minutes;
  bool _starting = false;

  @override
  void dispose() {
    _query.dispose();
    _title.dispose();
    super.dispose();
  }

  void _pick(FocusChoice c) => setState(() {
    _picked = c;
    _manual = false;
    _minutes = c.activity.durationMin > 0 ? c.activity.durationMin : null;
  });

  void _somethingElse(AppConfig config) => setState(() {
    _manual = true;
    _picked = null;
    _title.text = _query.text.trim();
    _category = config.categories.isEmpty ? null : config.categories.first;
    _project = null;
    _minutes = _category?.defaultDurationMin;
  });

  void _back() => setState(() {
    _picked = null;
    _manual = false;
  });

  Future<void> _start() async {
    final minutes = _minutes;
    if (minutes == null || minutes <= 0) return;
    final Activity activity;
    if (_manual) {
      final c = _category;
      if (c == null) return;
      activity = manualFocusActivity(
        id: uuidV4(_random),
        title: _title.text,
        category: c,
        project: _project,
      );
    } else {
      activity = _picked!.activity;
    }
    setState(() => _starting = true);
    await widget.focus.startActivity(activity, plannedMin: minutes);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.data, widget.today, widget.focus]),
    builder: (context, _) {
      final config = widget.data.config;
      if (config == null) {
        return const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Text('Your settings are not loaded yet. Try again shortly.'),
        );
      }
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: _picked != null || _manual
            ? _setUp(context, config)
            : _list(context, config),
      );
    },
  );

  Widget _list(BuildContext context, AppConfig config) {
    final theme = Theme.of(context);
    final now = widget.focus.clock.now();
    final all = focusChoices(
      tasks: widget.today.tasks,
      config: config,
      state: widget.data.snapshot?.state ?? AppState.empty,
      weekday: tz.TZDateTime.from(now, widget.today.zone).weekday,
    );
    final shown = searchFocusChoices(all, _query.text);
    final children = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: Text('Focus on…', style: theme.textTheme.titleLarge),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
        child: TextField(
          controller: _query,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'Search tasks, papers, routines',
          ),
          onChanged: (_) => setState(() {}),
        ),
      ),
      ListTile(
        leading: const Icon(Icons.edit_outlined),
        title: const Text('Something else'),
        subtitle: Text(
          _query.text.trim().isEmpty
              ? 'Type what you will do'
              : '“${_query.text.trim()}”',
        ),
        onTap: config.categories.isEmpty ? null : () => _somethingElse(config),
      ),
    ];
    for (final kind in FocusChoiceKind.values) {
      final group = [
        for (final c in shown)
          if (c.kind == kind) c,
      ];
      if (group.isEmpty) continue;
      children.add(
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
          child: Text(switch (kind) {
            FocusChoiceKind.task => 'Tasks',
            FocusChoiceKind.project => 'Projects',
            FocusChoiceKind.paper => 'Papers',
            FocusChoiceKind.routine => 'Routines',
          }, style: theme.textTheme.titleSmall),
        ),
      );
      for (final c in group) {
        final due = c.activity.due;
        children.add(
          ListTile(
            leading: CategoryIcon(c.category, size: 20),
            title: Text(c.activity.title),
            subtitle: Text(
              [
                c.category.name,
                formatMinutes(c.activity.durationMin),
                if (due != null)
                  formatDue(due, now: now, zone: widget.today.zone),
              ].join(' · '),
            ),
            onTap: () => _pick(c),
          ),
        );
      }
    }
    if (shown.isEmpty && _query.text.trim().isNotEmpty) {
      children.add(
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: Text('Nothing matches: start it as something else.'),
        ),
      );
    }
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.only(bottom: 24),
      children: children,
    );
  }

  Widget _setUp(BuildContext context, AppConfig config) {
    final theme = Theme.of(context);
    final picked = _picked;
    final defaultMin = _manual
        ? (_category?.defaultDurationMin ?? 0)
        : picked!.activity.durationMin;
    final canStart =
        !_starting &&
        !widget.focus.active &&
        (_minutes ?? 0) > 0 &&
        (!_manual || _category != null);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _starting ? null : _back,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back'),
            ),
          ),
          if (_manual) ...[
            TextField(
              controller: _title,
              autofocus: _title.text.isEmpty,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'What will you do?'),
            ),
            const SizedBox(height: 16),
            Text('Category', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in config.categories)
                  ChoiceChip(
                    avatar: CategoryIcon(c),
                    label: Text(c.name),
                    selected: _category?.id == c.id,
                    onSelected: (_) => setState(() {
                      _category = c;
                      _minutes = c.defaultDurationMin > 0
                          ? c.defaultDurationMin
                          : _minutes;
                    }),
                  ),
              ],
            ),
            if (config.projects.any((p) => !p.onHold)) ...[
              const SizedBox(height: 16),
              Text('Project', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('None'),
                    selected: _project == null,
                    onSelected: (_) => setState(() => _project = null),
                  ),
                  for (final p in config.projects)
                    if (!p.onHold)
                      ChoiceChip(
                        avatar: ProjectDot(p),
                        label: Text(p.name),
                        selected: _project?.id == p.id,
                        onSelected: (_) => setState(() => _project = p),
                      ),
                ],
              ),
            ],
          ] else
            Row(
              children: [
                Expanded(
                  child: Text(
                    picked!.activity.title,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 130),
                  child: CategoryTag(picked.category),
                ),
              ],
            ),
          const SizedBox(height: 16),
          Text('How long?', style: theme.textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in focusDurations(defaultMin))
                ChoiceChip(
                  label: Text(formatMinutes(m)),
                  selected: _minutes == m,
                  onSelected: (_) => setState(() => _minutes = m),
                ),
            ],
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Pomodoro 25/5'),
            value: widget.focus.pomodoro,
            onChanged: (v) => widget.focus.pomodoro = v,
          ),
          const SizedBox(height: 4),
          FilledButton.icon(
            onPressed: canStart ? _start : null,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start'),
          ),
        ],
      ),
    );
  }
}
