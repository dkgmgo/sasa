import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:sasa_research/sasa_research.dart';

import '../category_style.dart';
import 'reading_controller.dart';

/// Asks for a DOI, an arXiv id or a title, looks the paper up and adds it.
Future<void> showAddPaperDialog(
  BuildContext context, {
  required ReadingController controller,
}) async {
  final message = await showDialog<String>(
    context: context,
    builder: (_) => AddPaperDialog(controller: controller),
  );
  if (message != null && context.mounted) showMessage(context, message);
}

/// The "Add a paper" dialog. Pops with a message for a snack bar.
class AddPaperDialog extends StatefulWidget {
  const AddPaperDialog({super.key, required this.controller});

  final ReadingController controller;

  @override
  State<AddPaperDialog> createState() => _AddPaperDialogState();
}

class _AddPaperDialogState extends State<AddPaperDialog> {
  final _text = TextEditingController();
  PaperInfo? _found;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _isId => PaperQuery.parse(_text.text) != null;

  Future<void> _lookUp() async {
    setState(() {
      _busy = true;
      _error = null;
      _found = null;
    });
    try {
      final found = await widget.controller.lookup(_text.text);
      if (!mounted) return;
      setState(() => _found = found);
    } on ResearchException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(PaperInfo info) async {
    setState(() => _busy = true);
    final problem = await widget.controller.add(info);
    if (!mounted) return;
    if (problem != null) {
      setState(() {
        _busy = false;
        _error = problem;
      });
      return;
    }
    Navigator.of(context).pop('“${shortTitle(info.title)}” added.');
  }

  @override
  Widget build(BuildContext context) {
    final found = _found;
    final text = _text.text.trim();
    return AlertDialog(
      title: const Text('Add a paper'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _text,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'DOI, arXiv id or title',
                hintText: '10.1145/… or 2411.01234',
              ),
              onChanged: (_) => setState(() {
                _found = null;
                _error = null;
              }),
              onSubmitted: (_) {
                if (_isId && !_busy) _lookUp();
              },
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(),
              ),
            if (_error case final e?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  e,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            if (found != null)
              ListTile(
                contentPadding: const EdgeInsets.only(top: 8),
                leading: const Icon(Icons.description_outlined),
                title: Text(found.title),
                subtitle: found.byline.isEmpty ? null : Text(found.byline),
              ),
            if (text.isNotEmpty && !_isId && found == null)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Not a DOI or arXiv id: it will be added with this title '
                  'only.',
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        if (found != null)
          FilledButton(
            onPressed: _busy ? null : () => _add(found),
            child: const Text('Add'),
          )
        else if (_isId)
          FilledButton(
            onPressed: _busy ? null : _lookUp,
            child: const Text('Look up'),
          )
        else
          FilledButton(
            onPressed: _busy || text.isEmpty
                ? null
                : () => _add(PaperInfo(title: text)),
            child: const Text('Add'),
          ),
      ],
    );
  }
}
