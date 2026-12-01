import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';
import 'package:sasa_research/sasa_research.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  final web = ZoteroLibrary.web(userId: '12345', apiKey: 'SECRETKEY');
  final waits = <Duration>[];
  Future<void> sleep(Duration d) async => waits.add(d);
  setUp(waits.clear);

  http.Response itemsRoute(http.Request req) {
    if (req.url.queryParameters['start'] == '100') {
      return json(
        fixture('zotero_items_page2.json'),
        headers: {'last-modified-version': '3663'},
      );
    }
    return json(
      fixture('zotero_items_page1.json'),
      headers: {
        'last-modified-version': '3663',
        'total-results': '5',
        'link':
            '<https://api.zotero.org/users/12345/items/top?tag=to-read&limit=100&start=100>; rel="next", '
            '<https://api.zotero.org/users/12345/items/top?tag=to-read&limit=100&start=100>; rel="last", '
            '<https://www.zotero.org/users/12345/items/top>; rel="alternate"',
      },
    );
  }

  group('items by tag', () {
    test('pages through every item, as papers', () async {
      final fake = FakeHttp(itemsRoute);
      final result = await ZoteroClient(
        web,
        client: fake.client,
      ).papers(const ZoteroFilter.tag('to-read'));
      expect(result!.libraryVersion, 3663);
      expect(result.papers.map((p) => p.id), [
        'doi:10.1145/3544216.3544249',
        'arxiv:1706.03762',
        'doi:10.5555/report.7',
      ]);
      expect(fake.seen, hasLength(2));
      final first = fake.seen.first;
      expect(first.uri.path, '/users/12345/items/top');
      expect(first.uri.queryParameters, {'tag': 'to-read', 'limit': '100'});
      expect(first.headers['Zotero-API-Version'], '3');
      expect(first.headers['Zotero-API-Key'], 'SECRETKEY');
      expect(first.uri.queryParameters.containsKey('key'), isFalse);
      expect(fake.seen.last.uri.queryParameters['start'], '100');
    });

    test('a tag starting with "-" is escaped, not negated', () async {
      final fake = FakeHttp((_) => json('[]'));
      await ZoteroClient(
        web,
        client: fake.client,
      ).papers(const ZoteroFilter.tag('-later'));
      expect(fake.seen.single.uri.queryParameters['tag'], r'\-later');
    });

    test('an unchanged library gives null', () async {
      final fake = FakeHttp((_) => http.Response('', 304));
      final result = await ZoteroClient(
        web,
        client: fake.client,
      ).papers(const ZoteroFilter.tag('to-read'), ifModifiedSinceVersion: 3663);
      expect(result, isNull);
      expect(fake.seen.single.headers['If-Modified-Since-Version'], '3663');
    });

    test('a refused key is an auth error that does not show the key', () async {
      final fake = FakeHttp((_) => http.Response('Forbidden', 403));
      await expectLater(
        ZoteroClient(
          web,
          client: fake.client,
        ).papers(const ZoteroFilter.tag('to-read')),
        throwsA(
          isA<ResearchAuthException>().having(
            (e) => e.toString(),
            'text',
            isNot(contains('SECRETKEY')),
          ),
        ),
      );
    });

    test('a short rate limit is waited out once', () async {
      var calls = 0;
      final fake = FakeHttp((req) {
        calls++;
        return calls == 1
            ? http.Response('', 429, headers: {'retry-after': '7'})
            : json('[]');
      });
      final r = await ZoteroClient(
        web,
        client: fake.client,
        sleep: sleep,
      ).papers(const ZoteroFilter.tag('to-read'));
      expect(r!.papers, isEmpty);
      expect(waits, [const Duration(seconds: 7)]);
    });

    test('a long one is an error', () async {
      final fake = FakeHttp(
        (_) => http.Response('', 429, headers: {'retry-after': '600'}),
      );
      await expectLater(
        ZoteroClient(
          web,
          client: fake.client,
          sleep: sleep,
        ).papers(const ZoteroFilter.tag('to-read')),
        throwsA(isA<ResearchException>()),
      );
      expect(waits, isEmpty);
    });
  });

  group('items of a collection', () {
    http.Response route(http.Request req) => switch (req.url.path) {
      '/users/12345/collections' => json('''[
        {"key": "COLL0001", "data": {"key": "COLL0001", "name": "Thesis"}},
        {"key": "COLL0002", "data": {"key": "COLL0002", "name": "To read "}}
      ]'''),
      '/users/12345/collections/COLL0002/items/top' ||
      '/users/12345/collections/ABCD1234/items/top' => json(
        fixture('zotero_items_page2.json'),
      ),
      _ => http.Response('nope', 404),
    };

    test('found by name, case and spaces aside', () async {
      final fake = FakeHttp(route);
      final r = await ZoteroClient(
        web,
        client: fake.client,
      ).papers(const ZoteroFilter.collection('to read'));
      expect(r!.papers.single.title, 'A technical report');
      expect(
        fake.seen.last.uri.path,
        '/users/12345/collections/COLL0002/items/top',
      );
    });

    test('or used as a key', () async {
      final fake = FakeHttp(route);
      final r = await ZoteroClient(
        web,
        client: fake.client,
      ).papers(const ZoteroFilter.collection('ABCD1234'));
      expect(r!.papers, hasLength(1));
    });

    test('an unknown name is an error', () async {
      final fake = FakeHttp(route);
      await expectLater(
        ZoteroClient(
          web,
          client: fake.client,
        ).papers(const ZoteroFilter.collection('Nope')),
        throwsA(
          isA<ResearchException>().having(
            (e) => e.message,
            'message',
            contains('"Nope"'),
          ),
        ),
      );
    });
  });

  group('local API', () {
    test('user 0 on localhost, no key', () async {
      final fake = FakeHttp((_) => json('[]'));
      await ZoteroClient(
        ZoteroLibrary.local(),
        client: fake.client,
      ).papers(const ZoteroFilter.tag('to-read'));
      final seen = fake.seen.single;
      expect(
        seen.uri.toString(),
        startsWith('http://localhost:23119/api/users/0/items/top?'),
      );
      expect(seen.headers.containsKey('Zotero-API-Key'), isFalse);
    });

    test('turned off: says which setting to change', () async {
      final fake = FakeHttp(
        (_) => http.Response('Local API is not enabled', 403),
      );
      await expectLater(
        ZoteroClient(
          ZoteroLibrary.local(),
          client: fake.client,
        ).papers(const ZoteroFilter.tag('to-read')),
        throwsA(
          isA<ResearchAuthException>().having(
            (e) => e.message,
            'message',
            contains('Allow other applications'),
          ),
        ),
      );
    });

    test('not running: says so', () async {
      final fake = FakeHttp(
        (_) => throw http.ClientException('Connection refused'),
      );
      await expectLater(
        ZoteroClient(
          ZoteroLibrary.local(),
          client: fake.client,
        ).papers(const ZoteroFilter.tag('to-read')),
        throwsA(
          isA<ResearchException>().having(
            (e) => e.message,
            'message',
            contains('not running'),
          ),
        ),
      );
    });
  });

  group('key info', () {
    test('user id from /keys/current', () async {
      final fake = FakeHttp(
        (_) => json(
          '{"key": "SECRETKEY", "userID": 12345, "username": "ada", '
          '"access": {"user": {"library": true, "files": true}}}',
        ),
      );
      final info = await ZoteroClient.keyInfo('SECRETKEY', client: fake.client);
      expect(info.userId, '12345');
      expect(info.username, 'ada');
      expect(info.canReadLibrary, isTrue);
      expect(
        fake.seen.single.uri.toString(),
        'https://api.zotero.org/keys/current',
      );
      expect(fake.seen.single.headers['Zotero-API-Key'], 'SECRETKEY');
    });

    test('an unknown key', () async {
      final fake = FakeHttp((_) => http.Response('Forbidden', 403));
      await expectLater(
        ZoteroClient.keyInfo('bad', client: fake.client),
        throwsA(isA<ResearchAuthException>()),
      );
    });
  });

  group('item → paper', () {
    test('a conference paper', () {
      final p = paperFromZotero({
        'key': 'AAAA1111',
        'data': {
          'key': 'AAAA1111',
          'itemType': 'conferencePaper',
          'title': 'T',
          'creators': [
            {'creatorType': 'editor', 'firstName': 'Ed', 'lastName': 'Itor'},
            {
              'creatorType': 'author',
              'firstName': 'Ada',
              'lastName': 'Lovelace',
            },
          ],
          'date': 'March 2021',
          'proceedingsTitle': 'Proc. X',
          'DOI': 'https://doi.org/10.1145/ABC',
          'abstractNote': 'Abs',
        },
      })!;
      expect(p.authors, ['Ada Lovelace']);
      expect(p.year, 2021);
      expect(p.venue, 'Proc. X');
      expect(p.doi, '10.1145/abc');
      expect(p.zoteroKey, 'AAAA1111');
      expect(p.abstract, 'Abs');
    });

    test('identifiers hidden in extra and the URL', () {
      final p = paperFromZotero({
        'data': {
          'key': 'K',
          'itemType': 'report',
          'title': 'R',
          'extra': 'DOI: 10.5555/report.7\narXiv: 2101.00001',
        },
      })!;
      expect(p.doi, '10.5555/report.7');
      expect(p.arxivId, '2101.00001');
      final q = paperFromZotero({
        'data': {
          'key': 'K',
          'itemType': 'webpage',
          'title': 'W',
          'url': 'https://arxiv.org/abs/2101.00002v3',
        },
      })!;
      expect(q.arxivId, '2101.00002');
      expect(q.id, 'arxiv:2101.00002');
    });

    test('creators without author role are all kept', () {
      final p = paperFromZotero({
        'data': {
          'key': 'K',
          'itemType': 'book',
          'title': 'B',
          'creators': [
            {'creatorType': 'editor', 'name': 'Some Editors'},
          ],
        },
      })!;
      expect(p.authors, ['Some Editors']);
    });

    test('notes, attachments and untitled items are skipped', () {
      for (final data in [
        {'itemType': 'note', 'key': 'K'},
        {'itemType': 'attachment', 'key': 'K', 'title': 'PDF'},
        {'itemType': 'journalArticle', 'key': 'K', 'title': '  '},
        <String, Object?>{},
      ]) {
        expect(paperFromZotero({'data': data}), isNull, reason: '$data');
      }
      expect(paperFromZotero({'nodata': 1}), isNull);
    });
  });

  test('nextLink reads rel="next"', () {
    expect(
      nextLink(
        '<https://a/x?start=25>; rel="next", <https://a/x?start=50>; rel="last"',
      ),
      Uri.parse('https://a/x?start=25'),
    );
    expect(nextLink('<https://a/x>; rel="last"'), isNull);
    expect(nextLink(null), isNull);
  });
}
