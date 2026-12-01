import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sasa_core/sasa_core.dart';

import '../category_style.dart';
import 'reading_controller.dart';

/// One paper: details, reading status, a note, and removal from the queue.
class PaperDetailScreen extends StatefulWidget {
  const PaperDetailScreen({
    super.key,
    required this.controller,
    required this.paperId,
  });

  final ReadingController controller;
  final String paperId;

  @override
  State<PaperDetailScreen> createState() => _PaperDetailScreenState();
}

class _PaperDetailScreenState extends State<PaperDetailScreen> {
  late final _note = TextEditingController(
    text: widget.controller.paper(widget.paperId)?.note ?? '',
  );
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() action, [String? done]) async {
    setState(() => _saving = true);
    final problem = await action();
    if (!mounted) return;
    setState(() => _saving = false);
    if (problem != null) {
      showMessage(context, problem);
    } else if (done != null) {
      showMessage(context, done);
    }
  }

  Future<void> _remove(PaperRecord p) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove from your queue?'),
        content: const Text(
          'It will not come back from Zotero or a feed. Adding it again by '
          'hand still works.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final problem = await widget.controller.remove(p);
    if (!mounted) return;
    if (problem != null) {
      showMessage(context, problem);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final p = widget.controller.paper(widget.paperId);
      if (p == null) {
        return Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('This paper is no longer queued.')),
        );
      }
      final info = p.info;
      final theme = Theme.of(context);
      final link = info.link;
      return Scaffold(
        appBar: AppBar(
          title: const Text('Paper'),
          actions: [
            IconButton(
              tooltip: 'Remove from queue',
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : () => _remove(p),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            SelectableText(info.title, style: theme.textTheme.titleLarge),
            if (info.authors.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(info.authors.join(', ')),
            ],
            if ([if (info.year != null) '${info.year}', ?info.venue].join(' · ')
                case final line when line.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(line, style: theme.textTheme.bodySmall),
            ],
            const SizedBox(height: 16),
            SegmentedButton<PaperStatus>(
              segments: const [
                ButtonSegment(
                  value: PaperStatus.toRead,
                  label: Text('To read'),
                  icon: Icon(Icons.bookmark_border),
                ),
                ButtonSegment(
                  value: PaperStatus.reading,
                  label: Text('Reading'),
                  icon: Icon(Icons.auto_stories_outlined),
                ),
                ButtonSegment(
                  value: PaperStatus.read,
                  label: Text('Read'),
                  icon: Icon(Icons.task_alt),
                ),
              ],
              selected: {p.status},
              onSelectionChanged: _saving
                  ? null
                  : (s) => _run(() => widget.controller.setStatus(p, s.single)),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _note,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                labelText: 'Note',
                hintText: 'What to remember, what to cite',
                border: OutlineInputBorder(),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _saving
                    ? null
                    : () => _run(
                        () => widget.controller.setNote(p, _note.text),
                        'Note saved.',
                      ),
                child: const Text('Save note'),
              ),
            ),
            if (link != null || info.doi != null || info.arxivId != null)
              const Divider(),
            if (info.doi case final doi?) _CopyRow(label: 'DOI', value: doi),
            if (info.arxivId case final a?) _CopyRow(label: 'arXiv', value: a),
            if (link != null) _CopyRow(label: 'Link', value: link),
            if (info.abstract case final a?) ...[
              const Divider(),
              Text('Abstract', style: theme.textTheme.titleSmall),
              const SizedBox(height: 4),
              SelectableText(a),
            ],
            const Divider(),
            Text(
              'Added ${formatShortDate(p.addedAt.toLocal())} from '
              '${switch (p.source) {
                paperSourceZotero => 'Zotero',
                paperSourceFeed => 'a feed',
                _ => 'by hand',
              }}.',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      );
    },
  );
}

class _CopyRow extends StatelessWidget {
  const _CopyRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    dense: true,
    title: Text(label),
    subtitle: SelectableText(value),
    trailing: IconButton(
      tooltip: 'Copy $label',
      icon: const Icon(Icons.copy),
      onPressed: () async {
        await Clipboard.setData(ClipboardData(text: value));
        if (context.mounted) showMessage(context, '$label copied.');
      },
    ),
  );
}
