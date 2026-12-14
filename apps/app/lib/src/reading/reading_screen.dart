import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import '../category_style.dart';
import 'add_paper_dialog.dart';
import 'paper_detail_screen.dart';
import 'reading_controller.dart';
import 'reading_settings_screen.dart';

/// The reading queue: papers to read, the triage inbox of feed items, and
/// papers read.
class ReadingScreen extends StatefulWidget {
  const ReadingScreen({super.key, required this.controller});

  final ReadingController controller;

  @override
  State<ReadingScreen> createState() => _ReadingScreenState();
}

class _ReadingScreenState extends State<ReadingScreen> {
  ReadingController get _c => widget.controller;

  /// Triage time ends when the app is hidden or the screen closed.
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onHide: _c.endTriage);
    _c.refresh();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _c.endTriage();
    super.dispose();
  }

  void _openSettings() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ReadingSettingsScreen(controller: _c),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _c,
    builder: (context, _) {
      final inbox = _c.inbox;
      return DefaultTabController(
        length: 3,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Reading'),
            actions: [
              IconButton(
                tooltip: 'Sync Zotero and feeds',
                icon: const Icon(Icons.sync),
                onPressed: _c.syncing ? null : () => _c.refresh(force: true),
              ),
              IconButton(
                tooltip: 'Reading sources',
                icon: const Icon(Icons.tune),
                onPressed: _openSettings,
              ),
            ],
            bottom: TabBar(
              tabs: [
                const Tab(text: 'Queue'),
                Tab(
                  child: Badge.count(
                    count: inbox.length,
                    isLabelVisible: inbox.isNotEmpty,
                    offset: const Offset(16, -4),
                    child: const Text('Inbox'),
                  ),
                ),
                const Tab(text: 'Read'),
              ],
            ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => showAddPaperDialog(context, controller: _c),
            icon: const Icon(Icons.add),
            label: const Text('Paper'),
          ),
          body: Column(
            children: [
              if (_c.syncing) const LinearProgressIndicator(),
              Expanded(
                child: TabBarView(
                  children: [
                    _QueueTab(controller: _c, onOpenSettings: _openSettings),
                    _InboxTab(controller: _c, onOpenSettings: _openSettings),
                    _ReadTab(controller: _c),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _QueueTab extends StatelessWidget {
  const _QueueTab({required this.controller, required this.onOpenSettings});

  final ReadingController controller;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final queue = controller.queue;
    return RefreshIndicator(
      onRefresh: () => controller.refresh(force: true),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          if (controller.zoteroError case final e?)
            _Problem(icon: Icons.sync_problem, text: 'Zotero: $e'),
          if (queue.isEmpty)
            _Empty(
              icon: Icons.menu_book_outlined,
              title: 'Nothing to read yet',
              text:
                  'Add a paper by DOI or arXiv id, accept one from the '
                  'inbox, or sync a Zotero tag or collection.',
              action: 'Reading sources',
              onAction: onOpenSettings,
            ),
          for (final (i, p) in queue.indexed)
            PaperTile(
              paper: p,
              next: i == 0,
              onTap: () => openPaper(context, controller, p.paperId),
            ),
        ],
      ),
    );
  }
}

class _InboxTab extends StatelessWidget {
  const _InboxTab({required this.controller, required this.onOpenSettings});

  final ReadingController controller;
  final VoidCallback onOpenSettings;

  Future<void> _do(
    BuildContext context,
    Future<String?> Function() action,
    String done,
  ) async {
    final problem = await action();
    if (context.mounted) showMessage(context, problem ?? done);
  }

  @override
  Widget build(BuildContext context) {
    final inbox = controller.inbox;
    final noFeeds = (controller.data.config?.reading.feeds ?? const []).isEmpty;
    return RefreshIndicator(
      onRefresh: () => controller.refresh(force: true),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 96),
        children: [
          if (controller.feedError case final e?)
            _Problem(icon: Icons.rss_feed, text: e),
          if (inbox.isEmpty)
            _Empty(
              icon: Icons.inbox_outlined,
              title: noFeeds ? 'No feeds followed' : 'Inbox is empty',
              text: noFeeds
                  ? 'Follow an arXiv category (such as cs.NI) or any RSS '
                        'feed: new papers land here to accept or dismiss.'
                  : 'New items from your feeds appear here. arXiv '
                        'announces new papers on weekdays.',
              action: noFeeds ? 'Add a feed' : null,
              onAction: onOpenSettings,
            ),
          for (final item in inbox)
            _InboxTile(
              item: item,
              onAccept: () => _do(
                context,
                () => controller.accept(item),
                'Added to your queue.',
              ),
              onDismiss: () =>
                  _do(context, () => controller.dismiss(item), 'Dismissed.'),
            ),
        ],
      ),
    );
  }
}

class _ReadTab extends StatelessWidget {
  const _ReadTab({required this.controller});

  final ReadingController controller;

  @override
  Widget build(BuildContext context) {
    final read = controller.read;
    return ListView(
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        if (read.isEmpty)
          const _Empty(
            icon: Icons.done_all,
            title: 'No papers read yet',
            text: 'Papers you mark as read are listed here, with your notes.',
          ),
        for (final p in read)
          PaperTile(
            paper: p,
            onTap: () => openPaper(context, controller, p.paperId),
          ),
      ],
    );
  }
}

/// Opens the detail screen of paper [id].
void openPaper(BuildContext context, ReadingController c, String id) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PaperDetailScreen(controller: c, paperId: id),
      ),
    );

/// One paper of the queue or the read list.
class PaperTile extends StatelessWidget {
  const PaperTile({
    super.key,
    required this.paper,
    required this.onTap,
    this.next = false,
  });

  final PaperRecord paper;
  final VoidCallback onTap;

  /// The paper "read a paper" suggestions name.
  final bool next;

  @override
  Widget build(BuildContext context) {
    final byline = paper.info.byline;
    final note = paper.note;
    final status = switch (paper.status) {
      PaperStatus.reading => 'Reading',
      PaperStatus.toRead => next ? 'Next' : null,
      PaperStatus.read => null,
    };
    return ListTile(
      leading: Icon(switch (paper.status) {
        PaperStatus.toRead => Icons.bookmark_border,
        PaperStatus.reading => Icons.auto_stories_outlined,
        PaperStatus.read => Icons.task_alt,
      }),
      title: Text(paper.title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: byline.isEmpty && note == null
          ? null
          : Text(
              [
                if (byline.isNotEmpty) byline,
                if (note != null) '“$note”',
              ].join('\n'),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
      trailing: status == null ? null : Chip(label: Text(status)),
      onTap: onTap,
    );
  }
}

class _InboxTile extends StatelessWidget {
  const _InboxTile({
    required this.item,
    required this.onAccept,
    required this.onDismiss,
  });

  final InboxPaper item;
  final VoidCallback onAccept;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final info = item.info;
    final theme = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(info.title, style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              [
                if (info.byline.isNotEmpty) info.byline,
                feedLabel(item.feed),
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            if (info.abstract case final a?)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  a,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton.icon(
                  onPressed: onDismiss,
                  icon: const Icon(Icons.close),
                  label: const Text('Dismiss'),
                ),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: onAccept,
                  icon: const Icon(Icons.playlist_add),
                  label: const Text('To read'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
    child: Column(
      children: [
        Icon(icon, size: 40),
        const SizedBox(height: 12),
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(text, textAlign: TextAlign.center),
        if (action != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onAction, child: Text(action!)),
        ],
      ],
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
    color: Theme.of(context).colorScheme.secondaryContainer,
    child: ListTile(leading: Icon(icon), title: Text(text)),
  );
}
