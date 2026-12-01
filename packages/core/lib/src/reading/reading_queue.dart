/// The reading queue: which paper is next, matching papers from Zotero and
/// feeds against it, and the triage inbox of feed items.
///
/// The queue itself is folded from the log (`paper.*` events); the inbox is
/// a device-local cache of feed items, filtered against the log.
library;

import '../json.dart';
import '../log/app_state.dart';
import '../log/events.dart';
import '../models/activity.dart';
import '../models/paper.dart';
import '../time_zones.dart';

/// Papers to read, in order: those being read (latest started first), then
/// those to read (oldest added first).
List<PaperRecord> readingQueue(AppState state) {
  final reading = [
    for (final p in state.papers.values)
      if (p.status == PaperStatus.reading) p,
  ]..sort((a, b) => _byDesc(a.statusChangedAt, b.statusChangedAt, a, b));
  final toRead = [
    for (final p in state.papers.values)
      if (p.status == PaperStatus.toRead) p,
  ]..sort((a, b) => _byAsc(a.addedAt, b.addedAt, a, b));
  return [...reading, ...toRead];
}

/// Papers read, latest first.
List<PaperRecord> papersRead(AppState state) => [
  for (final p in state.papers.values)
    if (p.status == PaperStatus.read) p,
]..sort((a, b) => _byDesc(a.statusChangedAt, b.statusChangedAt, a, b));

int _byAsc(DateTime? x, DateTime? y, PaperRecord a, PaperRecord b) {
  final c = (x ?? a.addedAt).compareTo(y ?? b.addedAt);
  return c != 0 ? c : a.paperId.compareTo(b.paperId);
}

int _byDesc(DateTime? x, DateTime? y, PaperRecord a, PaperRecord b) {
  final c = (y ?? b.addedAt).compareTo(x ?? a.addedAt);
  return c != 0 ? c : a.paperId.compareTo(b.paperId);
}

/// The paper a "read a paper" suggestion names: the first of
/// [readingQueue]; null when the queue is empty.
PaperRecord? nextPaper(AppState state) => readingQueue(state).firstOrNull;

/// The queued paper that shares an identifier with [info], if any.
PaperRecord? findPaper(AppState state, PaperInfo info) {
  final ids = info.ids;
  if (ids.isEmpty) return null;
  for (final p in state.papers.values) {
    if (ids.contains(p.paperId) || p.info.ids.any(ids.contains)) return p;
  }
  return null;
}

/// True when [info] is in the queue (any status) or was dismissed.
bool isKnownPaper(AppState state, PaperInfo info) =>
    info.ids.any(state.dismissedPapers.contains) ||
    findPaper(state, info) != null;

/// The `paper.added` events that bring new Zotero [items] into the queue:
/// items already queued or dismissed are skipped, and so are repeats
/// within [items].
List<PaperAdded> zoteroAdditions(AppState state, Iterable<PaperInfo> items) {
  final out = <PaperAdded>[];
  final seen = <String>{};
  for (final info in items) {
    final id = info.id;
    if (id == null || isKnownPaper(state, info)) continue;
    if (info.ids.any(seen.contains)) continue;
    seen.addAll(info.ids);
    out.add(PaperAdded.of(info, paperId: id, source: paperSourceZotero));
  }
  return out;
}

/// The status change to log when a focus session starts on [a]: a paper
/// still to read is now being read. Null otherwise.
PaperStatusChanged? readingStartedBy(Activity a, AppState state) {
  final id = a.paperId;
  if (id == null) return null;
  final paper = state.papers[id];
  if (paper == null || paper.status != PaperStatus.toRead) return null;
  return PaperStatusChanged(paperId: id, status: PaperStatus.reading);
}

/// [title] cut to at most [max] characters, on a word when it can, with an
/// ellipsis.
String shortTitle(String title, {int max = 60}) {
  final t = title.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (t.length <= max) return t;
  var cut = t.substring(0, max - 1);
  final space = cut.lastIndexOf(' ');
  if (space > max ~/ 2) cut = cut.substring(0, space);
  return '${cut.replaceFirst(RegExp(r'[\s,;:.–—-]+$'), '')}…';
}

// ---- Triage inbox ----

/// How long a feed item stays in the inbox after it was first fetched.
/// arXiv feeds only hold the day's announcements, so the device keeps them.
const Duration triageKeep = Duration(days: 14);

/// A feed item waiting in the triage inbox (cached on the device).
final class InboxPaper {
  InboxPaper({
    required this.info,
    required this.feed,
    required DateTime firstSeen,
    DateTime? published,
  }) : firstSeen = utcInstant(firstSeen),
       published = published == null ? null : utcInstant(published) {
    if (info.id == null) {
      throw ArgumentError('A feed item needs a DOI, arXiv id or link');
    }
  }

  factory InboxPaper.fromJson(Json j) => InboxPaper(
    info: PaperInfo.fromJson(j.reqObject('info')),
    feed: j.req<String>('feed'),
    firstSeen: j.reqInstant('firstSeen'),
    published: j.optInstant('published'),
  );

  final PaperInfo info;

  /// Address of the feed it came from.
  final String feed;

  /// When this device first fetched it.
  final DateTime firstSeen;

  /// Publication or announcement time given by the feed.
  final DateTime? published;

  String get id => info.id!;

  Json toJson() => {
    'info': info.toJson(),
    'feed': feed,
    'firstSeen': instantToJson(firstSeen),
    if (published != null) 'published': instantToJson(published!),
  };

  @override
  bool operator ==(Object other) =>
      other is InboxPaper &&
      other.info == info &&
      other.feed == feed &&
      other.firstSeen == firstSeen &&
      other.published == published;

  @override
  int get hashCode => Object.hash(info, feed, firstSeen, published);

  @override
  String toString() => 'InboxPaper($id)';
}

/// The cache after a fetch: [cached] plus new items from [fetched] (an item
/// seen before keeps its first sighting), without items first seen more
/// than [keep] before [now]. Order: cached first, then new ones.
List<InboxPaper> mergeInbox(
  Iterable<InboxPaper> cached,
  Iterable<InboxPaper> fetched, {
  required DateTime now,
  Duration keep = triageKeep,
}) {
  final byId = <String, InboxPaper>{};
  for (final i in [...cached, ...fetched]) {
    byId.putIfAbsent(i.id, () => i);
  }
  final oldest = utcInstant(now).subtract(keep);
  return [
    for (final i in byId.values)
      if (!i.firstSeen.isBefore(oldest)) i,
  ];
}

/// The inbox to show: cached items not queued and not dismissed, newest
/// first (by publication, else first sighting).
List<InboxPaper> triageInbox(Iterable<InboxPaper> cache, AppState state) {
  DateTime when(InboxPaper i) => i.published ?? i.firstSeen;
  return [
    for (final i in cache)
      if (!isKnownPaper(state, i.info)) i,
  ]..sort((a, b) {
    final c = when(b).compareTo(when(a));
    return c != 0 ? c : a.id.compareTo(b.id);
  });
}

/// The event that moves [item] from the inbox to the queue.
PaperAdded acceptInboxPaper(InboxPaper item) =>
    PaperAdded.of(item.info, paperId: item.id, source: paperSourceFeed);
