import '../json.dart';

/// What is known about a paper, wherever it came from (Zotero, a feed, a
/// DOI or arXiv lookup, or typed in by hand).
final class PaperInfo {
  PaperInfo({
    required this.title,
    List<String> authors = const [],
    this.year,
    String? doi,
    String? arxivId,
    this.url,
    this.abstract,
    this.venue,
    this.zoteroKey,
  }) : authors = List.unmodifiable(authors),
       doi = doi == null ? null : normalizeDoi(doi),
       arxivId = arxivId == null ? null : parseArxivId(arxivId);

  factory PaperInfo.fromJson(Json j) => PaperInfo(
    title: j.req<String>('title'),
    authors: switch (j.opt<List<Object?>>('authors')) {
      null => const [],
      final list => [
        for (final a in list)
          if (a is String) a else throw FormatException('Bad author: $a'),
      ],
    },
    year: j.opt<int>('year'),
    doi: j.opt<String>('doi'),
    arxivId: j.opt<String>('arxivId'),
    url: j.opt<String>('url'),
    abstract: j.opt<String>('abstract'),
    venue: j.opt<String>('venue'),
    zoteroKey: j.opt<String>('zoteroKey'),
  );

  final String title;

  /// Display names, in order ("Ada Lovelace").
  final List<String> authors;
  final int? year;

  /// Lower-case DOI without a resolver prefix (`10.1145/3544216.3544249`).
  final String? doi;

  /// arXiv id without version (`2411.01234`, `cs/0112017`).
  final String? arxivId;
  final String? url;
  final String? abstract;

  /// Journal, conference or archive.
  final String? venue;

  /// Key of the Zotero item it came from.
  final String? zoteroKey;

  /// Its id in the reading queue (see [paperIdFor]); null when it has no
  /// identifier at all (a paper typed in by title only).
  String? get id =>
      paperIdFor(doi: doi, arxivId: arxivId, zoteroKey: zoteroKey, url: url);

  /// Every id it could have been logged under, best first: two records
  /// that share one are the same paper.
  Set<String> get ids =>
      paperIdsFor(doi: doi, arxivId: arxivId, zoteroKey: zoteroKey, url: url);

  /// `Lovelace et al. · 2026 · Venue`, leaving out what is unknown.
  String get byline => [
    if (authors.isNotEmpty)
      authors.length == 1
          ? _family(authors.first)
          : authors.length == 2
          ? '${_family(authors[0])} & ${_family(authors[1])}'
          : '${_family(authors.first)} et al.',
    if (year != null) '$year',
    if (venue != null && venue!.isNotEmpty) venue!,
  ].join(' · ');

  /// The best link to open: the URL, else the DOI or arXiv page.
  String? get link =>
      url ??
      (doi != null
          ? 'https://doi.org/$doi'
          : arxivId != null
          ? 'https://arxiv.org/abs/$arxivId'
          : null);

  Json toJson() => {
    'title': title,
    if (authors.isNotEmpty) 'authors': authors,
    if (year != null) 'year': year,
    if (doi != null) 'doi': doi,
    if (arxivId != null) 'arxivId': arxivId,
    if (url != null) 'url': url,
    if (abstract != null) 'abstract': abstract,
    if (venue != null) 'venue': venue,
    if (zoteroKey != null) 'zoteroKey': zoteroKey,
  };

  @override
  bool operator ==(Object other) =>
      other is PaperInfo &&
      other.title == title &&
      listEquals(other.authors, authors) &&
      other.year == year &&
      other.doi == doi &&
      other.arxivId == arxivId &&
      other.url == url &&
      other.abstract == abstract &&
      other.venue == venue &&
      other.zoteroKey == zoteroKey;

  @override
  int get hashCode => Object.hash(
    title,
    Object.hashAll(authors),
    year,
    doi,
    arxivId,
    url,
    abstract,
    venue,
    zoteroKey,
  );

  @override
  String toString() => 'PaperInfo(${id ?? title})';
}

String _family(String name) {
  final parts = name.trim().split(RegExp(r'\s+'));
  return parts.isEmpty ? name : parts.last;
}

/// The arXiv DOI prefix: `10.48550/arXiv.<id>` is the arXiv paper `<id>`.
const String arxivDoiPrefix = '10.48550/arxiv.';

final _doiBody = RegExp(r'^10\.\d{4,9}/\S+$');
final _doiPrefix = RegExp(
  r'^(?:https?://(?:dx\.)?doi\.org/|doi:\s*)',
  caseSensitive: false,
);

/// [text] as a bare, lower-case DOI (`10.1145/1234`): strips `doi:`,
/// `https://doi.org/` and trailing punctuation. Null when it is not a DOI.
String? normalizeDoi(String text) {
  var t = text.trim().replaceFirst(_doiPrefix, '');
  t = t.replaceFirst(RegExp(r'[.,;]+$'), '');
  try {
    t = Uri.decodeComponent(t);
  } on Object {
    // A stray `%`: keep the text as typed.
  }
  t = t.toLowerCase();
  return _doiBody.hasMatch(t) ? t : null;
}

final _newArxiv = RegExp(r'^(\d{4}\.\d{4,5})(?:v\d+)?$');
final _oldArxiv = RegExp(r'^([a-z-]+(?:\.[A-Z]{2})?/\d{7})(?:v\d+)?$');
final _arxivPrefix = RegExp(
  r'^(?:arxiv:\s*|https?://(?:www\.|export\.)?arxiv\.org/(?:abs|pdf)/|'
  r'oai:arxiv\.org:)',
  caseSensitive: false,
);

/// [text] as an arXiv id without version: accepts `2411.01234v2`,
/// `arXiv:2411.01234`, `https://arxiv.org/abs/2411.01234`, the `oai:`
/// form of the feeds, an arXiv DOI and old ids (`cs/0112017`). Null when it
/// is none of these.
String? parseArxivId(String text) {
  var t = text.trim();
  if (t.toLowerCase().startsWith(arxivDoiPrefix)) {
    t = t.substring(arxivDoiPrefix.length);
  } else if (normalizeDoi(t) case final doi?
      when doi.startsWith(arxivDoiPrefix)) {
    t = doi.substring(arxivDoiPrefix.length);
  }
  t = t.replaceFirst(_arxivPrefix, '').replaceFirst(RegExp(r'\.pdf$'), '');
  if (_newArxiv.firstMatch(t) case final m?) return m.group(1);
  if (_oldArxiv.firstMatch(t) case final m?) return m.group(1);
  return null;
}

/// Every id a paper could be logged under, best first: `doi:<doi>` (not
/// for arXiv's own DOIs, which are the arXiv id), `arxiv:<id>`,
/// `zotero:<key>`, `url:<url>`.
Set<String> paperIdsFor({
  String? doi,
  String? arxivId,
  String? zoteroKey,
  String? url,
}) {
  final d = doi == null ? null : normalizeDoi(doi);
  final a =
      (arxivId == null ? null : parseArxivId(arxivId)) ??
      (d != null && d.startsWith(arxivDoiPrefix) ? parseArxivId(d) : null);
  return {
    if (d != null && !d.startsWith(arxivDoiPrefix)) 'doi:$d',
    if (a != null) 'arxiv:$a',
    if (zoteroKey != null && zoteroKey.isNotEmpty) 'zotero:$zoteroKey',
    if (url != null && url.trim().isNotEmpty) 'url:${url.trim()}',
  };
}

/// The id of a paper in the reading queue, from its best identifier (see
/// [paperIdsFor]). Two devices adding the same paper log the same id, so
/// the log folds them into one. Null without any identifier.
String? paperIdFor({
  String? doi,
  String? arxivId,
  String? zoteroKey,
  String? url,
}) => paperIdsFor(
  doi: doi,
  arxivId: arxivId,
  zoteroKey: zoteroKey,
  url: url,
).firstOrNull;

/// What the user typed in "Add a paper", understood.
sealed class PaperQuery {
  const PaperQuery();

  /// A DOI or arXiv id (or a link to one); null for anything else.
  static PaperQuery? parse(String text) {
    final t = text.trim();
    if (t.isEmpty) return null;
    if (parseArxivId(t) case final a?) return ArxivQuery(a);
    if (normalizeDoi(t) case final d?) return DoiQuery(d);
    return null;
  }
}

final class DoiQuery extends PaperQuery {
  const DoiQuery(this.doi);
  final String doi;

  @override
  bool operator ==(Object other) => other is DoiQuery && other.doi == doi;

  @override
  int get hashCode => doi.hashCode;

  @override
  String toString() => 'DOI $doi';
}

final class ArxivQuery extends PaperQuery {
  const ArxivQuery(this.arxivId);
  final String arxivId;

  @override
  bool operator ==(Object other) =>
      other is ArxivQuery && other.arxivId == arxivId;

  @override
  int get hashCode => arxivId.hashCode;

  @override
  String toString() => 'arXiv $arxivId';
}
