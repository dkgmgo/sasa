import '../json.dart';

/// Which Zotero items feed the reading queue: those with a tag, or those in
/// a collection (by name or key).
final class ZoteroFilter {
  const ZoteroFilter.tag(String this.tag) : collection = null;
  const ZoteroFilter.collection(String this.collection) : tag = null;

  final String? tag;
  final String? collection;

  @override
  bool operator ==(Object other) =>
      other is ZoteroFilter &&
      other.tag == tag &&
      other.collection == collection;

  @override
  int get hashCode => Object.hash(tag, collection);

  @override
  String toString() => tag != null ? 'tag "$tag"' : 'collection "$collection"';
}

/// Where the reading queue comes from, shared by every device. Secrets
/// (the Zotero key) stay on each device; so does the choice between the
/// Zotero web and local API.
final class ReadingSettings {
  ReadingSettings({
    this.zoteroUserId,
    this.zoteroTag = defaultZoteroTag,
    this.zoteroCollection,
    List<String> feeds = const [],
  }) : feeds = List.unmodifiable(feeds);

  factory ReadingSettings.defaults() => ReadingSettings();

  factory ReadingSettings.fromJson(Json j) => ReadingSettings(
    zoteroUserId: j.opt<String>('zoteroUserId'),
    zoteroTag: j.opt<String>('zoteroTag') ?? defaultZoteroTag,
    zoteroCollection: j.opt<String>('zoteroCollection'),
    feeds: switch (j.opt<List<Object?>>('feeds')) {
      null => const [],
      final list => [
        for (final f in list)
          if (f is String) f else throw FormatException('Bad feed: $f'),
      ],
    },
  );

  static const defaultZoteroTag = 'to-read';

  /// Numeric Zotero user id of the library (found from the API key).
  final String? zoteroUserId;

  /// Items with this tag are queued, unless [zoteroCollection] is set.
  final String zoteroTag;

  /// Items in this collection (name or 8-character key) are queued.
  final String? zoteroCollection;

  /// RSS or Atom addresses whose items go to the triage inbox.
  final List<String> feeds;

  /// The collection when one is set, else the tag; null when neither is.
  ZoteroFilter? get zoteroFilter {
    final c = zoteroCollection?.trim() ?? '';
    if (c.isNotEmpty) return ZoteroFilter.collection(c);
    final t = zoteroTag.trim();
    return t.isEmpty ? null : ZoteroFilter.tag(t);
  }

  ReadingSettings copyWith({
    String? zoteroUserId,
    String? zoteroTag,
    String? zoteroCollection,
    List<String>? feeds,
    bool clearUserId = false,
    bool clearCollection = false,
  }) => ReadingSettings(
    zoteroUserId: clearUserId ? null : zoteroUserId ?? this.zoteroUserId,
    zoteroTag: zoteroTag ?? this.zoteroTag,
    zoteroCollection: clearCollection
        ? null
        : zoteroCollection ?? this.zoteroCollection,
    feeds: feeds ?? this.feeds,
  );

  Json toJson() => {
    if (zoteroUserId != null) 'zoteroUserId': zoteroUserId,
    'zoteroTag': zoteroTag,
    if (zoteroCollection != null) 'zoteroCollection': zoteroCollection,
    'feeds': feeds,
  };

  @override
  bool operator ==(Object other) =>
      other is ReadingSettings &&
      other.zoteroUserId == zoteroUserId &&
      other.zoteroTag == zoteroTag &&
      other.zoteroCollection == zoteroCollection &&
      listEquals(other.feeds, feeds);

  @override
  int get hashCode => Object.hash(
    zoteroUserId,
    zoteroTag,
    zoteroCollection,
    Object.hashAll(feeds),
  );
}

/// arXiv's RSS address for a category (or `+`-joined categories).
const String arxivRssBase = 'https://rss.arxiv.org/rss/';

final _arxivCategories = RegExp(
  r'^[a-z-]+(?:\.[A-Za-z-]+)?(?:\+[a-z-]+(?:\.[A-Za-z-]+)?)*$',
);

/// The feed address for what the user typed: an `http(s)` URL as is, or an
/// arXiv category such as `cs.NI` (or `cs.NI+cs.DC`) as its RSS address.
/// Null for anything else.
String? feedUrlFor(String entry) {
  final t = entry.trim();
  if (t.isEmpty) return null;
  if (_arxivCategories.hasMatch(t)) return '$arxivRssBase$t';
  final u = Uri.tryParse(t);
  if (u == null || u.host.isEmpty) return null;
  if (u.scheme != 'https' && u.scheme != 'http') return null;
  return t;
}

/// A short name for a feed address: `arXiv cs.NI`, else the host.
String feedLabel(String url) {
  if (url.startsWith(arxivRssBase)) {
    return 'arXiv ${url.substring(arxivRssBase.length)}';
  }
  return Uri.tryParse(url)?.host ?? url;
}
