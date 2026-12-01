import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import '../category_style.dart';
import '../data_controller.dart';

/// Opens the editor for [editing], or for a new nudge when null.
Future<void> openNudgeEditor(
  BuildContext context, {
  required DataController data,
  Nudge? editing,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => NudgeEditor(data: data, editing: editing),
  ),
);

/// Form for one nudge: what, which days, its window and what satisfies it.
class NudgeEditor extends StatefulWidget {
  const NudgeEditor({super.key, required this.data, this.editing});

  final DataController data;
  final Nudge? editing;

  @override
  State<NudgeEditor> createState() => _NudgeEditorState();
}

class _NudgeEditorState extends State<NudgeEditor> {
  late final TextEditingController _title;
  late final TextEditingController _minMinutes;
  late final TextEditingController _duration;
  late String _categoryId;
  late Set<int> _days;
  late SchedulePeriod _period;
  late LocalTime _start;
  late LocalTime _end;
  late bool _paperQueue;
  bool _saving = false;

  AppConfig get _config => widget.data.config!;

  @override
  void initState() {
    super.initState();
    final n = widget.editing;
    final firstCategory = _config.categories.firstOrNull;
    _title = TextEditingController(text: n?.title ?? '');
    _minMinutes = TextEditingController(text: '${n?.minMinutes ?? 30}');
    _duration = TextEditingController(
      text: '${n?.durationMin ?? firstCategory?.defaultDurationMin ?? 30}',
    );
    _categoryId = n?.categoryId ?? firstCategory?.id ?? '';
    _days = {...?n?.schedule.weekdays};
    _period = n?.schedule.period ?? SchedulePeriod.day;
    _start = n?.window.start ?? const LocalTime(9, 0);
    _end = n?.window.end ?? const LocalTime(11, 0);
    _paperQueue = n?.paperQueue ?? false;
  }

  @override
  void dispose() {
    _title.dispose();
    _minMinutes.dispose();
    _duration.dispose();
    super.dispose();
  }

  NudgeDraft get _draft => NudgeDraft(
    title: _title.text,
    categoryId: _categoryId,
    weekdays: _days,
    period: _period,
    start: _start,
    end: _end,
    minMinutes: int.tryParse(_minMinutes.text.trim()) ?? 0,
    durationMin: int.tryParse(_duration.text.trim()) ?? 0,
    paperQueue: _paperQueue,
  );

  Future<void> _apply(ConfigEdit edit) async {
    setState(() => _saving = true);
    final error = await widget.data.updateConfig(edit);
    if (!mounted) return;
    setState(() => _saving = false);
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      showMessage(context, error);
    }
  }

  void _save() {
    final id = widget.editing?.id ?? newNudgeId(_config, _title.text);
    _apply(ConfigEdits.putNudge(_draft.build(id)));
  }

  Future<void> _delete() async {
    final n = widget.editing!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete “${n.title}”?'),
        content: const Text('Its past reminders stay in the logs.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(d).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(d).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok ?? false) await _apply(ConfigEdits.removeNudge(n.id));
  }

  Future<void> _pickTime({required bool start}) async {
    final current = start ? _start : _end;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: current.hour % 24, minute: current.minute),
    );
    if (picked == null) return;
    setState(() {
      final t = LocalTime(picked.hour, picked.minute);
      start ? _start = t : _end = t;
    });
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    final problems = draft.problems(_config);
    final canSave = problems.isEmpty && !_saving;
    final theme = Theme.of(context);
    String? error(NudgeProblem p) => problems.contains(p) ? p.message : null;
    final category = _config.categoryById(_categoryId);
    final period = _period == SchedulePeriod.day ? 'that day' : 'that week';
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editing == null ? 'New nudge' : 'Edit nudge'),
        actions: [
          if (widget.editing != null)
            IconButton(
              tooltip: 'Delete nudge',
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : _delete,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: canSave ? _save : null,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(
              labelText: 'Title',
              hintText: 'Read a paper',
              errorText: _title.text.isEmpty
                  ? null
                  : error(NudgeProblem.emptyTitle),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: category?.id,
            decoration: InputDecoration(
              labelText: 'Category',
              errorText: error(NudgeProblem.unknownCategory),
            ),
            items: [
              for (final c in _config.categories)
                DropdownMenuItem(
                  value: c.id,
                  child: Row(
                    children: [
                      CategoryIcon(c),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(c.name, overflow: TextOverflow.ellipsis),
                      ),
                    ],
                  ),
                ),
            ],
            onChanged: (id) => setState(() => _categoryId = id ?? _categoryId),
          ),
          const SizedBox(height: 16),
          Text('Days', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (var d = DateTime.monday; d <= DateTime.sunday; d++)
                FilterChip(
                  label: Text(weekdayShort(d)),
                  selected: _days.contains(d),
                  onSelected: (on) =>
                      setState(() => on ? _days.add(d) : _days.remove(d)),
                ),
            ],
          ),
          if (error(NudgeProblem.noDays) case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                e,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text('Reminder window', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(
            'One notification when the window starts, if it is not done '
            'yet. It is suggested from then on, for the rest of the day.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pickTime(start: true),
                  child: Text('From $_start'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _pickTime(start: false),
                  child: Text('To $_end'),
                ),
              ),
            ],
          ),
          if (error(NudgeProblem.badWindow) case final e?)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                e,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ),
          const SizedBox(height: 16),
          Text('Done when', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          SegmentedButton<SchedulePeriod>(
            segments: const [
              ButtonSegment(value: SchedulePeriod.day, label: Text('Each day')),
              ButtonSegment(
                value: SchedulePeriod.week,
                label: Text('Over the week'),
              ),
            ],
            selected: {_period},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _period = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _minMinutes,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Focus time that counts',
              suffixText: 'min',
              helperText:
                  'At least this much ${category?.name ?? 'focus'} time '
                  '$period, from any session.',
              helperMaxLines: 2,
              errorText: error(NudgeProblem.badMinutes),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _duration,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Suggested session',
              suffixText: 'min',
              helperText: 'Its length when “I’m free” suggests it.',
              errorText: error(NudgeProblem.badDuration),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Name the next paper'),
            subtitle: const Text(
              'Its reminder and suggestion name the next paper of your '
              'reading queue.',
            ),
            value: _paperQueue,
            onChanged: (on) => setState(() => _paperQueue = on),
          ),
        ],
      ),
    );
  }
}
