/// Looks up a paper typed in by hand: arXiv ids through the arXiv API, DOIs
/// through doi.org content negotiation (CSL JSON).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';
import 'package:xml/xml.dart';

import 'feeds.dart';
import 'http_support.dart';
import 'tex.dart';

/// Base of the arXiv query API.
final Uri arxivApiBase = Uri.parse('https://export.arxiv.org/api/query');

/// Base of the DOI resolver.
final Uri doiBase = Uri.parse('https://doi.org/');

const _atomNs = 'http://www.w3.org/2005/Atom';
const _arxivNs = 'http://arxiv.org/schemas/atom';

/// The paper of the arXiv API response [xml], or null when it has no entry
/// (unknown id). Throws [FormatException] for anything else.
PaperInfo? paperFromArxivApi(String xml) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(xml);
  } on XmlException catch (e) {
    throw FormatException('Not an arXiv reply: ${e.message}');
  }
  final entry = doc.rootElement.childElements
      .where((e) => e.localName == 'entry' && e.namespaceUri == _atomNs)
      .firstOrNull;
  if (entry == null) return null;
  String? text(String name, [String ns = _atomNs]) {
    final e = entry.childElements
        .where((c) => c.localName == name && c.namespaceUri == ns)
        .firstOrNull;
    final t = e?.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t == null || t.isEmpty ? null : t;
  }

  final id = text('id');
  final arxiv = id == null ? null : parseArxivId(id);
  final title = text('title');
  // An unknown id gives an entry titled "Error".
  if (arxiv == null || title == null) return null;
  final published = DateTime.tryParse(text('published') ?? '');
  return PaperInfo(
    title: decodeTex(title),
    authors: [
      for (final a in entry.childElements.where(
        (c) => c.localName == 'author' && c.namespaceUri == _atomNs,
      ))
        if (a.childElements
                .where((c) => c.localName == 'name')
                .firstOrNull
                ?.innerText
                .trim()
            case final n? when n.isNotEmpty)
          decodeTex(n),
    ],
    year: published?.year,
    arxivId: arxiv,
    doi: text('doi', _arxivNs),
    url: 'https://arxiv.org/abs/$arxiv',
    abstract: text('summary'),
    venue: text('journal_ref', _arxivNs) ?? 'arXiv',
  );
}

/// The paper of a CSL JSON record (doi.org content negotiation).
PaperInfo? paperFromCsl(Map<String, Object?> j) {
  String? str(Object? v) => switch (v) {
    final String s when s.trim().isNotEmpty => s.trim(),
    final List<Object?> l when l.isNotEmpty => str(l.first),
    _ => null,
  };
  final title = str(j['title']);
  if (title == null) return null;
  final authors = [
    for (final a in j['author'] is List ? j['author']! as List : [])
      if (a is Map)
        if (str(a['literal']) case final lit?)
          lit
        else if ([str(a['given']), str(a['family'])].nonNulls.join(' ')
            case final n when n.isNotEmpty)
          n,
  ];
  int? year;
  for (final key in [
    'issued',
    'published-print',
    'published-online',
    'created',
  ]) {
    final parts = j[key] is Map ? (j[key]! as Map)['date-parts'] : null;
    if (parts is List && parts.isNotEmpty && parts.first is List) {
      final first = parts.first as List;
      if (first.isNotEmpty && first.first is int) {
        year = first.first as int;
        break;
      }
    }
  }
  final doi = str(j['DOI']);
  final abstract = str(j['abstract']);
  return PaperInfo(
    title: _stripTags(title),
    authors: authors,
    year: year,
    doi: doi,
    arxivId: doi == null ? null : parseArxivId(doi),
    url: doi == null
        ? str(j['URL'])
        : 'https://doi.org/${normalizeDoi(doi) ?? doi}',
    abstract: abstract == null ? null : _stripTags(abstract),
    venue: str(j['container-title']) ?? str(j['publisher']),
  );
}

/// JATS abstracts and some titles carry markup.
String _stripTags(String s) => s
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Looks papers up by DOI or arXiv id.
final class PaperLookup {
  PaperLookup({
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

  /// The paper [query] names, or null when the service does not know it.
  Future<PaperInfo?> lookup(PaperQuery query) => switch (query) {
    ArxivQuery(:final arxivId) => arxiv(arxivId),
    DoiQuery(:final doi) => this.doi(doi),
  };

  /// The arXiv paper [id], or null when arXiv does not know it.
  Future<PaperInfo?> arxiv(String id) async {
    final uri = arxivApiBase.replace(queryParameters: {'id_list': id});
    await _throttle.wait(uri);
    final r = await getOrThrow(client, uri, service: 'arXiv');
    if (r.statusCode == 400) return null;
    if (r.statusCode != 200) {
      throw ResearchException(
        'arXiv answered with an error.',
        statusCode: r.statusCode,
      );
    }
    try {
      return paperFromArxivApi(r.body);
    } on FormatException {
      throw ResearchException('arXiv sent an unexpected reply.');
    }
  }

  /// The paper with [doi], or null when no DOI agency knows it.
  Future<PaperInfo?> doi(String doi) async {
    final uri = doiBase.replace(path: '/$doi');
    final r = await getOrThrow(
      client,
      uri,
      service: 'doi.org',
      headers: const {'Accept': 'application/vnd.citationstyles.csl+json'},
    );
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) {
      throw ResearchException(
        'doi.org answered with an error.',
        statusCode: r.statusCode,
      );
    }
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map<String, Object?>) return paperFromCsl(j);
    } on FormatException {
      // Below.
    }
    throw ResearchException('doi.org sent an unexpected reply for $doi.');
  }
}
