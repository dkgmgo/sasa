import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sasa/src/data_controller.dart';
import 'package:sasa/src/device_settings.dart';
import 'package:sasa/src/reading/reading_cache.dart';
import 'package:sasa/src/reading/reading_controller.dart';
import 'package:sasa/src/reading/reading_screen.dart';
import 'package:sasa/src/secret_store.dart';
import 'package:sasa_core/sasa_core.dart';

import 'fakes.dart';

void main() {
  late FakeClock clock;
  late DataController data;
  late ReadingController reading;

  Future<void> setUpReading(WidgetTester tester, {ReadingCache? cache}) async {
    clock = FakeClock(DateTime.utc(2026, 12, 1, 9));
    final settings = MemoryDeviceSettings(syncFolder: syncA);
    data = DataController(
      settings: settings,
      access: MemoryFolderAccess(),
      clock: clock,
    );
    await data.openSaved();
    reading = ReadingController(
      data: data,
      secrets: MemorySecretStore(),
      settings: settings,
      clock: clock,
      cache: MemoryReadingCacheStore(
        (cache ?? ReadingCache.empty).copyWith(
          // Nothing due: no network.
          zoteroSyncedAt: clock.now(),
          feedsFetchedAt: clock.now(),
        ),
      ),
      localZoteroAvailable: false,
      httpClient: () => MockClient((_) async => http.Response('', 500)),
    );
  }

  Future<void> add(PaperAdded p) async {
    await data.log!.append(p);
    clock.advance(const Duration(minutes: 1));
    await data.reload();
  }

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ReadingScreen(controller: reading)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('queue: next paper first; detail marks it read with a note', (
    tester,
  ) async {
    await setUpReading(tester);
    {
      await add(
        const PaperAdded(
          paperId: 'doi:10.1145/a',
          title: 'First paper',
          source: paperSourceManual,
          authors: ['Ada Lovelace'],
          year: 2024,
        ),
      );
      await add(
        const PaperAdded(
          paperId: 'doi:10.1145/b',
          title: 'Second paper',
          source: paperSourceManual,
        ),
      );
    }
    await pump(tester);
    expect(find.text('First paper'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget);
    expect(find.text('Lovelace · 2024'), findsOneWidget);

    await tester.tap(find.text('First paper'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'great intro');
    await tester.tap(find.text('Save note'));
    await tester.pumpAndSettle();
    clock.advance(const Duration(minutes: 1));
    await tester.tap(find.text('Read'));
    await tester.pumpAndSettle();
    final p = reading.paper('doi:10.1145/a')!;
    expect(p.status, PaperStatus.read);
    expect(p.note, 'great intro');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('First paper'), findsNothing);
    await tester.tap(find.widgetWithText(Tab, 'Read'));
    await tester.pumpAndSettle();
    expect(find.text('First paper'), findsOneWidget);
    expect(find.textContaining('great intro'), findsOneWidget);
  });

  testWidgets('inbox: accept and dismiss feed items', (tester) async {
    InboxPaper item(String id, String title) => InboxPaper(
      info: PaperInfo(title: title, arxivId: id),
      feed: 'https://rss.arxiv.org/rss/cs.NI',
      firstSeen: DateTime.utc(2026, 12, 1, 8),
    );
    await setUpReading(
      tester,
      cache: ReadingCache(
        inbox: [item('2611.00001', 'Keep me'), item('2611.00002', 'Drop me')],
      ),
    );
    await reading.load();
    await pump(tester);
    expect(find.text('2'), findsOneWidget); // Inbox badge.
    await tester.tap(find.text('Inbox'));
    await tester.pumpAndSettle();
    expect(find.text('Keep me'), findsOneWidget);
    expect(find.textContaining('arXiv cs.NI'), findsNWidgets(2));

    Future<void> press(String title, String button) async {
      final card = find.ancestor(
        of: find.text(title),
        matching: find.byType(Card),
      );
      await tester.tap(find.descendant(of: card, matching: find.text(button)));
      await tester.pumpAndSettle();
    }

    await press('Keep me', 'To read');
    clock.advance(const Duration(minutes: 1));
    await press('Drop me', 'Dismiss');
    expect(reading.inbox, isEmpty);
    expect(reading.queue.single.title, 'Keep me');
    expect(data.snapshot!.state.dismissedPapers, {'arxiv:2611.00002'});
    // Let the snack bars run out.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();

    // Leaving the screen logs the triage time as news/veille.
    expect(data.snapshot!.state.sessions, isEmpty);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => data.reload());
    final s = data.snapshot!.state.sessions.single;
    expect(s.categoryId, 'news');
    expect(s.duration, const Duration(minutes: 1, seconds: 30));
  });

  testWidgets('empty queue points to the sources', (tester) async {
    await setUpReading(tester);
    await pump(tester);
    expect(find.text('Nothing to read yet'), findsOneWidget);
    await tester.tap(find.text('Reading sources'));
    await tester.pumpAndSettle();
    expect(find.text('Zotero API key'), findsOneWidget);
    expect(find.text('Use Zotero on this computer'), findsNothing);
  });
}
