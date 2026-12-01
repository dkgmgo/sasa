/// RSS 2.0 and Atom feeds, with arXiv's extras, for the triage inbox.
library;

import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';
import 'package:xml/xml.dart';

import 'http_support.dart';
import 'tex.dart';

const _atomNs = 'http://www.w3.org/2005/Atom';
const _arxivNs = 'http://arxiv.org/schemas/atom';
const _dcNs = 'http://purl.org/dc/elements/1.1/';
const _prismNs = 'http://prismstandard.org/namespaces/basic/2.0/';

/// arXiv asks for at most one request every 3 seconds.
const Duration feedHostInterval = Duration(seconds: 3);

/// One item of a feed.
final class FeedItem {
  const FeedItem({required this.info, this.published, this.announceType});

  final PaperInfo info;
  final DateTime? published;

  /// arXiv's `announce_type`: `new`, `cross`, `replace`, `replace-cross`.
  final String? announceType;

  /// A new version of an old arXiv paper: noise in a "what's new" inbox.
  bool get isReplacement => announceType?.startsWith('replace') ?? false;

  @override
  String toString() => 'FeedItem(${info.id ?? info.title})';
}

/// The items of an RSS 2.0 or Atom document. Items without a title, or
/// without any identifier (DOI, arXiv id or link), are skipped. Throws
/// [FormatException] when [xml] is not a feed.
List<FeedItem> parseFeed(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } on XmlException catch (e) {
    throw FormatException('Not a feed: ${e.message}');
  }
  final root = doc.rootElement;
  final List<FeedItem?> items;
  if (root.localName == 'rss') {
    final channel = _child(root, 'channel');
    items = [
      for (final i in channel?.childElements ?? const <XmlElement>[])
        if (i.localName == 'item' && i.namespaceUri == null) _rssItem(i),
    ];
  } else if (root.localName == 'feed' && root.namespaceUri == _atomNs) {
    items = [
      for (final e in root.childElements)
        if (e.localName == 'entry' && e.namespaceUri == _atomNs) _atomEntry(e),
    ];
  } else if (root.localName == 'RDF') {
    // RSS 1.0: items are siblings of the channel.
    items = [
      for (final i in root.childElements)
        if (i.localName == 'item') _rssItem(i, anyNamespace: true),
    ];
  } else {
    throw FormatException('Not an RSS or Atom feed: <${root.localName}>');
  }
  return items.nonNulls.toList();
}

FeedItem? _rssItem(XmlElement i, {bool anyNamespace = false}) {
  String? text(String name) =>
      _text(anyNamespace ? _childAny(i, name) : _child(i, name));
  final link = text('link');
  final guid = text('guid');
  final creators = [for (final c in _children(i, 'creator', _dcNs)) ?_text(c)];
  return _item(
    title: text('title'),
    link: link,
    idHints: [guid, link],
    summary: text('description'),
    authors: creators.length == 1 ? _splitAuthors(creators.single) : creators,
    published:
        _rfc822(text('pubDate')) ?? _iso(_text(_child(i, 'date', _dcNs))),
    doi:
        _text(_child(i, 'DOI', _arxivNs)) ??
        _text(_child(i, 'doi', _prismNs)) ??
        _dcDoi(i),
    journal: _text(_child(i, 'journal_reference', _arxivNs)),
    announceType: _text(_child(i, 'announce_type', _arxivNs)),
  );
}

FeedItem? _atomEntry(XmlElement e) {
  String? text(String name) => _text(_child(e, name, _atomNs));
  final links = _children(e, 'link', _atomNs).toList();
  final alternate =
      links.where((l) {
        final rel = l.getAttribute('rel');
        return rel == null || rel == 'alternate';
      }).firstOrNull ??
      links.firstOrNull;
  final link = alternate?.getAttribute('href');
  final authors = [
    for (final a in _children(e, 'author', _atomNs))
      ?_text(_child(a, 'name', _atomNs)),
  ];
  final dcCreators = [
    for (final c in _children(e, 'creator', _dcNs)) ?_text(c),
  ];
  return _item(
    title: text('title'),
    link: link,
    idHints: [text('id'), link],
    summary: text('summary') ?? text('content'),
    authors: authors.isNotEmpty
        ? authors
        : dcCreators.length == 1
        ? _splitAuthors(dcCreators.single)
        : dcCreators,
    published: _iso(text('published')) ?? _iso(text('updated')),
    doi:
        _text(_child(e, 'DOI', _arxivNs)) ??
        _text(_child(e, 'doi', _arxivNs)) ??
        _text(_child(e, 'doi', _prismNs)) ??
        _dcDoi(e),
    journal:
        _text(_child(e, 'journal_reference', _arxivNs)) ??
        _text(_child(e, 'journal_ref', _arxivNs)),
    announceType: _text(_child(e, 'announce_type', _arxivNs)),
  );
}

final _arxivPreamble = RegExp(
  r'^arXiv:\S+\s+Announce Type:\s*(\S+)\s*(?:Abstract:\s*)?',
  caseSensitive: false,
);

FeedItem? _item({
  required String? title,
  required String? link,
  required List<String?> idHints,
  required String? summary,
  required List<String> authors,
  required DateTime? published,
  required String? doi,
  required String? journal,
  required String? announceType,
}) {
  if (title == null) return null;
  final arxiv = idHints.nonNulls.map(parseArxivId).nonNulls.firstOrNull;
  final normalizedDoi =
      (doi == null ? null : normalizeDoi(doi)) ??
      (link == null ? null : normalizeDoi(link));
  var abstract = summary == null ? null : _plain(summary);
  var type = announceType;
  if (abstract != null) {
    if (_arxivPreamble.firstMatch(abstract) case final m?) {
      type ??= m.group(1);
      abstract = abstract.substring(m.end).trim();
    }
    if (abstract.isEmpty) abstract = null;
  }
  final info = PaperInfo(
    title: decodeTex(_plain(title)),
    authors: [for (final a in authors) decodeTex(_collapse(a))],
    year: published?.year,
    doi: normalizedDoi,
    arxivId: arxiv,
    url: link,
    abstract: abstract,
    venue: journal ?? (arxiv != null ? 'arXiv' : null),
  );
  if (info.id == null) return null;
  return FeedItem(info: info, published: published, announceType: type);
}

XmlElement? _child(XmlElement e, String local, [String? ns]) =>
    _children(e, local, ns).firstOrNull;

XmlElement? _childAny(XmlElement e, String local) =>
    e.childElements.where((c) => c.localName == local).firstOrNull;

Iterable<XmlElement> _children(XmlElement e, String local, [String? ns]) =>
    e.childElements.where((c) => c.localName == local && c.namespaceUri == ns);

String? _text(XmlElement? e) {
  if (e == null) return null;
  final t = e.innerText.trim();
  return t.isEmpty ? null : t;
}

String? _dcDoi(XmlElement e) {
  for (final id in _children(e, 'identifier', _dcNs)) {
    if (_text(id) case final t? when normalizeDoi(t) != null) return t;
  }
  return null;
}

String _collapse(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Feed summaries are often HTML: keep the text.
String _plain(String s) => _collapse(
  s
      .replaceAll(RegExp(r'<[^>]*>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'"),
);

/// arXiv puts every author in one `dc:creator`, comma-separated.
List<String> _splitAuthors(String s) => [
  for (final a in s.split(RegExp(r',\s*|\s+and\s+')))
    if (a.trim().isNotEmpty) a.trim(),
];

DateTime? _iso(String? s) {
  if (s == null) return null;
  final d = DateTime.tryParse(s.trim());
  if (d == null) return null;
  return d.isUtc ? d : null;
}

const _months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

final _rfc822Pattern = RegExp(
  r'^(?:[A-Za-z]{3},\s*)?(\d{1,2})\s+([A-Za-z]{3})\s+(\d{2,4})\s+'
  r'(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{4}|[A-Z]{1,3})?$',
);

/// An RFC 822 date (`Tue, 01 Dec 2026 00:00:00 -0500`) as UTC; null when
/// it is not one.
DateTime? parseRfc822(String? s) => _rfc822(s);

DateTime? _rfc822(String? s) {
  if (s == null) return null;
  final m = _rfc822Pattern.firstMatch(s.trim());
  if (m == null) return null;
  final month = _months[m.group(2)!.toLowerCase()];
  if (month == null) return null;
  var year = int.parse(m.group(3)!);
  if (year < 100) year += year < 50 ? 2000 : 1900;
  final utc = DateTime.utc(
    year,
    month,
    int.parse(m.group(1)!),
    int.parse(m.group(4)!),
    int.parse(m.group(5)!),
    int.parse(m.group(6) ?? '0'),
  );
  final zone = m.group(7) ?? 'GMT';
  final Duration offset;
  if (zone.startsWith('+') || zone.startsWith('-')) {
    final sign = zone.startsWith('-') ? -1 : 1;
    offset = Duration(
      hours: sign * int.parse(zone.substring(1, 3)),
      minutes: sign * int.parse(zone.substring(3, 5)),
    );
  } else {
    offset = switch (zone) {
      'EST' => const Duration(hours: -5),
      'EDT' => const Duration(hours: -4),
      'CST' => const Duration(hours: -6),
      'CDT' => const Duration(hours: -5),
      'MST' => const Duration(hours: -7),
      'MDT' => const Duration(hours: -6),
      'PST' => const Duration(hours: -8),
      'PDT' => const Duration(hours: -7),
      _ => Duration.zero,
    };
  }
  return utc.subtract(offset);
}

/// Fetches feeds, keeping [feedHostInterval] between requests to one host.
final class FeedClient {
  FeedClient({
    required this.client,
    required Clock clock,
    Sleep sleep = realSleep,
  }) : _throttle = HostThrottle(
         interval: feedHostInterval,
         clock: clock,
         sleep: sleep,
       );

  final http.Client client;
  final HostThrottle _throttle;

  /// The items of the feed at [url].
  Future<List<FeedItem>> fetch(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw ResearchException('Not a feed address: $url');
    }
    await _throttle.wait(uri);
    final label = feedLabel(url);
    final r = await getOrThrow(
      client,
      uri,
      service: label,
      headers: const {
        'Accept':
            'application/rss+xml, application/atom+xml, application/xml;q=0.9, '
            '*/*;q=0.5',
      },
    );
    if (r.statusCode != 200) {
      throw ResearchException(
        '$label answered with an error.',
        statusCode: r.statusCode,
      );
    }
    try {
      return parseFeed(r.body);
    } on FormatException {
      throw ResearchException('$label is not an RSS or Atom feed.');
    }
  }
}
