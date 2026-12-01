/// Zotero, read-only: the Web API v3 or the local API of Zotero 7 desktop,
/// which serves the same paths and JSON.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';

import 'http_support.dart';
import 'tex.dart';

/// Base of the Zotero Web API.
final Uri zoteroWebBase = Uri.parse('https://api.zotero.org');

/// Base of the local API of Zotero 7 desktop.
final Uri zoteroLocalBase = Uri.parse('http://localhost:23119/api');

/// Longest wait for a rate limit that a sync sits through; longer waits
/// fail with a message instead.
const Duration zoteroMaxRetryWait = Duration(seconds: 30);

/// Which library to read, and how.
final class ZoteroLibrary {
  /// A library on zotero.org, read with an API key.
  ZoteroLibrary.web({required String userId, required String this.apiKey})
    : base = zoteroWebBase,
      userId = userId.trim(),
      isLocal = false;

  /// The library of the Zotero desktop app running on this machine
  /// (user id 0, no key).
  ZoteroLibrary.local({Uri? base})
    : base = base ?? zoteroLocalBase,
      userId = '0',
      apiKey = null,
      isLocal = true;

  final Uri base;
  final String userId;
  final String? apiKey;
  final bool isLocal;

  String get _service => isLocal ? 'Zotero on this computer' : 'Zotero';

  Uri _url(String path, [Map<String, String>? query]) => base.replace(
    path: '${base.path}/users/$userId$path',
    queryParameters: query,
  );

  @override
  String toString() =>
      'ZoteroLibrary(${isLocal ? 'local' : 'web'}, user $userId)';
}

/// What `GET /keys/current` says about an API key.
final class ZoteroKeyInfo {
  const ZoteroKeyInfo({
    required this.userId,
    required this.username,
    required this.canReadLibrary,
  });

  final String userId;
  final String username;
  final bool canReadLibrary;
}

/// A collection: its key and name.
final class ZoteroCollection {
  const ZoteroCollection({required this.key, required this.name});

  final String key;
  final String name;

  @override
  String toString() => 'ZoteroCollection($key, $name)';
}

/// The papers a filter selects, and the library version they were read at.
final class ZoteroPapers {
  ZoteroPapers(List<PaperInfo> papers, {this.libraryVersion})
    : papers = List.unmodifiable(papers);

  final List<PaperInfo> papers;

  /// `Last-Modified-Version`: pass it back to skip an unchanged library.
  final int? libraryVersion;
}

final _collectionKey = RegExp(r'^[A-Z0-9]{8}$');

/// Reads one Zotero library.
final class ZoteroClient {
  ZoteroClient(this.library, {required this.client, this.sleep = realSleep});

  final ZoteroLibrary library;
  final http.Client client;
  final Sleep sleep;

  /// Looks up [apiKey] on zotero.org: whose it is and whether it may read
  /// the personal library.
  static Future<ZoteroKeyInfo> keyInfo(
    String apiKey, {
    required http.Client client,
  }) async {
    final r = await getOrThrow(
      client,
      zoteroWebBase.replace(path: '/keys/current'),
      service: 'Zotero',
      headers: _headers(apiKey),
    );
    if (r.statusCode == 403 || r.statusCode == 404) {
      throw ResearchAuthException(
        'Zotero does not know this API key.',
        statusCode: r.statusCode,
      );
    }
    _check(r, 'Zotero');
    final j = _decodeObject(r.body, 'Zotero');
    final id = j['userID'];
    if (id is! int && id is! String) {
      throw ResearchException('Zotero sent no user id for this key.');
    }
    final access = j['access'];
    final user = access is Map ? access['user'] : null;
    return ZoteroKeyInfo(
      userId: '$id',
      username: j['username'] is String ? j['username']! as String : '',
      canReadLibrary: user is Map && user['library'] == true,
    );
  }

  /// Every collection of the library.
  Future<List<ZoteroCollection>> collections() async {
    final out = <ZoteroCollection>[];
    await for (final page in _pages(
      library._url('/collections', {'limit': '100'}),
    )) {
      for (final e in page.items) {
        final data = e['data'];
        if (data is! Map) continue;
        final key = data['key'];
        final name = data['name'];
        if (key is String && name is String) {
          out.add(ZoteroCollection(key: key, name: name));
        }
      }
    }
    return out;
  }

  /// The papers [filter] selects: top-level items (no notes or
  /// attachments) with the tag, or in the collection (matched by name,
  /// else used as a key).
  ///
  /// With [ifModifiedSinceVersion], returns null when the library has not
  /// changed since that version.
  Future<ZoteroPapers?> papers(
    ZoteroFilter filter, {
    int? ifModifiedSinceVersion,
  }) async {
    final Uri first;
    if (filter.tag case final tag?) {
      first = library._url('/items/top', {
        'tag': _escapeTag(tag),
        'limit': '100',
      });
    } else {
      final key = await _collectionKeyFor(filter.collection!);
      first = library._url('/collections/$key/items/top', {'limit': '100'});
    }
    final out = <PaperInfo>[];
    int? version;
    await for (final page in _pages(
      first,
      ifModifiedSinceVersion: ifModifiedSinceVersion,
    )) {
      if (page.notModified) return null;
      version ??= page.version;
      for (final e in page.items) {
        if (paperFromZotero(e) case final p?) out.add(p);
      }
    }
    return ZoteroPapers(out, libraryVersion: version);
  }

  Future<String> _collectionKeyFor(String nameOrKey) async {
    final all = await collections();
    final wanted = nameOrKey.trim().toLowerCase();
    for (final c in all) {
      if (c.name.trim().toLowerCase() == wanted) return c.key;
    }
    for (final c in all) {
      if (c.key == nameOrKey.trim()) return c.key;
    }
    if (_collectionKey.hasMatch(nameOrKey.trim())) return nameOrKey.trim();
    throw ResearchException('Zotero has no collection "$nameOrKey".');
  }

  Stream<_Page> _pages(Uri first, {int? ifModifiedSinceVersion}) async* {
    Uri? next = first;
    var firstPage = true;
    while (next != null) {
      final r = await _get(
        next,
        ifModifiedSinceVersion: firstPage ? ifModifiedSinceVersion : null,
      );
      if (r.statusCode == 304) {
        yield const _Page([], notModified: true);
        return;
      }
      _checkZotero(r);
      final body = jsonDecode(r.body);
      if (body is! List) {
        throw ResearchException(
          '${library._service} sent an unexpected reply.',
        );
      }
      yield _Page([
        for (final e in body)
          if (e is Map<String, Object?>) e,
      ], version: int.tryParse(r.headers['last-modified-version'] ?? ''));
      next = nextLink(r.headers['link']);
      firstPage = false;
    }
  }

  Future<http.Response> _get(Uri uri, {int? ifModifiedSinceVersion}) async {
    final headers = {
      ..._headers(library.apiKey),
      if (ifModifiedSinceVersion != null)
        'If-Modified-Since-Version': '$ifModifiedSinceVersion',
    };
    var r = await _getOnce(uri, headers);
    if (r.statusCode == 429 || r.statusCode == 503) {
      final wait =
          secondsHeader(r, 'Retry-After') ?? const Duration(seconds: 5);
      if (wait > zoteroMaxRetryWait) {
        throw ResearchException(
          'Zotero asks to wait ${wait.inMinutes + 1} min before syncing again.',
          statusCode: r.statusCode,
        );
      }
      await sleep(wait);
      r = await _getOnce(uri, headers);
    }
    return r;
  }

  Future<http.Response> _getOnce(Uri uri, Map<String, String> headers) async {
    try {
      return await getOrThrow(
        client,
        uri,
        service: library._service,
        headers: headers,
      );
    } on ResearchException catch (e) {
      if (!library.isLocal) rethrow;
      throw ResearchException(
        'Zotero is not running on this computer, or its local API is off '
        '(${e.message}).',
      );
    }
  }

  void _checkZotero(http.Response r) {
    if (r.statusCode == 403 || r.statusCode == 401) {
      throw ResearchAuthException(
        library.isLocal
            ? 'Zotero refused: turn on "Allow other applications on this '
                  'computer to communicate with Zotero" in its Advanced '
                  'settings.'
            : 'Zotero refused the API key: check that it can read your '
                  'library.',
        statusCode: r.statusCode,
      );
    }
    if (r.statusCode == 404) {
      throw ResearchException(
        'Zotero has no such library or collection.',
        statusCode: 404,
      );
    }
    _check(r, library._service);
  }

  static Map<String, String> _headers(String? apiKey) => {
    'Zotero-API-Version': '3',
    'Accept': 'application/json',
    'Zotero-API-Key': ?apiKey,
  };
}

final class _Page {
  const _Page(this.items, {this.version, this.notModified = false});
  final List<Map<String, Object?>> items;
  final int? version;
  final bool notModified;
}

void _check(http.Response r, String service) {
  if (r.statusCode < 200 || r.statusCode >= 300) {
    throw ResearchException(
      '$service answered with an error.',
      statusCode: r.statusCode,
    );
  }
}

Map<String, Object?> _decodeObject(String body, String service) {
  try {
    final j = jsonDecode(body);
    if (j is Map<String, Object?>) return j;
  } on FormatException {
    // Below.
  }
  throw ResearchException('$service sent an unexpected reply.');
}

/// A leading `-` means "not" in Zotero's tag filter: escape a literal one.
String _escapeTag(String tag) => tag.startsWith('-') ? '\\$tag' : tag;

final _linkPart = RegExp(r'<([^>]*)>\s*;\s*rel="?([^";]+)"?');

/// The `rel="next"` URL of a `Link` header, if any.
Uri? nextLink(String? header) {
  if (header == null) return null;
  for (final m in _linkPart.allMatches(header)) {
    if (m.group(2)!.split(' ').contains('next')) {
      return Uri.tryParse(m.group(1)!);
    }
  }
  return null;
}

const _skippedTypes = {'attachment', 'note', 'annotation'};

/// Item types whose title is enough to read: everything but notes and
/// attachments.
bool _isPaper(String? type) => type != null && !_skippedTypes.contains(type);

final _year = RegExp(r'\b(\d{4})\b');
final _extraDoi = RegExp(
  r'^\s*DOI:\s*(\S+)',
  caseSensitive: false,
  multiLine: true,
);
final _extraArxiv = RegExp(
  r'^\s*arXiv(?:\s*ID)?:\s*(\S+)',
  caseSensitive: false,
  multiLine: true,
);

/// A Zotero item (`{key, data: {…}}` as the API returns it) as a paper;
/// null for notes, attachments and items without a title.
PaperInfo? paperFromZotero(Map<String, Object?> item) {
  final raw = item['data'];
  if (raw is! Map) return null;
  final data = raw.cast<String, Object?>();
  String? str(String key) {
    final v = data[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  if (!_isPaper(str('itemType'))) return null;
  final title = str('title');
  if (title == null) return null;

  final creators = [
    for (final c in data['creators'] is List ? data['creators']! as List : [])
      if (c is Map) c.cast<String, Object?>(),
  ];
  final authors = creators.where((c) => c['creatorType'] == 'author').toList();
  final names = [
    for (final c in authors.isEmpty ? creators : authors) ?_creatorName(c),
  ];

  final extra = str('extra') ?? '';
  final url = str('url');
  final doi =
      _validDoi(str('DOI')) ?? _validDoi(_extraDoi.firstMatch(extra)?.group(1));
  final arxiv = [
    str('archiveID'),
    _extraArxiv.firstMatch(extra)?.group(1),
    url,
    doi,
  ].map((s) => s == null ? null : parseArxivId(s)).nonNulls.firstOrNull;
  final yearText = str('date');
  return PaperInfo(
    title: decodeTex(title),
    authors: names,
    year: yearText == null
        ? null
        : int.tryParse(_year.firstMatch(yearText)?.group(1) ?? ''),
    doi: doi,
    arxivId: arxiv,
    url: url,
    abstract: str('abstractNote'),
    venue:
        str('publicationTitle') ??
        str('proceedingsTitle') ??
        str('conferenceName') ??
        str('bookTitle') ??
        str('repository'),
    zoteroKey:
        str('key') ?? (item['key'] is String ? item['key']! as String : null),
  );
}

String? _validDoi(String? s) => s == null ? null : normalizeDoi(s);

String? _creatorName(Map<String, Object?> c) {
  final name = c['name'];
  if (name is String && name.trim().isNotEmpty) return decodeTex(name.trim());
  final parts = [
    c['firstName'],
    c['lastName'],
  ].whereType<String>().map((s) => s.trim()).where((s) => s.isNotEmpty);
  return parts.isEmpty ? null : decodeTex(parts.join(' '));
}
