import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';
import 'package:sasa_research/sasa_research.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  group('arXiv RSS', () {
    final items = parseFeed(fixture('arxiv_rss.xml'));

    test('every titled item, with its arXiv id', () {
      expect(items.map((i) => i.info.id), [
        'doi:10.1109/example.2026.0001',
        'arxiv:2611.00002',
        'arxiv:2501.00003',
      ]);
      expect(items.map((i) => i.info.arxivId), [
        '2611.00001',
        '2611.00002',
        '2501.00003',
      ]);
    });

    test('details of a new submission', () {
      final i = items.first;
      expect(
        i.info.title,
        'Slotted Access with Late Acknowledgements: Throughput and Freshness',
      );
      expect(i.info.authors, ['Yiğit İnce', 'Ada Lovelace']);
      expect(i.info.url, 'https://arxiv.org/abs/2611.00001');
      expect(
        i.info.abstract,
        'We study random access over links with a long round-trip time. '
        'Waiting for feedback & retrying costs throughput.',
      );
      expect(i.info.venue, '2026 Example Workshop on Networking');
      expect(i.info.year, 2026);
      expect(i.published, DateTime.utc(2026, 12, 1, 5));
      expect(i.announceType, 'new');
      expect(i.isReplacement, isFalse);
    });

    test('cross-lists and replacements', () {
      expect(items[1].info.title, 'Cross-listed: Learning to Route');
      expect(items[1].announceType, 'cross');
      expect(items[1].info.venue, 'arXiv');
      expect(items[1].info.authors, ['Alan Turing']);
      expect(items[2].isReplacement, isTrue);
    });
  });

  group('Atom', () {
    final items = parseFeed(fixture('journal_atom.xml'));

    test('entries with authors, DOI, plain-text summary', () {
      final a = items.first;
      expect(a.info.title, 'Measuring Everything');
      expect(a.info.authors, ['Barbara Liskov', 'Edsger Dijkstra']);
      expect(a.info.doi, '10.5555/example.42');
      expect(a.info.url, 'https://journal.example.org/articles/42');
      expect(a.info.abstract, 'We measure everything .');
      expect(a.published, DateTime.utc(2026, 11, 30, 10));
      expect(a.info.venue, isNull);
    });

    test('an entry with only a link is kept under its URL', () {
      expect(items[1].info.id, 'url:https://journal.example.org/news/1');
      expect(items[1].published, DateTime.utc(2026, 11, 29, 9));
    });
  });

  test('not a feed', () {
    expect(() => parseFeed('<html><body/></html>'), throwsFormatException);
    expect(() => parseFeed('not xml'), throwsFormatException);
  });

  test('RFC 822 dates', () {
    expect(
      parseRfc822('Tue, 01 Dec 2026 00:00:00 -0500'),
      DateTime.utc(2026, 12, 1, 5),
    );
    expect(
      parseRfc822('1 Dec 26 10:30 GMT'),
      DateTime.utc(2026, 12, 1, 10, 30),
    );
    expect(
      parseRfc822('Tue, 01 Dec 2026 00:00:00 EST'),
      DateTime.utc(2026, 12, 1, 5),
    );
    expect(
      parseRfc822('Tue, 01 Dec 2026 00:00:00 +0130'),
      DateTime.utc(2026, 11, 30, 22, 30),
    );
    expect(parseRfc822('yesterday'), isNull);
    expect(parseRfc822('01 Foo 2026 00:00:00 GMT'), isNull);
  });

  group('FeedClient', () {
    test('spaces requests to one host by 3 s', () async {
      final clock = FakeClock(DateTime.utc(2026, 12, 1, 9));
      final waits = <Duration>[];
      final fake = FakeHttp((_) => xml(fixture('arxiv_rss.xml')));
      final c = FeedClient(
        client: fake.client,
        clock: clock,
        sleep: (d) async => waits.add(d),
      );
      await c.fetch('https://rss.arxiv.org/rss/cs.NI');
      clock.set(DateTime.utc(2026, 12, 1, 9, 0, 1));
      await c.fetch('https://rss.arxiv.org/rss/cs.DC');
      await c.fetch('https://journal.example.org/feed');
      expect(waits, [const Duration(seconds: 2)]);
      expect(fake.seen.first.headers['User-Agent'], researchUserAgent);
    });

    test('errors name the feed', () async {
      final c = FeedClient(
        client: FakeHttp((_) => http.Response('gone', 404)).client,
        clock: FakeClock(DateTime.utc(2026)),
      );
      await expectLater(
        c.fetch('https://rss.arxiv.org/rss/cs.XX'),
        throwsA(
          isA<ResearchException>()
              .having((e) => e.message, 'message', contains('arXiv cs.XX'))
              .having((e) => e.statusCode, 'status', 404),
        ),
      );
      final html = FeedClient(
        client: FakeHttp((_) => xml('<html/>')).client,
        clock: FakeClock(DateTime.utc(2026)),
      );
      await expectLater(
        html.fetch('https://example.org/'),
        throwsA(isA<ResearchException>()),
      );
    });
  });
}
