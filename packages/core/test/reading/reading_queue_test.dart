import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

import '../helpers.dart';

var _seq = 0;

LogEvent ev(DateTime ts, EventPayload p, {String device = 'linux-1'}) =>
    LogEvent(
      id: 'r${_seq++}',
      ts: ts,
      device: device,
      type: p.type,
      v: eventSchemaVersion,
      data: p.toJson(),
    );

PaperAdded added(String id, {String? doi, String? arxivId, String? key}) =>
    PaperAdded(
      paperId: id,
      title: 'Paper $id',
      source: paperSourceManual,
      doi: doi,
      arxivId: arxivId,
      zoteroKey: key,
    );

PaperStatusChanged status(String id, PaperStatus s) =>
    PaperStatusChanged(paperId: id, status: s);

void main() {
  final t0 = z(2026, 12, 1, 9);
  DateTime at(int h) => t0.add(Duration(hours: h));

  group('queue order', () {
    final state = AppState.fold([
      ev(at(0), added('a')),
      ev(at(1), added('b')),
      ev(at(2), added('c')),
      ev(at(3), added('d')),
      ev(at(4), status('c', PaperStatus.reading)),
      ev(at(5), status('d', PaperStatus.reading)),
      ev(at(6), status('a', PaperStatus.read)),
      ev(at(7), added('e')),
      ev(at(8), status('e', PaperStatus.read)),
    ]);

    test('being read (latest started first), then to read (oldest first)', () {
      expect(readingQueue(state).map((p) => p.paperId), ['d', 'c', 'b']);
      expect(nextPaper(state)?.paperId, 'd');
    });

    test('read papers, latest first', () {
      expect(papersRead(state).map((p) => p.paperId), ['e', 'a']);
    });

    test('an empty queue has no next paper', () {
      expect(nextPaper(AppState.empty), isNull);
    });
  });

  group('matching', () {
    final state = AppState.fold([
      ev(
        at(0),
        added('doi:10.1145/x', doi: '10.1145/x', arxivId: '2411.00001'),
      ),
      ev(at(1), added('zotero:K', key: 'K')),
      ev(at(2), const PaperDismissed(paperId: 'arxiv:2411.09999')),
    ]);

    test('finds a paper by any identifier', () {
      expect(
        findPaper(
          state,
          PaperInfo(title: 'x', arxivId: '2411.00001v2'),
        )?.paperId,
        'doi:10.1145/x',
      );
      expect(
        findPaper(state, PaperInfo(title: 'x', doi: 'DOI:10.1145/X'))?.paperId,
        'doi:10.1145/x',
      );
      expect(
        findPaper(
          state,
          PaperInfo(title: 'x', zoteroKey: 'K', doi: '10.1/no'),
        )?.paperId,
        'zotero:K',
      );
      expect(findPaper(state, PaperInfo(title: 'x', doi: '10.9999/y')), isNull);
    });

    test('known: in the queue or dismissed', () {
      expect(
        isKnownPaper(state, PaperInfo(title: 'x', zoteroKey: 'K')),
        isTrue,
      );
      expect(
        isKnownPaper(state, PaperInfo(title: 'x', arxivId: '2411.09999')),
        isTrue,
      );
      expect(
        isKnownPaper(state, PaperInfo(title: 'x', arxivId: '2411.08888')),
        isFalse,
      );
    });
  });

  group('Zotero additions', () {
    test('adds new items once, under their best id, skipping known ones', () {
      final state = AppState.fold([
        ev(at(0), added('arxiv:2411.00001', arxivId: '2411.00001')),
        ev(at(1), const PaperDismissed(paperId: 'doi:10.1145/gone')),
      ]);
      final items = [
        PaperInfo(
          title: 'Preprint',
          doi: '10.48550/arXiv.2411.00001',
          zoteroKey: 'A',
        ),
        PaperInfo(title: 'Gone', doi: '10.1145/gone', zoteroKey: 'B'),
        PaperInfo(title: 'New', doi: '10.1145/new', zoteroKey: 'C'),
        PaperInfo(title: 'New again', doi: '10.1145/NEW', zoteroKey: 'D'),
        PaperInfo(title: 'Bare', zoteroKey: 'E'),
      ];
      final adds = zoteroAdditions(state, items);
      expect(adds.map((a) => a.paperId), ['doi:10.1145/new', 'zotero:E']);
      expect(adds.every((a) => a.source == paperSourceZotero), isTrue);
      expect(adds.first.zoteroKey, 'C');
    });

    test('nothing to add from an empty list', () {
      expect(zoteroAdditions(AppState.empty, const []), isEmpty);
    });
  });

  group('starting to read', () {
    final state = AppState.fold([
      ev(at(0), added('a')),
      ev(at(1), added('b')),
      ev(at(2), status('b', PaperStatus.reading)),
    ]);

    Activity activity(String? paperId) => Activity(
      id: 'nudge:read-paper',
      title: 'Read',
      categoryId: 'reading',
      durationMin: 45,
      energy: Energy.medium,
      source: ActivitySource.nudge,
      paperId: paperId,
    );

    test('a session on a to-read paper marks it as being read', () {
      expect(
        readingStartedBy(activity('a'), state),
        const PaperStatusChanged(paperId: 'a', status: PaperStatus.reading),
      );
    });

    test('nothing for a paper already being read, unknown, or none', () {
      expect(readingStartedBy(activity('b'), state), isNull);
      expect(readingStartedBy(activity('ghost'), state), isNull);
      expect(readingStartedBy(activity(null), state), isNull);
    });
  });

  test('shortTitle cuts on a word and adds an ellipsis', () {
    expect(shortTitle('Short'), 'Short');
    expect(
      shortTitle(
        'Random Access with Delayed Feedback: Stability, Delay, and Age of Information',
      ),
      'Random Access with Delayed Feedback: Stability, Delay, and…',
    );
    expect(shortTitle('x' * 80, max: 10), '${'x' * 9}…');
  });

  group('triage inbox', () {
    InboxPaper item(
      String arxiv, {
      required DateTime seen,
      DateTime? published,
      String feed = 'https://rss.arxiv.org/rss/cs.NI',
    }) => InboxPaper(
      info: PaperInfo(title: 'T $arxiv', arxivId: arxiv),
      feed: feed,
      firstSeen: seen,
      published: published,
    );

    test('needs an identifier', () {
      expect(
        () => InboxPaper(
          info: PaperInfo(title: 'no id'),
          feed: 'f',
          firstSeen: t0,
        ),
        throwsArgumentError,
      );
    });

    test('JSON round trip', () {
      final i = InboxPaper(
        info: PaperInfo(
          title: 'T',
          arxivId: '2411.00001',
          authors: const ['A'],
        ),
        feed: 'f',
        firstSeen: t0,
        published: t0.subtract(const Duration(hours: 5)),
      );
      expect(InboxPaper.fromJson(i.toJson()), i);
      expect(
        InboxPaper.fromJson(item('2411.00002', seen: t0).toJson()).published,
        isNull,
      );
    });

    test('merge keeps the first sighting and drops old items', () {
      final now = z(2026, 12, 20);
      final cached = [
        item('2411.00001', seen: z(2026, 12, 1)),
        item('2411.00002', seen: z(2026, 12, 10)),
      ];
      final fetched = [
        item('2411.00002', seen: now),
        item('2411.00003', seen: now),
      ];
      final merged = mergeInbox(cached, fetched, now: now);
      expect(merged.map((i) => i.id), ['arxiv:2411.00002', 'arxiv:2411.00003']);
      expect(merged.first.firstSeen, z(2026, 12, 10));
    });

    test('lists unknown papers, newest first', () {
      final state = AppState.fold([
        ev(at(0), added('arxiv:2411.00001', arxivId: '2411.00001')),
        ev(at(1), const PaperDismissed(paperId: 'arxiv:2411.00002')),
      ]);
      final cache = [
        item('2411.00001', seen: t0, published: z(2026, 12, 1)),
        item('2411.00002', seen: t0, published: z(2026, 12, 1)),
        item('2411.00003', seen: t0, published: z(2026, 11, 30)),
        item('2411.00004', seen: t0, published: z(2026, 12, 1)),
        item('2411.00005', seen: t0.add(const Duration(hours: 1))),
      ];
      expect(triageInbox(cache, state).map((i) => i.id), [
        'arxiv:2411.00005',
        'arxiv:2411.00004',
        'arxiv:2411.00003',
      ]);
    });

    test('accepting logs the paper from the feed', () {
      final a = acceptInboxPaper(item('2411.00001', seen: t0));
      expect(a.paperId, 'arxiv:2411.00001');
      expect(a.source, paperSourceFeed);
      expect(a.title, 'T 2411.00001');
    });
  });
}
