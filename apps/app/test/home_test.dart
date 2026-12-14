import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sasa/main.dart';
import 'package:sasa/src/category_style.dart';
import 'package:sasa/src/device_settings.dart';
import 'package:sasa/src/focus/focus_picker.dart';
import 'package:sasa/src/stats/stats_screen.dart';
import 'package:sasa/src/theme/shapes.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import 'fakes.dart';

final paris = locationFor('Europe/Paris');

/// UTC instant of a Paris wall-clock time in November 2026.
DateTime p(int d, int h, [int m = 0]) =>
    utcInstant(tz.TZDateTime(paris, 2026, 11, d, h, m));

CalEvent ev(
  String title,
  String calendar,
  DateTime start,
  DateTime end, {
  bool allDay = false,
  bool busy = true,
}) => CalEvent(
  uid: title,
  title: title,
  start: start,
  end: end,
  allDay: allDay,
  busy: busy,
  calendarName: calendar,
);

TaskItem task(String title, String list, {DateTime? due}) => TaskItem(
  uid: title,
  title: title,
  listName: list,
  tags: const ['urgent'],
  due: due,
  completed: false,
);

const phdRule = MappingRule(
  field: MatchField.calendar,
  pattern: 'PhD',
  categoryId: 'research',
);

/// Name on the category tag of the timeline row titled [title].
String tagOf(WidgetTester tester, String title) {
  final row = find
      .ancestor(of: find.text(title), matching: find.byType(Row))
      .first;
  final tag = find.descendant(of: row, matching: find.byType(CategoryTag));
  return tester.widget<CategoryTag>(tag).category?.name ?? 'Unclassified';
}

void main() {
  late MemoryFolderAccess access;
  late MemoryDeviceSettings settings;
  late FakeClock clock;
  late AppServices services;

  void setSize(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  /// Monday 9 Nov 2026, 10:30 in Paris, on Linux with a CalDAV fake.
  Future<void> start(
    WidgetTester tester, {
    Size size = const Size(420, 2000),
    List<TaskItem> moreTasks = const [],
    ThemeMode themeMode = ThemeMode.system,
    DateTime? at,
    List<Project> projects = const [],
    List<MappingRule> rules = const [phdRule],
    List<Nudge> nudges = const [],
    List<EventPayload> logged = const [],
  }) async {
    setSize(tester, size);
    access = MemoryFolderAccess();
    final folder = SasaFolder(access.folder(syncA.ref));
    clock = FakeClock(at ?? p(9, 10, 30));
    await folder.saveConfig(
      AppConfig.defaults(clock: clock)
          .copyWith(rules: rules, projects: projects, nudges: nudges),
    );
    final otherDevice = folder.eventLog(deviceId: 'android-9', clock: clock);
    for (final e in logged) {
      await otherDevice.append(e);
    }
    final source = FakeSource(
      events: [
        ev('Lab meeting', 'PhD', p(9, 9), p(9, 10)),
        ev('Lecture', 'Cours', p(9, 14), p(9, 16)),
        ev('Seminar', 'Talks', p(9, 16, 30), p(9, 17, 30)),
        ev(
          'Conference week',
          'Talks',
          DateTime.utc(2026, 11, 9),
          DateTime.utc(2026, 11, 14),
          allDay: true,
          busy: false,
        ),
      ],
      tasks: [
        task('Review paper', 'Thesis', due: p(9, 18)),
        task('Send form', 'Paperwork', due: p(6, 12)),
        task('Someday', 'Thesis'),
        ...moreTasks,
      ],
    );
    await tester.pumpWidget(
      SasaApp(
        services: services = testServices(
          platform: SourcePlatform.linux,
          settings: settings = MemoryDeviceSettings(
            syncFolder: syncA,
            setupDone: true,
            themeMode: themeMode,
          ),
          access: access,
          calDav: source,
          clock: clock,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<AppConfig> saved() async =>
      (await SasaFolder(access.folder(syncA.ref)).loadConfig())!;

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<AppState> loggedState() async => (await SasaFolder(
    access.folder(syncA.ref),
  ).eventLog(deviceId: 'reader', clock: clock).load()).state;

  /// Like pumpAndSettle, for screens with a running one-second timer.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
  }

  group('Today', () {
    testWidgets('the waves sit at the bottom of a tall window', (tester) async {
      await start(tester, size: const Size(1400, 2400));
      final list = tester.getRect(find.byType(CustomScrollView));
      final waves = tester.getRect(find.byType(WaveFooter));
      expect(waves.bottom, moreOrLessEquals(list.bottom, epsilon: 0.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('the waves follow the content when it is taller', (
      tester,
    ) async {
      await start(tester, size: const Size(420, 600));
      final list = tester.getRect(find.byType(CustomScrollView));
      final waves = find.byType(WaveFooter, skipOffstage: false);
      // Below the fold: right after the content, not stretched to it.
      expect(tester.getRect(waves).top, greaterThan(list.bottom));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(waves).bottom,
        moreOrLessEquals(list.bottom, epsilon: 0.5),
      );
    });

    testWidgets('timeline, free time, all-day events and due tasks', (
      tester,
    ) async {
      await start(tester);
      expect(find.text('Monday 9 November'), findsOneWidget);
      expect(find.text('5 h 10 free today'), findsOneWidget);
      expect(find.text('Conference week'), findsOneWidget);

      expect(find.text('Lab meeting'), findsOneWidget);
      expect(tagOf(tester, 'Lab meeting'), 'Research');
      expect(
        find.descendant(
          of: find.byType(CategoryTag),
          matching: find.byIcon(Icons.science_outlined),
        ),
        findsOneWidget,
      );
      expect(tagOf(tester, 'Lecture'), 'Unclassified');
      expect(find.text('PhD'), findsOneWidget);
      expect(find.text('Cours'), findsOneWidget);
      expect(find.text('Now 10:30'), findsOneWidget);
      expect(find.text('Free · 3 h 25'), findsOneWidget);
      expect(find.text('13:55'), findsOneWidget);
      expect(find.text('Free · 20 min'), findsOneWidget);
      expect(find.text('Free · 1 h 25'), findsOneWidget);

      // Now marker sits after the past meeting and before the free block.
      final marker = tester.getTopLeft(find.text('Now 10:30')).dy;
      expect(tester.getTopLeft(find.text('Lab meeting')).dy, lessThan(marker));
      expect(
        tester.getTopLeft(find.text('Free · 3 h 25')).dy,
        greaterThan(marker),
      );

      expect(find.text('Review paper'), findsOneWidget);
      expect(find.text('Today 18:00 · Thesis'), findsOneWidget);
      expect(
        find.text('Overdue · Fri 6 Nov 12:00 · Paperwork'),
        findsOneWidget,
      );
      expect(find.text('Someday'), findsNothing);
      expect(find.text('6 unclassified items'), findsOneWidget);
    });

    testWidgets("I'm free shows one suggestion with why chips", (tester) async {
      await start(tester);
      await tester.tap(find.text("I'm free"));
      await tester.pumpAndSettle();
      expect(find.text('Free now · 3 h 25, until 13:55'), findsOneWidget);
      // Tasks are unclassified: the templates are suggested.
      expect(find.text('Deep research block'), findsOneWidget);
      expect(find.text('best time: 09:00–12:00'), findsOneWidget);
      expect(find.text('Research: 0 min/15 h this week'), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('Start just 10 min'), findsOneWidget);
      final state = await loggedState();
      expect(state.shown.map((s) => s.activityId), ['template:deep-research']);
    });

    testWidgets('two rerolls, then a choice among the three', (tester) async {
      await start(tester);
      await tester.tap(find.text("I'm free"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Another one'));
      await tester.pumpAndSettle();
      expect(find.text('Write blog'), findsOneWidget);
      await tester.tap(find.text('Another one'));
      await tester.pumpAndSettle();
      expect(find.text('Read next paper from queue'), findsOneWidget);
      await tester.tap(find.text('Show me the choices'));
      await tester.pumpAndSettle();
      expect(find.text('Pick one of these 3'), findsOneWidget);
      for (final t in [
        'Deep research block',
        'Write blog',
        'Read next paper from queue',
      ]) {
        expect(find.text(t), findsOneWidget);
      }
      expect(find.text('Start'), findsNWidgets(3));
      expect(find.text('Another one'), findsNothing);
      final state = await loggedState();
      expect(state.shown, hasLength(3));
      // Same fake instant: the log orders them by id, not as tapped.
      expect(state.skips.map((s) => s.activityId).toSet(), {
        'template:deep-research',
        'template:blog',
        'template:read-paper',
      });
    });

    testWidgets('Start runs the timer; Done logs the session', (tester) async {
      await start(tester);
      await tester.tap(find.text("I'm free"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start'));
      await settle(tester);
      expect(find.text('Focus'), findsOneWidget);
      expect(find.text('1:30:00'), findsOneWidget);
      expect(
        (await loggedState()).activeSessions.values.single.title,
        'Deep research block',
      );

      clock.advance(const Duration(minutes: 40));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('50:00'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'related work');
      await tester.tap(find.text('Done'));
      await settle(tester);
      final state = await loggedState();
      expect(state.activeSessions, isEmpty);
      final s = state.sessions.single;
      expect(s.completed, isTrue);
      expect(s.duration, const Duration(minutes: 40));
      expect(s.note, 'related work');
      expect(find.text("I'm free"), findsOneWidget);
    });

    testWidgets("just 10 min: time's up, extend, abandon", (tester) async {
      await start(tester);
      await tester.tap(find.text("I'm free"));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start just 10 min'));
      await settle(tester);
      expect(find.text('10:00'), findsOneWidget);

      // Back on Today, the button shows the running session.
      await tester.pageBack();
      await settle(tester);
      expect(find.text('Focus · 10 min left'), findsOneWidget);
      await tester.tap(find.text('Focus · 10 min left'));
      await settle(tester);

      clock.advance(const Duration(minutes: 10));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text("Time's up"), findsOneWidget);
      await tester.tap(find.text('Extend 15 min'));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('15:00'), findsOneWidget);

      clock.advance(const Duration(minutes: 3));
      await tester.tap(find.text('Abandon'));
      await settle(tester);
      final s = (await loggedState()).sessions.single;
      expect(s.completed, isFalse);
      expect(s.duration, const Duration(minutes: 13));
    });

    testWidgets('busy now: says when the next block is, asks how long', (
      tester,
    ) async {
      await start(tester, at: p(9, 14, 30));
      await tester.tap(find.text("I'm free"));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Your calendar says you are busy now. Next free: 16:05–16:25.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('30 min'));
      await tester.pumpAndSettle();
      expect(find.text('Free for 30 min'), findsOneWidget);
      // Blog and reading tie as 30-min chunks; the id breaks the tie.
      expect(find.text('Write blog'), findsOneWidget);
      expect(find.text('30 min of 1 h'), findsOneWidget);
    });

    testWidgets('Focus on: start a chosen task while busy', (tester) async {
      await start(
        tester,
        at: p(9, 14, 30), // In the lecture: "I'm free" would say busy.
        rules: const [
          phdRule,
          MappingRule(
            field: MatchField.list,
            pattern: 'Thesis',
            categoryId: 'research',
          ),
        ],
      );
      await tester.tap(find.byTooltip('Focus on…'));
      await tester.pumpAndSettle();
      Finder sheet(String text) => find.descendant(
        of: find.byType(FocusPickerSheet),
        matching: find.text(text),
      );
      expect(find.text('Tasks'), findsOneWidget);
      expect(find.text('Routines'), findsOneWidget);
      expect(sheet('Review paper'), findsOneWidget);
      expect(find.text('Research · 1 h 30 · Today 18:00'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'review');
      await tester.pumpAndSettle();
      expect(sheet('Someday'), findsNothing);
      expect(find.text('Deep research block'), findsNothing);

      await tester.tap(sheet('Review paper'));
      await tester.pumpAndSettle();
      expect(find.text('How long?'), findsOneWidget);
      await tester.tap(find.text('25 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start'));
      await settle(tester);
      expect(find.text('25:00'), findsOneWidget);
      final s = (await loggedState()).activeSessions.values.single;
      expect(s.activityId, 'task:Review paper');
      expect(s.categoryId, 'research');
      expect(s.plannedMin, 25);

      // Back on Today, the button shows the running session instead.
      await tester.pageBack();
      await settle(tester);
      expect(find.byTooltip('Focus on…'), findsNothing);
      expect(find.text('Focus · 25 min left'), findsOneWidget);
    });

    testWidgets('Focus on: something else, typed in', (tester) async {
      await start(tester);
      await tester.tap(find.byTooltip('Focus on…'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Slides for Friday');
      await tester.pumpAndSettle();
      expect(
        find.text('Nothing matches: start it as something else.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Something else'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(
              find.widgetWithText(TextField, 'What will you do?'),
            )
            .controller!
            .text,
        'Slides for Friday',
      );
      await tester.tap(find.text('Writing/Blog'));
      await tester.pumpAndSettle();
      // The category's own length is picked.
      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1 h'))
            .selected,
        isTrue,
      );
      await tester.tap(find.text('Start'));
      await settle(tester);
      final s = (await loggedState()).activeSessions.values.single;
      expect(s.activityId, startsWith('manual:'));
      expect(s.title, 'Slides for Friday');
      expect(s.categoryId, 'writing');
      expect(s.plannedMin, 60);
    });

    testWidgets('Focus on: Back returns to the list', (tester) async {
      await start(tester);
      await tester.tap(find.byTooltip('Focus on…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Write blog'));
      await tester.pumpAndSettle();
      expect(find.text('How long?'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Routines'), findsOneWidget);
      expect((await loggedState()).activeSessions, isEmpty);
    });

    testWidgets('the unclassified card opens the inbox', (tester) async {
      await start(tester);
      await tester.tap(find.text('6 unclassified items'));
      await tester.pumpAndSettle();
      expect(find.text('Calendar “Talks”'), findsOneWidget);
    });
  });

  group('Inbox', () {
    testWidgets('one tap assigns a whole calendar', (tester) async {
      await start(tester);
      await tab(tester, 'Inbox');
      expect(find.text('Calendar “Talks”'), findsOneWidget);
      expect(find.text('2 events'), findsOneWidget);
      expect(find.text('List “Thesis”'), findsOneWidget);

      final cours = find.ancestor(
        of: find.text('Calendar “Cours”'),
        matching: find.byType(Card),
      );
      await tester.tap(
        find.descendant(of: cours, matching: find.text('Assign category')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Teaching'));
      await tester.pumpAndSettle();

      expect(
        find.text('Rule added: Calendar is “Cours” → Teaching'),
        findsOneWidget,
      );
      expect(find.text('Calendar “Cours”'), findsNothing);
      expect((await saved()).rules, [
        phdRule,
        const MappingRule(
          field: MatchField.calendar,
          pattern: 'Cours',
          categoryId: 'teaching',
        ),
      ]);

      await tab(tester, 'Today');
      expect(tagOf(tester, 'Lecture'), 'Teaching');
      expect(find.text('5 unclassified items'), findsOneWidget);
    });

    testWidgets('an item can get a tag or title rule', (tester) async {
      await start(tester);
      await tab(tester, 'Inbox');
      await tester.tap(find.text('Send form'));
      await tester.pumpAndSettle();
      expect(find.text('List is “Paperwork”'), findsOneWidget);
      expect(find.text('Title matches /^Send form\$/'), findsOneWidget);
      await tester.tap(find.text('Tag is “urgent”'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Admin'));
      await tester.pumpAndSettle();

      final rule = (await saved()).rules.last;
      expect(rule.field, MatchField.tag);
      expect(rule.pattern, 'urgent');
      expect(rule.categoryId, 'admin');
      expect(rule.priority, tagRulePriority);
      // Every task is tagged "urgent": all three left the inbox.
      expect(find.text('List “Thesis”'), findsNothing);
    });

    testWidgets('all classified shows an empty state', (tester) async {
      await start(tester);
      await tab(tester, 'Inbox');
      for (final name in ['Talks', 'Cours']) {
        final card = find.ancestor(
          of: find.text('Calendar “$name”'),
          matching: find.byType(Card),
        );
        await tester.tap(
          find.descendant(of: card, matching: find.text('Assign category')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Research'));
        await tester.pumpAndSettle();
      }
      for (final name in ['Thesis', 'Paperwork']) {
        final card = find.ancestor(
          of: find.text('List “$name”'),
          matching: find.byType(Card),
        );
        await tester.tap(
          find.descendant(of: card, matching: find.text('Assign category')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Admin'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Everything has a category'), findsOneWidget);
    });
  });

  group('Inbox extras', () {
    testWidgets('a long group shows four items, then all', (tester) async {
      await start(
        tester,
        size: const Size(420, 3000),
        moreTasks: [for (var i = 1; i <= 6; i++) task('Buy $i', 'To Buy')],
      );
      await tab(tester, 'Inbox');
      expect(find.text('Buy 4'), findsOneWidget);
      expect(find.text('Buy 5'), findsNothing);
      await tester.tap(find.text('Show all 6'));
      await tester.pumpAndSettle();
      expect(find.text('Buy 6'), findsOneWidget);
      await tester.tap(find.text('Show less'));
      await tester.pumpAndSettle();
      expect(find.text('Buy 6'), findsNothing);
    });

    testWidgets('a list can be ignored for now and shown again', (
      tester,
    ) async {
      await start(tester);
      await tab(tester, 'Inbox');
      final thesis = find.ancestor(
        of: find.text('List “Thesis”'),
        matching: find.byType(Card),
      );
      await tester.tap(
        find.descendant(of: thesis, matching: find.byTooltip('More')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ignore for now'));
      await tester.pumpAndSettle();

      expect((await saved()).inboxIgnored, const [
        InboxIgnore(field: MatchField.list, name: 'Thesis'),
      ]);
      expect(find.text('Ignored for now (1)'), findsOneWidget);
      // 6 items minus the 2 Thesis tasks.
      expect(find.text('4'), findsOneWidget);

      await tab(tester, 'Today');
      expect(find.text('4 unclassified items'), findsOneWidget);
      await tab(tester, 'Inbox');

      await tester.tap(find.text('Ignored for now (1)'));
      await tester.pumpAndSettle();
      expect(find.text('List “Thesis”'), findsOneWidget);
      await tester.tap(find.text('Show again'));
      await tester.pumpAndSettle();
      expect((await saved()).inboxIgnored, isEmpty);
      expect(find.text('Ignored for now (1)'), findsNothing);
      expect(find.text('6'), findsOneWidget);
    });

    testWidgets('with everything else classified, ignored lists still show', (
      tester,
    ) async {
      await start(tester);
      await tab(tester, 'Inbox');
      for (final label in [
        'Calendar “Talks”',
        'Calendar “Cours”',
        'List “Thesis”',
        'List “Paperwork”',
      ]) {
        final card = find.ancestor(
          of: find.text(label),
          matching: find.byType(Card),
        );
        await tester.tap(
          find.descendant(of: card, matching: find.byTooltip('More')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ignore for now'));
        await tester.pumpAndSettle();
      }
      expect(find.text('Everything has a category'), findsOneWidget);
      expect(find.text('Ignored for now (4)'), findsOneWidget);
    });
  });

  group('Today overdue cap', () {
    testWidgets('shows 10 recent overdue tasks, then all', (tester) async {
      await start(
        tester,
        size: const Size(420, 4000),
        moreTasks: [
          task('Ancient', 'Backlog', due: p(1, 7)),
          for (var d = 1; d <= 9; d++) task('Old $d', 'Backlog', due: p(d, 8)),
        ],
      );
      // 11 overdue: Ancient (1 Nov 07:00), Old 1…9 and Send form.
      expect(find.text('Ancient'), findsNothing);
      expect(find.text('Old 1'), findsOneWidget);
      await tester.tap(find.text('Show 1 older overdue'));
      await tester.pumpAndSettle();
      expect(find.text('Ancient'), findsOneWidget);
      await tester.tap(find.text('Show recent overdue only'));
      await tester.pumpAndSettle();
      expect(find.text('Ancient'), findsNothing);
    });

    testWidgets('no button when overdue tasks fit', (tester) async {
      await start(tester);
      expect(find.textContaining('older overdue'), findsNothing);
    });
  });

  group('Categories', () {
    testWidgets('edit a category', (tester) async {
      await start(tester);
      await tab(tester, 'Categories');
      expect(
        find.text(
          '15 h a week · 1 h 30 blocks · high energy · best 09:00–12:00',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Reading'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Papers');
      await tester.enterText(
        find.widgetWithText(TextField, 'Weekly target'),
        '10.5',
      );
      await tester.tap(find.text('High'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.text('Papers'), findsOneWidget);
      expect(
        find.text('10 h 30 a week · 45 min blocks · high energy'),
        findsOneWidget,
      );
      final reading = (await saved()).categoryById('reading')!;
      expect(reading.name, 'Papers');
      expect(reading.icon, 'book', reason: 'kept when not changed');
      expect(reading.weeklyTargetMin, 630);
      expect(reading.defaultEnergy, Energy.high);
    });

    testWidgets('add a category; a duplicate name cannot be saved', (
      tester,
    ) async {
      await start(tester);
      await tab(tester, 'Categories');
      await tester.tap(find.text('Category'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'admin');
      await tester.pump();
      expect(find.text(CategoryProblem.duplicateName.message), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Sport');
      await tester.tap(find.byTooltip('Icon sport'));
      await tester.tap(find.text('Preferred time of day'));
      await tester.pump();
      expect(find.text('From 09:00'), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();

      final sport = (await saved()).categories.last;
      expect(sport.id, 'sport');
      expect(sport.icon, 'sport');
      expect(sport.preferredWindow.toString(), '09:00–12:00');
      expect(find.text('Sport'), findsOneWidget);
    });

    testWidgets('deleting a category removes its rules', (tester) async {
      await start(tester);
      await tab(tester, 'Categories');
      await tester.tap(find.text('Research'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete category'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Its 1 rule will be deleted'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      final config = await saved();
      expect(config.categoryById('research'), isNull);
      expect(config.rules, isEmpty);
      expect(find.text('Research'), findsNothing);
    });
  });

  group('Rules', () {
    testWidgets('add a title rule with a live preview', (tester) async {
      await start(tester);
      await tab(tester, 'Rules');
      expect(find.text('Calendar is “PhD”'), findsOneWidget);
      await tester.tap(find.text('Rule'));
      await tester.pumpAndSettle();

      final pattern = find.widgetWithText(TextField, 'Regular expression');
      await tester.enterText(pattern, '(unclosed');
      await tester.pump();
      expect(find.text(RuleProblem.badRegex.message), findsOneWidget);
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.enterText(pattern, 'lecture|seminar');
      await tester.pump();
      expect(find.text('Matches 2 events and 0 tasks.'), findsOneWidget);

      await tester.tap(find.text('Reading').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Teaching').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Priority'), '7');
      await tester.enterText(find.widgetWithText(TextField, 'Duration'), '50');
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('Title matches /lecture|seminar/'), findsOneWidget);
      // Highest priority first.
      final top = tester.getTopLeft(
        find.text('Title matches /lecture|seminar/'),
      );
      expect(
        top.dy,
        lessThan(tester.getTopLeft(find.text('Calendar is “PhD”')).dy),
      );
      expect(
        (await saved()).rules.last,
        const MappingRule(
          field: MatchField.titleRegex,
          pattern: 'lecture|seminar',
          categoryId: 'teaching',
          priority: 7,
          durationMin: 50,
        ),
      );
    });

    testWidgets('edit and delete a rule', (tester) async {
      await start(tester);
      await tab(tester, 'Rules');
      await tester.tap(find.text('Calendar is “PhD”'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Thesis');
      await tester.tap(find.text('Calendar').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Task list').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('List is “Thesis”'), findsOneWidget);
      expect((await saved()).rules.single.field, MatchField.list);

      await tester.tap(find.text('List is “Thesis”'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete rule'));
      await tester.pumpAndSettle();
      expect(find.text('No rules yet'), findsOneWidget);
      expect((await saved()).rules, isEmpty);
    });
  });

  group('Projects', () {
    final thesis = Project(
      id: 'thesis',
      name: 'Thesis',
      color: '#0B7474',
      weekdays: const {DateTime.monday},
      deadline: DateTime.utc(2026, 11, 20),
    );

    testWidgets('add a project with its days; on hold disables them', (
      tester,
    ) async {
      await start(tester);
      await tab(tester, 'Projects');
      expect(find.text('No projects yet'), findsOneWidget);
      await tester.tap(find.text('Project'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save');
      expect(tester.widget<FilledButton>(save).onPressed, isNull);

      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Sasa');
      await tester.tap(find.text('Tue'));
      await tester.tap(find.text('Thu'));
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();

      expect(find.text('Tue, Thu'), findsOneWidget);
      final sasa = (await saved()).projects.single;
      expect(sasa.id, 'sasa');
      expect(sasa.weekdays, {DateTime.tuesday, DateTime.thursday});
      expect(sasa.onHold, isFalse);
      expect(sasa.weeklyTargetMin, isNull, reason: 'left empty: default');
      expect(sasa.targetMin, 480);

      await tester.tap(find.text('Sasa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('On hold'));
      await tester.pump();
      expect(
        tester
            .widget<FilterChip>(find.widgetWithText(FilterChip, 'Mon'))
            .onSelected,
        isNull,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('On hold'), findsOneWidget);
      expect((await saved()).projects.single.onHold, isTrue);
    });

    testWidgets('time a week: empty is 4 h per day, else the hours set', (
      tester,
    ) async {
      await start(tester, projects: [thesis]);
      await tab(tester, 'Projects');
      await tester.tap(find.text('Thesis'));
      await tester.pumpAndSettle();
      final hours = find.widgetWithText(TextField, 'Time a week');
      expect(
        find.text('Empty: 4 h per project day (4 h). Shown in Weekly stats.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Wed'));
      await tester.pump();
      expect(
        find.text('Empty: 4 h per project day (8 h). Shown in Weekly stats.'),
        findsOneWidget,
      );
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.enterText(hours, 'lots');
      await tester.pump();
      expect(find.text('Enter a number of hours.'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.enterText(hours, '6,5');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect((await saved()).projects.single.weeklyTargetMin, 390);

      // Emptied again: back to the default.
      await tester.tap(find.text('Thesis'));
      await tester.pumpAndSettle();
      expect(find.text('6.50'), findsOneWidget);
      await tester.enterText(hours, '');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect((await saved()).projects.single.weeklyTargetMin, isNull);
    });

    testWidgets('a rule links its tasks to a project', (tester) async {
      await start(tester, projects: [thesis]);
      await tab(tester, 'Rules');
      await tester.tap(find.text('Calendar is “PhD”'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('None'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Thesis').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect((await saved()).rules.single.projectId, 'thesis');
      expect(find.textContaining('Thesis · priority 0'), findsOneWidget);
    });

    testWidgets('deleting a project keeps its rules, unlinked', (tester) async {
      await start(
        tester,
        projects: [thesis],
        rules: [
          const MappingRule(
            field: MatchField.list,
            pattern: 'Thesis',
            categoryId: 'research',
            projectId: 'thesis',
          ),
        ],
      );
      await tab(tester, 'Projects');
      await tester.tap(find.text('Thesis'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete project'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Its 1 rule will stay'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      final config = await saved();
      expect(config.projects, isEmpty);
      expect(config.rules.single.projectId, isNull);
    });

    testWidgets("Today shows the day's project and its deadline", (
      tester,
    ) async {
      await start(tester, projects: [thesis]);
      expect(find.text('Today: Thesis'), findsOneWidget);
      expect(find.text('deadline in 11 days'), findsOneWidget);
    });

    testWidgets('Today says when the day is open to every project', (
      tester,
    ) async {
      await start(
        tester,
        projects: [
          thesis.copyWith(weekdays: {DateTime.friday}),
        ],
      );
      expect(find.text('No project day'), findsOneWidget);
      expect(find.textContaining('Today:'), findsNothing);
    });

    testWidgets('Today shows nothing without active projects', (tester) async {
      await start(tester);
      expect(find.text('No project day'), findsNothing);
    });

    testWidgets("I'm free shows the project of the suggestion", (tester) async {
      await start(
        tester,
        projects: [
          thesis,
          Project(
            id: 'paper',
            name: 'Paper',
            color: '#FF7A5C',
            weekdays: const {DateTime.friday},
          ),
        ],
        rules: [
          phdRule,
          const MappingRule(
            field: MatchField.list,
            pattern: 'Thesis',
            categoryId: 'research',
            projectId: 'thesis',
          ),
          const MappingRule(
            field: MatchField.list,
            pattern: 'Paperwork',
            categoryId: 'admin',
            projectId: 'paper',
          ),
        ],
      );
      await tester.tap(find.text("I'm free"));
      await settle(tester);
      expect(find.text('Thesis day'), findsOneWidget);
    });

    // Thesis time comes from a calendar rule: its tasks stay unclassified,
    // so only the project itself can be suggested for it.
    const thesisCalendar = MappingRule(
      field: MatchField.calendar,
      pattern: 'Thesis',
      categoryId: 'research',
      durationMin: 60,
      projectId: 'thesis',
    );

    testWidgets("I'm free suggests work on a project behind its target", (
      tester,
    ) async {
      await start(
        tester,
        projects: [thesis],
        rules: const [phdRule, thesisCalendar],
      );
      await tester.tap(find.text("I'm free"));
      await settle(tester);
      final ranked = services.suggest.deck!.ranked;
      final i = ranked.indexWhere((s) => s.activity.id == 'project:thesis');
      expect(i, inInclusiveRange(0, 2));
      for (var n = 0; n < i; n++) {
        await tester.tap(find.text('Another one'));
        await settle(tester);
      }
      expect(find.text('Work on Thesis'), findsOneWidget);
      expect(find.text('Thesis day'), findsOneWidget);
      // Monday: 1 of 1 project day in, 4 h target.
      expect(find.text('Thesis: 0 min/4 h this week'), findsOneWidget);
      await tester.tap(find.text('Start'));
      await settle(tester);
      final s = (await loggedState()).activeSessions.values.single;
      expect(s.activityId, 'project:thesis');
      expect(s.projectId, 'thesis');
      expect(s.categoryId, 'research');
    });

    testWidgets('Focus on: a project, or a typed-in task for one', (
      tester,
    ) async {
      await start(
        tester,
        projects: [thesis],
        rules: const [phdRule, thesisCalendar],
      );
      await tester.tap(find.byTooltip('Focus on…'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(FocusPickerSheet),
          matching: find.text('Projects'),
        ),
        findsOneWidget,
      );
      expect(find.text('Research · 1 h'), findsOneWidget);
      await tester.tap(find.text('Work on Thesis'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Something else'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'What will you do?'),
        'Fix figure 3',
      );
      expect(find.text('Project'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Thesis'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('25 min'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start'));
      await settle(tester);
      final s = (await loggedState()).activeSessions.values.single;
      expect(s.activityId, startsWith('manual:'));
      expect(s.title, 'Fix figure 3');
      expect(s.projectId, 'thesis');
      expect(s.plannedMin, 25);
    });
  });

  group('Nudges', () {
    Future<void> openNudges(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('2 nudges'), findsOneWidget);
      await tester.tap(find.text('Recurring nudges'));
      await tester.pumpAndSettle();
    }

    testWidgets('Today shows a due nudge; snooze moves it to the next '
        'free block', (tester) async {
      await start(tester, nudges: defaultNudges());
      expect(find.text('Read a paper'), findsOneWidget);
      expect(find.text('Not done yet · 0 min of 30 min today'), findsOneWidget);
      // Sunday's blog nudge is not shown on a Monday.
      expect(find.text('Write a blog post'), findsNothing);

      await tester.tap(find.textContaining('Snooze to '));
      await tester.pumpAndSettle();
      final s = (await loggedState()).nudges['read-paper']!;
      expect(s.snoozedUntil, isNotNull);
      expect(s.snoozedUntil!.isAfter(clock.now()), isTrue);
      expect(find.textContaining('Snoozed until '), findsOneWidget);
      expect(find.textContaining('Snooze to '), findsNothing);
    });

    testWidgets('dismissing hides it for the day', (tester) async {
      await start(tester, nudges: defaultNudges());
      await tester.tap(find.text('Not today'));
      await tester.pumpAndSettle();
      expect(find.text('Read a paper'), findsNothing);
      expect(
        (await loggedState()).nudges['read-paper']?.lastDismissed,
        isNotNull,
      );
    });

    testWidgets('a nudge is suggested with its reason', (tester) async {
      await start(tester, nudges: defaultNudges());
      await tester.tap(find.text("I'm free"));
      await tester.pumpAndSettle();
      for (
        var i = 0;
        i < 2 && find.text('not done yet today').evaluate().isEmpty;
        i++
      ) {
        await tester.tap(find.text('Another one'));
        await tester.pumpAndSettle();
      }
      expect(find.text('not done yet today'), findsOneWidget);
    });

    testWidgets('the starter nudges are listed in settings', (tester) async {
      await start(tester, nudges: defaultNudges());
      await openNudges(tester);
      expect(find.text('Read a paper'), findsOneWidget);
      expect(
        find.text('Weekdays · 09:00–11:00 · 30 min a day'),
        findsOneWidget,
      );
      expect(find.text('Write a blog post'), findsOneWidget);
      expect(find.text('Sun · 14:00–18:00 · 45 min a week'), findsOneWidget);
    });

    testWidgets('add, edit and delete a nudge', (tester) async {
      await start(tester, nudges: defaultNudges());
      await openNudges(tester);
      await tester.tap(find.text('Nudge'));
      await tester.pumpAndSettle();
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Veille');
      await tester.pump();
      // No day picked yet.
      expect(find.text('Pick at least one day.'), findsOneWidget);
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(find.text('Tue'));
      await tester.tap(find.text('Over the week'));
      final minutes = find.widgetWithText(TextField, 'Focus time that counts');
      await tester.ensureVisible(minutes);
      await tester.pumpAndSettle();
      await tester.enterText(minutes, '60');
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();

      final added = (await saved()).nudges.last;
      expect(added.id, 'veille');
      expect(added.title, 'Veille');
      expect(added.categoryId, 'reading');
      expect(added.schedule.weekdays, {DateTime.tuesday});
      expect(added.schedule.period, SchedulePeriod.week);
      expect(added.minMinutes, 60);
      expect(find.text('Tue · 09:00–11:00 · 1 h a week'), findsOneWidget);

      await tester.tap(find.text('Read a paper'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextField, 'Title'),
        'Read one paper',
      );
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect((await saved()).nudges.first.title, 'Read one paper');
      expect((await saved()).nudges.first.id, 'read-paper');

      await tester.tap(find.text('Write a blog post'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Delete nudge'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect((await saved()).nudges.map((n) => n.id), ['read-paper', 'veille']);
      expect(find.text('Write a blog post'), findsNothing);
    });

    testWidgets('the editor fits a narrow phone', (tester) async {
      await start(tester, nudges: defaultNudges(), size: const Size(360, 1400));
      await openNudges(tester);
      await tester.tap(find.text('Write a blog post'));
      await tester.pumpAndSettle();
      expect(find.text('Edit nudge'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('load errors', () {
    Future<void> startWithoutAccount(WidgetTester tester) async {
      setSize(tester, const Size(420, 2000));
      access = MemoryFolderAccess();
      await tester.pumpWidget(
        SasaApp(
          services: testServices(
            platform: SourcePlatform.linux,
            settings: MemoryDeviceSettings(syncFolder: syncA, setupDone: true),
            access: access,
            clock: FakeClock(p(9, 10, 30)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('one card when events and tasks fail the same way', (
      tester,
    ) async {
      await startWithoutAccount(tester);
      expect(
        find.text('No CalDAV account yet: add one in Settings.'),
        findsOneWidget,
      );
      expect(
        find.text('Free time unknown: the calendar did not load'),
        findsOneWidget,
      );
      expect(find.textContaining('Free ·'), findsNothing);
    });

    testWidgets('the inbox shows the error, not "all classified"', (
      tester,
    ) async {
      await startWithoutAccount(tester);
      await tab(tester, 'Inbox');
      expect(find.text('Everything has a category'), findsNothing);
      expect(
        find.text('No CalDAV account yet: add one in Settings.'),
        findsOneWidget,
      );
    });
  });

  group('layout and theme', () {
    testWidgets('wide windows use a navigation rail', (tester) async {
      await start(tester, size: const Size(1200, 1600));
      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);
    });

    testWidgets('every screen fits a narrow phone', (tester) async {
      await start(tester, size: const Size(360, 1400));
      for (final t in ['Inbox', 'Projects', 'Categories', 'Rules', 'Today']) {
        await tab(tester, t);
      }
      await tab(tester, 'Categories');
      await tester.tap(find.text('Research'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      await tab(tester, 'Rules');
      await tester.tap(find.text('Calendar is “PhD”'));
      await tester.pumpAndSettle();
      expect(find.text('Edit rule'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the theme can be chosen in settings, per device', (
      tester,
    ) async {
      await start(tester);
      Brightness brightness() =>
          Theme.of(tester.element(find.byType(Scaffold).first)).brightness;
      expect(brightness(), Brightness.light);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Appearance'), findsOneWidget);
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.dark);
      expect(await settings.themeMode(), ThemeMode.dark);

      await tester.tap(find.text('System'));
      await tester.pumpAndSettle();
      expect(brightness(), Brightness.light);
      expect(await settings.themeMode(), ThemeMode.system);
    });

    testWidgets('a saved theme is used from the start', (tester) async {
      await start(tester, themeMode: ThemeMode.dark);
      final context = tester.element(find.text('Lab meeting'));
      expect(Theme.of(context).brightness, Brightness.dark);
    });

    testWidgets('follows the system dark mode', (tester) async {
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      await start(tester);
      final context = tester.element(find.text('Lab meeting'));
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(Theme.of(context).useMaterial3, isTrue);
    });
  });

  group('Stats', () {
    SessionCompleted done(String id, String cat, DateTime start, int min) =>
        SessionCompleted(
          sessionId: id,
          activityId: 'x',
          categoryId: cat,
          start: start,
          end: start.add(Duration(minutes: min)),
        );

    final logged = [
      done('a', 'reading', p(9, 8), 45),
      done('b', 'research', p(3, 9), 90),
    ];

    testWidgets('this week: planned vs actual vs target, days, nudges', (
      tester,
    ) async {
      await start(tester, nudges: defaultNudges(), logged: logged);
      await tester.tap(find.byTooltip('Weekly stats'));
      await tester.pumpAndSettle();
      expect(find.text('This week · W46'), findsOneWidget);
      expect(find.text('Mon 9 Nov – Sun 15 Nov 2026'), findsOneWidget);
      expect(find.text('The week so far'), findsOneWidget);
      expect(
        find.text('Focus 45 min in 1 session · 3 % of 27 h'),
        findsOneWidget,
      );
      // Lab meeting (PhD calendar → Research) is planned; the lecture is
      // unclassified.
      expect(
        find.text('Planned 1 h in the calendar · 3 h unclassified'),
        findsOneWidget,
      );
      expect(find.text('45 min of 8 h (9 %) · planned 0 min'), findsOneWidget);
      expect(find.text('0 min of 15 h (0 %) · planned 1 h'), findsOneWidget);
      // Heatmap: Monday's reading.
      expect(find.text('45′'), findsOneWidget);
      // Reading 45 min on Monday keeps "Read a paper".
      expect(find.text('Mon kept'), findsOneWidget);
      expect(find.text('Nudges: 1 kept, 0 missed, 1 open'), findsOneWidget);
      // No week after the current one.
      final next = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.chevron_right),
      );
      expect(next.onPressed, isNull);
    });

    testWidgets('previous week, back, and saving the report', (tester) async {
      await start(tester, nudges: defaultNudges(), logged: logged);
      await tester.tap(find.byTooltip('Weekly stats'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Previous week'));
      await tester.pumpAndSettle();
      expect(find.text('Week 45'), findsOneWidget);
      expect(find.text('The week'), findsOneWidget);
      expect(
        find.text('1 h 30 of 15 h (10 %) · planned 0 min'),
        findsOneWidget,
      );
      expect(find.text('Tue missed'), findsOneWidget);

      await tester.tap(find.byTooltip('Save the report to reports/'));
      await tester.pumpAndSettle();
      expect(
        find.text('Report saved to Sasa/reports/2026-W45.md.'),
        findsOneWidget,
      );
      final text = await SasaFolder(access.folder(syncA.ref))
          .loadReport(IsoWeek(2026, 45));
      expect(text, startsWith('# Week 2026-W45\n'));

      await tester.tap(find.text('Today'));
      await tester.pumpAndSettle();
      expect(find.text('This week · W46'), findsOneWidget);
    });

    testWidgets('time per project', (tester) async {
      await start(
        tester,
        projects: [
          Project(
            id: 'thesis',
            name: 'Thesis',
            color: '#336699',
            weekdays: const {DateTime.monday, DateTime.tuesday},
          ),
          Project(id: 'paused', name: 'Paused', color: '#999999', onHold: true),
        ],
        rules: const [
          MappingRule(
            field: MatchField.calendar,
            pattern: 'PhD',
            categoryId: 'research',
            projectId: 'thesis',
          ),
        ],
        logged: [
          ...logged,
          SessionCompleted(
            sessionId: 'c',
            activityId: 'x',
            categoryId: 'research',
            start: p(10, 9),
            end: p(10, 9, 30),
            projectId: 'thesis',
          ),
        ],
      );
      await tester.tap(find.byTooltip('Weekly stats'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byType(StatsScreen),
          matching: find.text('Projects'),
        ),
        200,
      );
      expect(find.text('Thesis'), findsOneWidget);
      expect(find.text('30 min of 8 h (6 %) · 1 session'), findsOneWidget);
      expect(find.text('No project'), findsOneWidget);
      expect(find.text('45 min · 1 session'), findsOneWidget);
      expect(find.text('Paused'), findsNothing);
    });

    testWidgets('no Projects card without projects', (tester) async {
      await start(tester, logged: logged);
      await tester.tap(find.byTooltip('Weekly stats'));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(StatsScreen),
          matching: find.text('Projects', skipOffstage: false),
        ),
        findsNothing,
      );
    });

    testWidgets('fits a narrow phone', (tester) async {
      await start(
        tester,
        size: const Size(320, 1600),
        nudges: defaultNudges(),
        logged: [
          ...logged,
          done('c', 'research', p(10, 9), 150),
          done('d', 'writing', p(11, 9), 75),
        ],
      );
      await tester.tap(find.byTooltip('Weekly stats'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('2h30'), findsOneWidget);
    });

    testWidgets('the report notification opens its week', (tester) async {
      await start(tester, logged: logged);
      services.openStats(IsoWeek(2026, 45));
      await tester.pumpAndSettle();
      expect(find.text('Weekly stats'), findsOneWidget);
      expect(find.text('Week 45'), findsOneWidget);
    });
  });
}
