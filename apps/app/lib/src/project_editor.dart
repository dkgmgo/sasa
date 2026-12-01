import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import 'category_style.dart';
import 'data_controller.dart';
import 'theme/pwani.dart';
import 'theme/shapes.dart';

/// Opens the editor for [editing], or for a new project when null.
Future<void> openProjectEditor(
  BuildContext context, {
  required DataController data,
  Project? editing,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => ProjectEditor(data: data, editing: editing),
  ),
);

/// Form for one project: name, colour, its days, time a week, on hold and
/// deadline.
class ProjectEditor extends StatefulWidget {
  const ProjectEditor({super.key, required this.data, this.editing});

  final DataController data;
  final Project? editing;

  @override
  State<ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<ProjectEditor> {
  late final TextEditingController _name;
  late final TextEditingController _hours;
  late String _color;
  late Set<int> _days;
  late bool _onHold;
  DateTime? _deadline;
  bool _saving = false;

  AppConfig get _config => widget.data.config!;

  @override
  void initState() {
    super.initState();
    final p = widget.editing;
    _name = TextEditingController(text: p?.name ?? '');
    _color = p?.color ?? _unusedColor();
    _days = {...?p?.weekdays};
    _onHold = p?.onHold ?? false;
    _deadline = p?.deadline;
    _hours = TextEditingController(
      text: switch (p?.weeklyTargetMin) {
        null => '',
        final m => _hoursText(m),
      },
    );
  }

  static String _hoursText(int minutes) {
    final h = minutes / 60;
    return h == h.roundToDouble() ? '${h.round()}' : h.toStringAsFixed(2);
  }

  /// `(minutes, ok)`: empty is the default (null); not a number is not ok.
  (int?, bool) get _targetMin {
    final t = _hours.text.trim();
    if (t.isEmpty) return (null, true);
    final h = double.tryParse(t.replaceAll(',', '.'));
    return h == null ? (null, false) : ((h * 60).round(), true);
  }

  String _unusedColor() {
    final used = {for (final p in _config.projects) p.color.toUpperCase()};
    return projectPalette.firstWhere(
      (c) => !used.contains(c.toUpperCase()),
      orElse: () => projectPalette.first,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _hours.dispose();
    super.dispose();
  }

  Project get _project => Project(
    id: widget.editing?.id ?? newProjectId(_config, _name.text),
    name: _name.text.trim(),
    color: _color,
    weekdays: _days,
    onHold: _onHold,
    deadline: _deadline,
    weeklyTargetMin: _targetMin.$1,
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

  Future<void> _delete() async {
    final p = widget.editing!;
    final rules = _config.rules.where((r) => r.projectId == p.id).length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Delete “${p.name}”?'),
        content: Text(
          rules == 0
              ? 'Its tasks are not affected.'
              : 'Its $rules rule${rules == 1 ? '' : 's'} will stay, without '
                    'a project.',
        ),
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
    if (ok ?? false) await _apply(ConfigEdits.removeProject(p.id));
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _deadline ?? now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null) setState(() => _deadline = picked);
  }

  @override
  Widget build(BuildContext context) {
    final project = _project;
    final problems = projectProblems(project, _config);
    final hoursOk = _targetMin.$2;
    final canSave = problems.isEmpty && hoursOk && !_saving;
    final defaultMin = projectDayTargetMin * _days.length;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.editing == null ? 'New project' : 'Edit project'),
        actions: [
          if (widget.editing != null)
            IconButton(
              tooltip: 'Delete project',
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : _delete,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: canSave
                  ? () => _apply(ConfigEdits.putProject(project))
                  : null,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: 'Name',
              errorText: problems.contains(ProjectProblem.duplicateName)
                  ? ProjectProblem.duplicateName.message
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 16),
          Text('Colour', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final hex in {
                ...projectPalette,
                if (parseHexColor(_color) != null) _color.toUpperCase(),
              })
                ColourSwatch(
                  hex: hex,
                  selected: hex.toUpperCase() == _color.toUpperCase(),
                  onTap: () => setState(() => _color = hex),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Days for this project', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 4),
          Text(
            'On these days, other projects are only suggested when due '
            'within 2 days. Days without any project are open to all.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (var d = DateTime.monday; d <= DateTime.sunday; d++)
                FilterChip(
                  label: Text(weekdayShort(d)),
                  selected: _days.contains(d),
                  onSelected: _onHold
                      ? null
                      : (on) =>
                            setState(() => on ? _days.add(d) : _days.remove(d)),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _hours,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: 'Time a week',
              suffixText: 'h',
              hintText: _hoursText(defaultMin),
              helperText:
                  'Empty: ${formatMinutes(projectDayTargetMin)} per project '
                  'day (${formatMinutes(defaultMin)}). Shown in Weekly stats.',
              errorText: !hoursOk
                  ? 'Enter a number of hours.'
                  : problems.contains(ProjectProblem.negativeTarget)
                  ? ProjectProblem.negativeTarget.message
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('On hold'),
            subtitle: const Text('Never suggested until you resume it.'),
            value: _onHold,
            onChanged: (on) => setState(() => _onHold = on),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.flag_outlined),
            title: Text(
              _deadline == null
                  ? 'No deadline'
                  : 'Deadline ${formatShortDate(_deadline!)}',
            ),
            subtitle: const Text('Shown on Today as a countdown.'),
            onTap: _pickDeadline,
            trailing: _deadline == null
                ? null
                : IconButton(
                    tooltip: 'Remove deadline',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _deadline = null),
                  ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tasks join a project through a rule: choose the project in the '
            'rule editor.',
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// One colour of the palette, as a selectable arch.
class ColourSwatch extends StatelessWidget {
  const ColourSwatch({
    super.key,
    required this.hex,
    required this.selected,
    required this.onTap,
  });

  final String hex;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = Color(parseHexColor(hex)!);
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Colour $hex',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Stack(
          alignment: const Alignment(0, 0.4),
          children: [
            ArchMark(
              color: color,
              width: 42,
              height: 48,
              border: selected ? scheme.onSurface : scheme.outlineVariant,
            ),
            if (selected) Icon(Icons.check, color: textOn(color), size: 20),
          ],
        ),
      ),
    );
  }
}
