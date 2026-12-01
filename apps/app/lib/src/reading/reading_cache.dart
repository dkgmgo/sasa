import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sasa_core/sasa_core.dart';

/// What this device remembers between reading-queue syncs: the feed items
/// waiting in the triage inbox (arXiv feeds only hold one day) and when
/// each source was last read. Kept in the app's cache directory, never in
/// the synced folder: the queue itself is in the log.
@immutable
final class ReadingCache {
  ReadingCache({
    List<InboxPaper> inbox = const [],
    this.zoteroVersion,
    this.zoteroSyncedAt,
    this.feedsFetchedAt,
  }) : inbox = List.unmodifiable(inbox);

  factory ReadingCache.fromJson(Map<String, Object?> j) {
    DateTime? at(String key) =>
        j[key] is String ? DateTime.tryParse(j[key]! as String)?.toUtc() : null;
    return ReadingCache(
      inbox: [
        for (final e in j['inbox'] is List ? j['inbox']! as List : const [])
          if (e is Map<String, Object?>) ?_tryInbox(e),
      ],
      zoteroVersion: j['zoteroVersion'] is int
          ? j['zoteroVersion']! as int
          : null,
      zoteroSyncedAt: at('zoteroSyncedAt'),
      feedsFetchedAt: at('feedsFetchedAt'),
    );
  }

  static final empty = ReadingCache();

  final List<InboxPaper> inbox;

  /// Zotero library version of the last sync, to skip an unchanged library.
  final int? zoteroVersion;
  final DateTime? zoteroSyncedAt;
  final DateTime? feedsFetchedAt;

  ReadingCache copyWith({
    List<InboxPaper>? inbox,
    int? zoteroVersion,
    bool clearZoteroVersion = false,
    DateTime? zoteroSyncedAt,
    DateTime? feedsFetchedAt,
  }) => ReadingCache(
    inbox: inbox ?? this.inbox,
    zoteroVersion: clearZoteroVersion
        ? null
        : zoteroVersion ?? this.zoteroVersion,
    zoteroSyncedAt: zoteroSyncedAt ?? this.zoteroSyncedAt,
    feedsFetchedAt: feedsFetchedAt ?? this.feedsFetchedAt,
  );

  Map<String, Object?> toJson() => {
    'inbox': [for (final i in inbox) i.toJson()],
    if (zoteroVersion != null) 'zoteroVersion': zoteroVersion,
    if (zoteroSyncedAt != null)
      'zoteroSyncedAt': zoteroSyncedAt!.toUtc().toIso8601String(),
    if (feedsFetchedAt != null)
      'feedsFetchedAt': feedsFetchedAt!.toUtc().toIso8601String(),
  };
}

InboxPaper? _tryInbox(Map<String, Object?> j) {
  try {
    return InboxPaper.fromJson(j);
  } on Object {
    return null; // One bad entry does not lose the rest.
  }
}

/// Loads and saves the [ReadingCache].
abstract interface class ReadingCacheStore {
  Future<ReadingCache> load();
  Future<void> save(ReadingCache cache);
}

/// [ReadingCacheStore] in a JSON file of the app's cache directory.
final class FileReadingCacheStore implements ReadingCacheStore {
  FileReadingCacheStore([this._file]);

  File? _file;

  Future<File> _path() async => _file ??= File(
    '${(await getApplicationCacheDirectory()).path}/reading.json',
  );

  @override
  Future<ReadingCache> load() async {
    try {
      final f = await _path();
      if (!f.existsSync()) return ReadingCache.empty;
      final j = jsonDecode(await f.readAsString());
      return j is Map<String, Object?>
          ? ReadingCache.fromJson(j)
          : ReadingCache.empty;
    } on Object catch (e) {
      debugPrint('Reading cache not loaded: ${e.runtimeType}');
      return ReadingCache.empty; // A cache: start again.
    }
  }

  @override
  Future<void> save(ReadingCache cache) async {
    final f = await _path();
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(cache.toJson()), flush: true);
    await tmp.rename(f.path);
  }
}

/// In-memory [ReadingCacheStore] for tests.
final class MemoryReadingCacheStore implements ReadingCacheStore {
  MemoryReadingCacheStore([ReadingCache? cache])
    : cache = cache ?? ReadingCache.empty;

  ReadingCache cache;

  @override
  Future<ReadingCache> load() async => cache;

  @override
  Future<void> save(ReadingCache value) async => cache = value;
}
