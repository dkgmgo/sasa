import 'package:flutter/material.dart';
import 'package:sasa_core/sasa_core.dart';

import '../category_style.dart';
import 'reading_controller.dart';

/// Opens [ReadingSettingsScreen].
void openReadingSettings(BuildContext context, ReadingController c) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReadingSettingsScreen(controller: c),
      ),
    );

/// Where the reading queue comes from: Zotero (Web API key, or the desktop
/// app on Linux; a tag or a collection) and the feeds of the triage inbox.
class ReadingSettingsScreen extends StatefulWidget {
  const ReadingSettingsScreen({super.key, required this.controller});

  final ReadingController controller;

  @override
  State<ReadingSettingsScreen> createState() => _ReadingSettingsScreenState();
}

class _ReadingSettingsScreenState extends State<ReadingSettingsScreen> {
  ReadingController get _c => widget.controller;
  final _key = TextEditingController();
  final _feed = TextEditingController();
  late final _filter = TextEditingController(text: _currentFilterValue);
  late bool _byCollection =
      _c.data.config?.reading.zoteroCollection?.trim().isNotEmpty ?? false;
  bool _busy = false;

  String get _currentFilterValue {
    final r = _c.data.config?.reading ?? ReadingSettings.defaults();
    return r.zoteroFilter?.collection ?? r.zoteroFilter?.tag ?? '';
  }

  @override
  void initState() {
    super.initState();
    _c.load();
  }

  @override
  void dispose() {
    _key.dispose();
    _feed.dispose();
    _filter.dispose();
    super.dispose();
  }

  Future<void> _run(
    Future<String?> Function() action, {
    String? done,
    VoidCallback? onDone,
  }) async {
    setState(() => _busy = true);
    final problem = await action();
    if (!mounted) return;
    setState(() => _busy = false);
    if (problem == null) onDone?.call();
    final message = problem ?? done;
    if (message != null) showMessage(context, message);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Reading sources')),
    body: ListenableBuilder(
      listenable: _c,
      builder: (context, _) {
        final config = _c.data.config;
        if (config == null) return const SizedBox.shrink();
        final reading = config.reading;
        final mode = _c.zoteroMode;
        final theme = Theme.of(context);
        return ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const _Header('Zotero'),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Items with a tag (or in a collection) join your queue. '
                'Sasa only reads Zotero: it never changes your library.',
              ),
            ),
            if (_c.localZoteroAvailable)
              SwitchListTile(
                title: const Text('Use Zotero on this computer'),
                subtitle: const Text(
                  'Needs Zotero 7 running, with “Allow other applications on '
                  'this computer to communicate with Zotero” on (Settings → '
                  'Advanced). No key needed.',
                ),
                value: mode == ZoteroMode.local,
                onChanged: _busy
                    ? null
                    : (on) => _run(() async {
                        await _c.useLocalZotero(on);
                        return null;
                      }),
              ),
            if (mode == ZoteroMode.web)
              ListTile(
                leading: const Icon(Icons.cloud_done_outlined),
                title: const Text('Connected to zotero.org'),
                subtitle: Text(
                  'Library of user ${reading.zoteroUserId}. The key stays on '
                  'this device.',
                ),
                trailing: TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run(() async {
                          await _c.disconnectZotero();
                          return null;
                        }, done: 'Zotero key removed from this device.'),
                  child: const Text('Disconnect'),
                ),
              )
            else if (mode != ZoteroMode.local) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: TextField(
                  controller: _key,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Zotero API key',
                    helperText:
                        'Create one at zotero.org/settings/keys with read '
                        'access to your library. Kept in this device’s '
                        'keyring, never in the synced folder.',
                    helperMaxLines: 3,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => _c.connectZotero(_key.text),
                            done: 'Connected to Zotero.',
                            onDone: _key.clear,
                          ),
                    child: const Text('Connect'),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Tag'),
                    icon: Icon(Icons.sell_outlined),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Collection'),
                    icon: Icon(Icons.folder_outlined),
                  ),
                ],
                selected: {_byCollection},
                onSelectionChanged: (s) =>
                    setState(() => _byCollection = s.single),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _filter,
                      decoration: InputDecoration(
                        labelText: _byCollection ? 'Collection name' : 'Tag',
                        hintText: _byCollection ? 'To read' : 'to-read',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => _c.setZoteroFilter(
                              collection: _byCollection,
                              value: _filter.text,
                            ),
                            done: 'Saved. Sync to read it now.',
                          ),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ),
            if (_c.zoteroError case final e?)
              ListTile(
                leading: Icon(
                  Icons.error_outline,
                  color: theme.colorScheme.error,
                ),
                title: Text(e),
              ),
            const _Header('Feeds'),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'New items land in the inbox, to accept or dismiss. arXiv '
                'replacements (new versions of old papers) are left out.',
              ),
            ),
            for (final url in reading.feeds)
              ListTile(
                leading: const Icon(Icons.rss_feed),
                title: Text(feedLabel(url)),
                subtitle: Text(url),
                trailing: IconButton(
                  tooltip: 'Stop following',
                  icon: const Icon(Icons.close),
                  onPressed: _busy
                      ? null
                      : () => _run(() => _c.removeFeed(url)),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _feed,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: 'arXiv category or feed address',
                        hintText: 'cs.NI, or https://…',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => _c.addFeed(_feed.text),
                            onDone: _feed.clear,
                          ),
                    child: const Text('Follow'),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _Header extends StatelessWidget {
  const _Header(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );
}
