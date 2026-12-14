import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';
import 'package:sasa_research/sasa_research.dart';

import '../data_controller.dart';
import '../device_settings.dart';
import '../secret_store.dart';
import 'reading_cache.dart';

/// A Zotero sync runs at most this often unless asked for.
const Duration zoteroSyncEvery = Duration(hours: 1);

/// Feeds are fetched at most this often unless asked for (arXiv rebuilds
/// its feeds once a day).
const Duration feedsFetchEvery = Duration(hours: 6);

/// How this device reads Zotero.
enum ZoteroMode {
  /// Not set up here.
  off,

  /// zotero.org, with the API key in this device's secure store.
  web,

  /// The Zotero desktop app on this computer (Linux).
  local,
}

/// The reading queue for the UI: the queue and read papers folded from the
/// log, the triage inbox from this device's feed cache, and the syncs that
/// fill them. Rules (order, matching, de-duplication) live in core.
final class ReadingController extends ChangeNotifier {
  ReadingController({
    required this.data,
    required this.secrets,
    required this.settings,
    required this.clock,
    required this.cache,
    required this.localZoteroAvailable,
    http.Client Function()? httpClient,
    Sleep? sleep,
    Random? random,
  }) : _newClient = httpClient ?? http.Client.new,
       _sleep = sleep ?? _delay,
       _random = random ?? Random.secure() {
    data.addListener(notifyListeners);
  }

  final DataController data;
  final SecretStore secrets;
  final DeviceSettings settings;
  final Clock clock;
  final ReadingCacheStore cache;

  /// Whether the Zotero desktop local API can be offered (Linux).
  final bool localZoteroAvailable;
  final http.Client Function() _newClient;
  final Sleep _sleep;

  static Future<void> _delay(Duration d) => Future<void>.delayed(d);
  final Random _random;

  ReadingCache? _cache;
  bool _syncing = false;
  String? _zoteroError;
  String? _feedError;
  ZoteroMode? _mode;
  Future<void>? _running;

  AppState get _state => data.snapshot?.state ?? AppState.empty;
  ReadingSettings get _settings =>
      data.config?.reading ?? ReadingSettings.defaults();

  /// Papers being read, then to read.
  List<PaperRecord> get queue => readingQueue(_state);

  /// Papers read, latest first.
  List<PaperRecord> get read => papersRead(_state);

  /// Feed items not queued or dismissed yet, newest first.
  List<InboxPaper> get inbox => triageInbox(_cache?.inbox ?? const [], _state);

  PaperRecord? paper(String id) => _state.papers[id];

  bool get syncing => _syncing;

  /// The last Zotero problem, for the user.
  String? get zoteroError => _zoteroError;

  /// The last feed problem, for the user.
  String? get feedError => _feedError;

  DateTime? get zoteroSyncedAt => _cache?.zoteroSyncedAt;
  DateTime? get feedsFetchedAt => _cache?.feedsFetchedAt;

  /// How Zotero is read here; null until [load]ed.
  ZoteroMode? get zoteroMode => _mode;

  /// Loads the device cache and the Zotero mode.
  Future<void> load() async {
    _cache ??= await cache.load();
    _mode = await _currentMode();
    notifyListeners();
  }

  Future<ZoteroMode> _currentMode() async {
    if (localZoteroAvailable && await settings.zoteroLocal()) {
      return ZoteroMode.local;
    }
    final key = await secrets.zoteroKey();
    return key != null && _settings.zoteroUserId != null
        ? ZoteroMode.web
        : ZoteroMode.off;
  }

  /// Syncs Zotero and fetches the feeds when they are due ([force]: now).
  /// A call during a run waits for it; unforced, it then stops there.
  Future<void> refresh({bool force = false}) async {
    if (_running case final running?) {
      await running;
      if (!force) return;
    }
    return _running ??= _refresh(force).whenComplete(() => _running = null);
  }

  Future<void> _refresh(bool force) async {
    if (!data.isOpen || data.config == null) return;
    await load();
    _syncing = true;
    notifyListeners();
    final client = _newClient();
    try {
      final now = clock.now();
      final c = _cache!;
      if (force || _due(c.zoteroSyncedAt, zoteroSyncEvery, now)) {
        await _syncZotero(client, force: force);
      }
      if (force || _due(c.feedsFetchedAt, feedsFetchEvery, now)) {
        await _fetchFeeds(client);
      }
    } finally {
      client.close();
      _syncing = false;
      notifyListeners();
    }
  }

  static bool _due(DateTime? last, Duration every, DateTime now) =>
      last == null || !now.isBefore(last.add(every));

  Future<void> _syncZotero(http.Client client, {required bool force}) async {
    final mode = _mode ?? ZoteroMode.off;
    final filter = _settings.zoteroFilter;
    if (mode == ZoteroMode.off || filter == null) {
      _zoteroError = null;
      return;
    }
    final ZoteroLibrary library;
    if (mode == ZoteroMode.local) {
      library = ZoteroLibrary.local();
    } else {
      final key = await secrets.zoteroKey();
      final user = _settings.zoteroUserId;
      if (key == null || user == null) return;
      library = ZoteroLibrary.web(userId: user, apiKey: key);
    }
    final zotero = ZoteroClient(library, client: client, sleep: _sleep);
    try {
      final result = await zotero.papers(
        filter,
        // A forced sync reads everything: the filter may have changed.
        ifModifiedSinceVersion: force ? null : _cache!.zoteroVersion,
      );
      if (result != null) {
        await _appendAll(zoteroAdditions(_state, result.papers));
      }
      _zoteroError = null;
      await _saveCache(
        _cache!.copyWith(
          zoteroVersion: result?.libraryVersion,
          clearZoteroVersion: result != null && result.libraryVersion == null,
          zoteroSyncedAt: clock.now(),
        ),
      );
    } on ResearchException catch (e) {
      _zoteroError = e.message;
    }
  }

  Future<void> _fetchFeeds(http.Client client) async {
    final feeds = _settings.feeds;
    final feedClient = FeedClient(client: client, clock: clock, sleep: _sleep);
    final fetched = <InboxPaper>[];
    final problems = <String>[];
    final now = clock.now();
    for (final url in feeds) {
      try {
        for (final item in await feedClient.fetch(url)) {
          if (item.isReplacement) continue;
          fetched.add(
            InboxPaper(
              info: item.info,
              feed: url,
              firstSeen: now,
              published: item.published,
            ),
          );
        }
      } on ResearchException catch (e) {
        problems.add(e.message);
      }
    }
    _feedError = problems.isEmpty ? null : problems.join(' ');
    // Items of feeds no longer followed leave the inbox.
    final kept = [
      for (final i in _cache!.inbox)
        if (feeds.contains(i.feed)) i,
    ];
    await _saveCache(
      _cache!.copyWith(
        inbox: mergeInbox(kept, fetched, now: now),
        feedsFetchedAt: now,
      ),
    );
  }

  Future<void> _saveCache(ReadingCache next) async {
    _cache = next;
    try {
      await cache.save(next);
    } on Object catch (e) {
      debugPrint('Reading cache not saved: ${e.runtimeType}');
    }
  }

  // ---- Queue changes (logged) ----

  /// Moves [item] from the inbox to the queue.
  Future<String?> accept(InboxPaper item) =>
      _triaged(_append(acceptInboxPaper(item)));

  /// Turns [item] down; it does not come back.
  Future<String?> dismiss(InboxPaper item) =>
      _triaged(_append(PaperDismissed(paperId: item.id)));

  // ---- Triage time (logged as news/veille) ----

  TriageSpan? _triage;

  /// Whether inbox decisions are being timed.
  bool get triageOpen => _triage != null;

  /// Counts a saved inbox decision towards triage time; a span closed by
  /// a long pause is logged at once.
  Future<String?> _triaged(Future<String?> decision) async {
    final problem = await decision;
    if (problem != null) return problem;
    final step = triageDecision(_triage, clock.now());
    _triage = step.open;
    if (step.closed case final closed?) await _logTriage(closed);
    return null;
  }

  /// Ends triage timing (leaving the reading screen, app in background):
  /// logs the session when long enough.
  Future<void> endTriage() async {
    final span = _triage;
    if (span == null) return;
    _triage = null;
    await _logTriage(span);
  }

  Future<void> _logTriage(TriageSpan span) async {
    final session = triageSession(
      span,
      categories: data.config?.categories ?? const [],
      state: _state,
      sessionId: uuidV4(_random),
    );
    if (session == null) return;
    final problem = await _append(session);
    if (problem != null) debugPrint('Triage time not saved.');
  }

  Future<String?> setStatus(PaperRecord p, PaperStatus status) =>
      _append(PaperStatusChanged(paperId: p.paperId, status: status));

  Future<String?> setNote(PaperRecord p, String note) =>
      _append(PaperNoteChanged(paperId: p.paperId, note: note.trim()));

  /// Takes [p] out of the queue; a Zotero sync will not bring it back.
  Future<String?> remove(PaperRecord p) =>
      _append(PaperDismissed(paperId: p.paperId));

  /// Adds [info] by hand. Returns a message when it cannot.
  Future<String?> add(PaperInfo info) async {
    if (findPaper(_state, info) case final existing?) {
      return '“${shortTitle(existing.title)}” is already in your queue.';
    }
    final id = info.id ?? 'manual:${uuidV4(_random)}';
    return _append(PaperAdded.of(info, paperId: id, source: paperSourceManual));
  }

  /// Looks up the paper of a DOI or arXiv id (or a link to one). Null when
  /// [text] is neither; throws [ResearchException] when the service fails
  /// or does not know it.
  Future<PaperInfo?> lookup(String text) async {
    final q = PaperQuery.parse(text);
    if (q == null) return null;
    final client = _newClient();
    try {
      final found = await PaperLookup(
        client: client,
        clock: clock,
        sleep: _sleep,
      ).lookup(q);
      if (found == null) throw ResearchException('No paper found for $q.');
      return found;
    } finally {
      client.close();
    }
  }

  Future<String?> _append(EventPayload p) => _appendAll([p]);

  Future<String?> _appendAll(List<EventPayload> events) async {
    if (events.isEmpty) return null;
    final log = data.log;
    if (log == null) return 'No synced folder is open.';
    try {
      for (final e in events) {
        await log.append(e);
      }
    } on Exception catch (e) {
      return 'Not saved: $e';
    }
    await data.reload();
    return null;
  }

  // ---- Zotero setup ----

  /// Checks [apiKey] with zotero.org, then keeps it on this device and the
  /// library's user id in the shared settings. Returns a message on failure.
  Future<String?> connectZotero(String apiKey) async {
    final key = apiKey.trim();
    if (key.isEmpty) return 'Paste a Zotero API key.';
    final client = _newClient();
    final ZoteroKeyInfo info;
    try {
      info = await ZoteroClient.keyInfo(key, client: client);
    } on ResearchException catch (e) {
      return e.message;
    } finally {
      client.close();
    }
    if (!info.canReadLibrary) {
      return 'This key cannot read your library: allow "Library access" '
          'when creating it.';
    }
    await secrets.setZoteroKey(key);
    final problem = await data.updateConfig(
      ConfigEdits.updateReading((r) => r.copyWith(zoteroUserId: info.userId)),
    );
    if (problem != null) return problem;
    await settings.setZoteroLocal(false);
    await _resetZotero();
    return null;
  }

  /// Forgets this device's Zotero key and stops using the local API.
  Future<void> disconnectZotero() async {
    await secrets.setZoteroKey(null);
    await settings.setZoteroLocal(false);
    await _resetZotero();
  }

  /// Reads Zotero through the desktop app on this computer, or not.
  Future<void> useLocalZotero(bool on) async {
    await settings.setZoteroLocal(on);
    await _resetZotero();
  }

  /// Saves which items to queue: a tag, or a collection when [collection].
  Future<String?> setZoteroFilter({
    required bool collection,
    required String value,
  }) async {
    final v = value.trim();
    if (v.isEmpty) return collection ? 'Name a collection.' : 'Name a tag.';
    final problem = await data.updateConfig(
      ConfigEdits.updateReading(
        (r) => collection
            ? r.copyWith(zoteroCollection: v)
            : r.copyWith(zoteroTag: v, clearCollection: true),
      ),
    );
    if (problem == null) await _resetZotero();
    return problem;
  }

  Future<void> _resetZotero() async {
    _zoteroError = null;
    await load();
    await _saveCache(_cache!.copyWith(clearZoteroVersion: true));
    notifyListeners();
  }

  /// Follows the feed typed in [entry] (an arXiv category or a URL).
  Future<String?> addFeed(String entry) async {
    final url = feedUrlFor(entry);
    if (url == null) {
      return 'Type an arXiv category such as cs.NI, or a feed address '
          'starting with https://.';
    }
    final problem = await data.updateConfig(ConfigEdits.addFeed(url));
    if (problem == null) unawaited(fetchFeeds());
    return problem;
  }

  /// Fetches the feeds now (a feed was just added). Shares a sync already
  /// running.
  Future<void> fetchFeeds() =>
      _running ??= _fetchFeedsNow().whenComplete(() => _running = null);

  Future<void> _fetchFeedsNow() async {
    if (!data.isOpen) return;
    await load();
    final client = _newClient();
    _syncing = true;
    notifyListeners();
    try {
      await _fetchFeeds(client);
    } finally {
      client.close();
      _syncing = false;
      notifyListeners();
    }
  }

  Future<String?> removeFeed(String url) =>
      data.updateConfig(ConfigEdits.removeFeed(url));

  @override
  void dispose() {
    data.removeListener(notifyListeners);
    super.dispose();
  }
}
