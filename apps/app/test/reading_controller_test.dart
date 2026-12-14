import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sasa/src/data_controller.dart';
import 'package:sasa/src/device_settings.dart';
import 'package:sasa/src/reading/reading_cache.dart';
import 'package:sasa/src/reading/reading_controller.dart';
import 'package:sasa/src/secret_store.dart';
import 'package:sasa_core/sasa_core.dart';

import 'fakes.dart';

const _rss = '''<?xml version="1.0"?>
<rss xmlns:arxiv="http://arxiv.org/schemas/atom" xmlns:dc="http://purl.org/dc/elements/1.1/" version="2.0">
<channel><title>cs.NI</title>
<item>
  <title>New Paper</title>
  <link>https://arxiv.org/abs/2611.00001</link>
  <description>arXiv:2611.00001v1 Announce Type: new
Abstract: Something new.</description>
  <guid isPermaLink="false">oai:arXiv.org:2611.00001v1</guid>
  <pubDate>Tue, 01 Dec 2026 00:00:00 -0500</pubDate>
  <arxiv:announce_type>new</arxiv:announce_type>
  <dc:creator>Ada Lovelace</dc:creator>
</item>
<item>
  <title>Old Paper v3</title>
  <link>https://arxiv.org/abs/2501.00002</link>
  <guid isPermaLink="false">oai:arXiv.org:2501.00002v3</guid>
  <arxiv:announce_type>replace</arxiv:announce_type>
</item>
</channel></rss>''';

String _zoteroItems(List<(String, String)> items) => jsonEncode([
  for (final (key, doi) in items)
    {
      'key': key,
      'data': {
        'key': key,
        'itemType': 'journalArticle',
        'title': 'Zotero $key',
        'DOI': doi,
      },
    },
]);

void main() {
  late FakeClock clock;
  late MemoryFolderAccess access;
  late MemorySecretStore secrets;
  late MemoryDeviceSettings settings;
  late MemoryReadingCacheStore cache;
  late List<http.Request> requests;
  late http.Response Function(http.Request) server;

  setUp(() {
    clock = FakeClock(DateTime.utc(2026, 12, 1, 9));
    access = MemoryFolderAccess();
    secrets = MemorySecretStore();
    settings = MemoryDeviceSettings(syncFolder: syncA, deviceId: 'linux-a');
    cache = MemoryReadingCacheStore();
    requests = [];
    server = (_) => http.Response('not found', 404);
  });

  Future<(DataController, ReadingController)> open({bool linux = false}) async {
    final data = DataController(
      settings: settings,
      access: access,
      clock: clock,
    );
    expect(await data.openSaved(), isTrue);
    final c = ReadingController(
      data: data,
      secrets: secrets,
      settings: settings,
      clock: clock,
      cache: cache,
      localZoteroAvailable: linux,
      httpClient: () => MockClient((req) async {
        requests.add(req);
        return server(req);
      }),
      sleep: (_) async {},
    );
    return (data, c);
  }

  group('feeds', () {
    test('new items reach the inbox; replacements do not', () async {
      final (_, c) = await open();
      server = (_) => http.Response(_rss, 200);
      expect(await c.addFeed('cs.NI'), isNull);
      await c.fetchFeeds();
      expect(requests.single.url.toString(), 'https://rss.arxiv.org/rss/cs.NI');
      expect(c.inbox.map((i) => i.id), ['arxiv:2611.00001']);
      expect(c.inbox.single.info.authors, ['Ada Lovelace']);
      expect(cache.cache.inbox, hasLength(1));
      expect(c.feedError, isNull);
    });

    test('accept moves an item to the queue; dismiss hides it', () async {
      final (data, c) = await open();
      server = (_) => http.Response(_rss, 200);
      await c.addFeed('cs.NI');
      await c.fetchFeeds();
      expect(await c.accept(c.inbox.single), isNull);
      expect(c.inbox, isEmpty);
      expect(c.queue.single.paperId, 'arxiv:2611.00001');
      expect(c.queue.single.source, paperSourceFeed);

      clock.advance(const Duration(minutes: 1));
      expect(await c.remove(c.queue.single), isNull);
      expect(c.queue, isEmpty);
      expect(data.snapshot!.state.dismissedPapers, {'arxiv:2611.00001'});
      // Fetched again: still gone.
      clock.advance(const Duration(days: 1));
      await c.refresh(force: true);
      expect(c.inbox, isEmpty);
    });

    test('a failing feed is reported, others still load', () async {
      final (_, c) = await open();
      server = (req) => req.url.host == 'rss.arxiv.org'
          ? http.Response(_rss, 200)
          : http.Response('gone', 410);
      await c.addFeed('https://broken.example.org/feed');
      await c.addFeed('cs.NI');
      await c.refresh(force: true);
      expect(c.inbox, hasLength(1));
      expect(c.feedError, contains('broken.example.org'));
    });

    test('feeds are not fetched again within 6 h unless forced', () async {
      final (_, c) = await open();
      server = (_) => http.Response(_rss, 200);
      await c.addFeed('cs.NI');
      await c.fetchFeeds();
      requests.clear();
      clock.advance(const Duration(hours: 1));
      await c.refresh();
      expect(requests, isEmpty);
      clock.advance(const Duration(hours: 6));
      await c.refresh();
      expect(requests, hasLength(1));
    });

    test('an unknown feed entry is refused', () async {
      final (_, c) = await open();
      expect(await c.addFeed('not a feed'), contains('arXiv category'));
    });
  });

  group('Zotero', () {
    test(
      'connect checks the key, keeps it here and the user id shared',
      () async {
        final (data, c) = await open();
        server = (req) => req.url.path == '/keys/current'
            ? http.Response(
                '{"userID": 42, "username": "ada", '
                '"access": {"user": {"library": true}}}',
                200,
              )
            : http.Response('[]', 200);
        expect(await c.connectZotero(' KEY '), isNull);
        expect(secrets.zotero, 'KEY');
        expect(data.config!.reading.zoteroUserId, '42');
        expect(c.zoteroMode, ZoteroMode.web);
        // The key is never written to the synced folder.
        for (final file in access.folder(syncA.ref).files.values) {
          expect(file, isNot(contains('KEY')));
        }
      },
    );

    test('a key that cannot read the library is refused', () async {
      final (_, c) = await open();
      server = (_) => http.Response(
        '{"userID": 42, "access": {"user": {"library": false}}}',
        200,
      );
      expect(await c.connectZotero('KEY'), contains('cannot read'));
      expect(secrets.zotero, isNull);
    });

    test(
      'sync adds tagged items once, then skips an unchanged library',
      () async {
        secrets.zotero = 'KEY';
        final (data, c) = await open();
        await data.updateConfig(
          ConfigEdits.updateReading((r) => r.copyWith(zoteroUserId: '42')),
        );
        server = (req) {
          if (req.headers['If-Modified-Since-Version'] == '7') {
            return http.Response('', 304);
          }
          return http.Response(
            _zoteroItems([
              ('AAAA1111', '10.1145/a'),
              ('BBBB2222', '10.1145/b'),
            ]),
            200,
            headers: {'last-modified-version': '7'},
          );
        };
        await c.refresh(force: true);
        expect(requests.first.url.path, '/users/42/items/top');
        expect(requests.first.url.queryParameters['tag'], 'to-read');
        expect(c.queue.map((p) => p.paperId), [
          'doi:10.1145/a',
          'doi:10.1145/b',
        ]);
        expect(c.queue.first.source, paperSourceZotero);
        expect(cache.cache.zoteroVersion, 7);

        requests.clear();
        clock.advance(const Duration(hours: 2));
        await c.refresh();
        expect(requests.single.headers['If-Modified-Since-Version'], '7');
        expect(c.queue, hasLength(2));
        expect(data.snapshot!.state.eventCount, 2);
      },
    );

    test('the local API is used on Linux when chosen', () async {
      final (_, c) = await open(linux: true);
      await c.useLocalZotero(true);
      expect(c.zoteroMode, ZoteroMode.local);
      server = (_) =>
          http.Response(_zoteroItems([('CCCC3333', '10.1145/c')]), 200);
      await c.refresh(force: true);
      expect(
        requests.single.url.toString(),
        startsWith('http://localhost:23119/api/users/0/'),
      );
      expect(c.queue.single.paperId, 'doi:10.1145/c');
    });

    test('a Zotero error is kept for the user, feeds still run', () async {
      secrets.zotero = 'KEY';
      final (data, c) = await open();
      await data.updateConfig(
        ConfigEdits.updateReading((r) => r.copyWith(zoteroUserId: '42')),
      );
      server = (_) => http.Response('Forbidden', 403);
      await c.refresh(force: true);
      expect(c.zoteroError, contains('API key'));
    });
  });

  group('queue', () {
    test('status and note changes are logged', () async {
      final (data, c) = await open();
      await c.add(PaperInfo(title: 'Typed in'));
      final p = c.queue.single;
      expect(p.paperId, startsWith('manual:'));
      clock.advance(const Duration(minutes: 1));
      await c.setStatus(p, PaperStatus.read);
      clock.advance(const Duration(minutes: 1));
      await c.setNote(c.read.single, '  cite in ch. 2 ');
      expect(c.read.single.note, 'cite in ch. 2');
      expect(c.queue, isEmpty);
      expect(data.snapshot!.state.papers, hasLength(1));
    });

    test('adding a paper already queued says so', () async {
      final (_, c) = await open();
      expect(await c.add(PaperInfo(title: 'A', doi: '10.1145/x')), isNull);
      expect(
        await c.add(
          PaperInfo(title: 'A again', doi: 'https://doi.org/10.1145/X'),
        ),
        contains('already in your queue'),
      );
    });

    test('lookup by arXiv id', () async {
      final (_, c) = await open();
      server = (_) => http.Response('''<?xml version="1.0"?>
<feed xmlns="http://www.w3.org/2005/Atom"><entry>
<id>http://arxiv.org/abs/1706.03762v7</id><title>Attention Is All You Need</title>
<published>2017-06-12T17:57:34Z</published><author><name>A V</name></author>
</entry></feed>''', 200);
      final info = await c.lookup('arXiv:1706.03762');
      expect(info!.title, 'Attention Is All You Need');
      expect(requests.single.url.host, 'export.arxiv.org');
      expect(await c.lookup('just a title'), isNull);
    });
  });

  group('triage time', () {
    String itemOf(int i) =>
        '<item><title>P$i</title>'
        '<link>https://arxiv.org/abs/2611.0000$i</link>'
        '<guid isPermaLink="false">oai:arXiv.org:2611.0000${i}v1</guid>'
        '<arxiv:announce_type>new</arxiv:announce_type></item>';

    String rssOf(int n) =>
        '<?xml version="1.0"?><rss xmlns:arxiv="http://arxiv.org/schemas/atom" '
        'version="2.0"><channel><title>cs.NI</title>'
        '${[for (var i = 1; i <= n; i++) itemOf(i)].join()}'
        '</channel></rss>';

    Future<(DataController, ReadingController)> withInbox(int n) async {
      final (data, c) = await open();
      server = (_) => http.Response(rssOf(n), 200);
      await c.addFeed('cs.NI');
      await c.fetchFeeds();
      expect(c.inbox, hasLength(n));
      return (data, c);
    }

    List<FocusSession> sessions(DataController d) => d.snapshot!.state.sessions;

    test('accepts and dismisses log one news session when leaving', () async {
      final (data, c) = await withInbox(3);
      final start = clock.now();
      await c.accept(c.inbox.first);
      clock.advance(const Duration(minutes: 2));
      await c.dismiss(c.inbox.first);
      clock.advance(const Duration(minutes: 3));
      await c.dismiss(c.inbox.first);
      expect(sessions(data), isEmpty);

      clock.advance(const Duration(minutes: 10));
      await c.endTriage();
      final s = sessions(data).single;
      expect(s.categoryId, 'news');
      expect(s.activityId, triageActivityId);
      expect(s.start, start);
      expect(s.end, start.add(const Duration(minutes: 5, seconds: 30)));

      // Nothing left open: leaving again logs nothing.
      await c.endTriage();
      expect(sessions(data), hasLength(1));
    });

    test('a long pause closes the session at the next decision', () async {
      final (data, c) = await withInbox(3);
      await c.dismiss(c.inbox.first);
      clock.advance(const Duration(minutes: 2));
      await c.dismiss(c.inbox.first);
      clock.advance(const Duration(minutes: 20));
      await c.dismiss(c.inbox.first);
      expect(
        sessions(data).single.duration,
        const Duration(minutes: 2, seconds: 30),
      );
      // The last decision alone is too short to log.
      await c.endTriage();
      expect(sessions(data), hasLength(1));
    });

    test('removing a queued paper is not triage', () async {
      final (data, c) = await withInbox(1);
      await c.accept(c.inbox.single);
      clock.advance(const Duration(minutes: 2));
      await c.remove(c.queue.single);
      clock.advance(const Duration(minutes: 2));
      await c.endTriage();
      // Only the accept counted: too short to log.
      expect(sessions(data), isEmpty);
    });
  });

  test('the cache survives a JSON round trip, dropping bad entries', () {
    final c = ReadingCache(
      inbox: [
        InboxPaper(
          info: PaperInfo(title: 'T', arxivId: '2611.00001'),
          feed: 'https://rss.arxiv.org/rss/cs.NI',
          firstSeen: DateTime.utc(2026, 12, 1),
        ),
      ],
      zoteroVersion: 7,
      zoteroSyncedAt: DateTime.utc(2026, 12, 1, 9),
      feedsFetchedAt: DateTime.utc(2026, 12, 1, 8),
    );
    final back = ReadingCache.fromJson(
      jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>,
    );
    expect(back.inbox, c.inbox);
    expect(back.zoteroVersion, 7);
    expect(back.zoteroSyncedAt, c.zoteroSyncedAt);
    expect(back.feedsFetchedAt, c.feedsFetchedAt);
    final broken = ReadingCache.fromJson({
      'inbox': [
        {'nope': 1},
        c.inbox.single.toJson(),
      ],
    });
    expect(broken.inbox, hasLength(1));
  });
}
