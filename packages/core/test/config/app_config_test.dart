import 'dart:convert';

import 'package:sasa_core/sasa_core.dart';
import 'package:test/test.dart';

void main() {
  final clock = FakeClock(DateTime.utc(2026, 11, 8, 12));
  final config = AppConfig.defaults(clock: clock);

  Map<String, Object?> encodeDecode(AppConfig c) =>
      jsonDecode(jsonEncode(c.toJson())) as Map<String, Object?>;

  group('defaults', () {
    test('six default categories in order', () {
      expect(config.categories.map((c) => c.name), [
        'Reading',
        'Research',
        'Writing/Blog',
        'News/Veille',
        'Teaching',
        'Admin',
      ]);
      expect(config.categories.map((c) => c.id).toSet(), hasLength(6));
    });

    test('two starter nudges', () {
      expect(config.nudges.map((n) => n.title), [
        'Read a paper',
        'Write a blog post',
      ]);
    });

    test('updatedAt comes from the clock, version is current', () {
      expect(config.updatedAt, DateTime.utc(2026, 11, 8, 12));
      expect(config.version, AppConfig.currentVersion);
      expect(AppConfig.currentVersion, 3);
    });

    test('free-block settings, time zone and weights', () {
      expect(config.timeZone, 'Europe/Paris');
      expect(config.freeBlocks, FreeBlockSettings.defaults());
      expect(config.weights.urgency, 0.30);
      expect(config.weights.neglect, 0.25);
      expect(config.weights.fit, 0.20);
      expect(config.weights.timeOfDay, 0.15);
      expect(config.weights.energyMatch, 0.10);
      expect(config.weights.skipPenalty, 0.30);
    });

    test('no rules until the user creates them', () {
      expect(config.rules, isEmpty);
    });

    test('starter templates, one per kind of work', () {
      expect(config.templates.map((t) => (t.title, t.categoryId)), [
        ('Deep research block', 'research'),
        ('Read next paper from queue', 'reading'),
        ('News/veille', 'news'),
        ('Write blog', 'writing'),
      ]);
      final news = config.templates.firstWhere((t) => t.id == 'news');
      expect(news.durationMin, 20);
      expect(news.maxPerDay, 1);
      expect(config.templates.map((t) => t.id).toSet(), hasLength(4));
      for (final t in config.templates) {
        expect(config.categoryById(t.categoryId), isNotNull, reason: t.id);
      }
    });

    test('default time zone resolves', () {
      expect(locationFor(config.timeZone).name, 'Europe/Paris');
    });

    test('categoryById', () {
      expect(config.categoryById('teaching')?.name, 'Teaching');
      expect(config.categoryById('nope'), isNull);
    });
  });

  group('reading settings', () {
    test('defaults: tag "to-read", no feeds, no Zotero user', () {
      final r = config.reading;
      expect(r.zoteroUserId, isNull);
      expect(r.zoteroTag, 'to-read');
      expect(r.zoteroCollection, isNull);
      expect(r.feeds, isEmpty);
      expect(r.zoteroFilter, const ZoteroFilter.tag('to-read'));
    });

    test('a collection wins over the tag', () {
      final r = ReadingSettings(zoteroTag: 'x', zoteroCollection: 'Thesis');
      expect(r.zoteroFilter, const ZoteroFilter.collection('Thesis'));
      expect(
        ReadingSettings(zoteroTag: ' ', zoteroCollection: '').zoteroFilter,
        isNull,
      );
    });

    test('round trip', () {
      final r = ReadingSettings(
        zoteroUserId: '475425',
        zoteroTag: 'lire',
        zoteroCollection: 'Thesis',
        feeds: const ['https://rss.arxiv.org/rss/cs.NI'],
      );
      expect(ReadingSettings.fromJson(r.toJson()), r);
      final c = config.copyWith(reading: r);
      expect(AppConfig.fromJson(encodeDecode(c)).reading, r);
    });

    test('feed entries: an arXiv category becomes its RSS address', () {
      expect(feedUrlFor('cs.NI'), 'https://rss.arxiv.org/rss/cs.NI');
      expect(
        feedUrlFor(' cs.NI+cs.DC '),
        'https://rss.arxiv.org/rss/cs.NI+cs.DC',
      );
      expect(feedUrlFor('math'), 'https://rss.arxiv.org/rss/math');
      expect(feedUrlFor('hep-th'), 'https://rss.arxiv.org/rss/hep-th');
      expect(
        feedUrlFor('https://example.org/feed.xml'),
        'https://example.org/feed.xml',
      );
      expect(feedUrlFor('not a feed'), isNull);
      expect(feedUrlFor('ftp://x.org/f'), isNull);
      expect(feedUrlFor(''), isNull);
    });

    test('feed labels', () {
      expect(feedLabel('https://rss.arxiv.org/rss/cs.NI'), 'arXiv cs.NI');
      expect(feedLabel('https://example.org/feed.xml'), 'example.org');
    });
  });

  group('JSON', () {
    final full = config.copyWith(
      rules: const [
        MappingRule(
          field: MatchField.calendar,
          pattern: 'Cours',
          categoryId: 'teaching',
          priority: 5,
        ),
      ],
      nudges: [
        Nudge(
          id: 'blog',
          title: 'Write a blog post',
          categoryId: 'writing',
          schedule: Schedule(
            weekdays: const {DateTime.sunday},
            period: SchedulePeriod.week,
          ),
          window: TimeWindow(const LocalTime(14, 0), const LocalTime(18, 0)),
          minMinutes: 45,
          durationMin: 60,
        ),
      ],
      inboxIgnored: const [InboxIgnore(field: MatchField.list, name: 'To Buy')],
    );

    test('round-trips through a JSON string', () {
      expect(AppConfig.fromJson(encodeDecode(config)), config);
      expect(AppConfig.fromJson(encodeDecode(full)), full);
    });

    test('carries version and UTC updatedAt', () {
      final json = config.toJson();
      expect(json['version'], 3);
      expect(json['updatedAt'], '2026-11-08T12:00:00.000Z');
    });

    test('weights decode from integer JSON numbers', () {
      final json = encodeDecode(config);
      (json['weights']! as Map<String, Object?>)['urgency'] = 1;
      expect(AppConfig.fromJson(json).weights.urgency, 1.0);
    });

    test('inboxIgnored is optional, for files written before it existed', () {
      final json = encodeDecode(full)..remove('inboxIgnored');
      expect(AppConfig.fromJson(json).inboxIgnored, isEmpty);
      expect(config.inboxIgnored, isEmpty);
    });

    test('templates are optional: files without them get the defaults', () {
      final json = encodeDecode(full)..remove('templates');
      expect(AppConfig.fromJson(json).templates, defaultTemplates());
    });

    test('an empty template list stays empty', () {
      final none = config.copyWith(templates: const []);
      expect(AppConfig.fromJson(encodeDecode(none)).templates, isEmpty);
    });

    test('duplicate template ids are rejected', () {
      final json = encodeDecode(config);
      final list = json['templates']! as List<Object?>;
      json['templates'] = [...list, list.first];
      expect(() => AppConfig.fromJson(json), throwsFormatException);
    });

    test('an inboxIgnored entry must be a calendar or a list', () {
      final json = encodeDecode(full)
        ..['inboxIgnored'] = [
          {'field': 'tag', 'name': 'x'},
        ];
      expect(() => AppConfig.fromJson(json), throwsFormatException);
    });

    test('unknown keys are ignored', () {
      final json = encodeDecode(config)..['futureThing'] = 42;
      expect(AppConfig.fromJson(json), config);
    });

    test('newer version is refused', () {
      final json = encodeDecode(config)..['version'] = 4;
      expect(
        () => AppConfig.fromJson(json),
        throwsA(
          isA<UnsupportedConfigVersion>()
              .having((e) => e.found, 'found', 4)
              .having((e) => e.supported, 'supported', 3),
        ),
      );
    });

    test('missing or invalid version is a format error', () {
      expect(
        () => AppConfig.fromJson(encodeDecode(config)..remove('version')),
        throwsFormatException,
      );
      expect(
        () => AppConfig.fromJson(encodeDecode(config)..['version'] = 0),
        throwsFormatException,
      );
    });

    test('missing section is a format error', () {
      expect(
        () => AppConfig.fromJson(encodeDecode(config)..remove('categories')),
        throwsFormatException,
      );
    });

    test('duplicate nudge ids are rejected', () {
      final json = encodeDecode(config);
      final list = json['nudges']! as List<Object?>;
      json['nudges'] = [...list, list.first];
      expect(() => AppConfig.fromJson(json), throwsFormatException);
      expect(
        () => config.copyWith(nudges: [...config.nudges, config.nudges.first]),
        throwsArgumentError,
      );
    });

    group('version 1', () {
      Map<String, Object?> v1(AppConfig c) => encodeDecode(c)..['version'] = 1;

      test('an empty nudge list gets the starter nudges', () {
        final migrated = AppConfig.fromJson(
          v1(config.copyWith(nudges: const [])),
        );
        expect(migrated.nudges, defaultNudges());
        expect(migrated.toJson()['version'], 3);
      });

      test('only those whose category still exists', () {
        final noWriting = config.copyWith(
          nudges: const [],
          categories: [
            for (final c in config.categories)
              if (c.id != 'writing') c,
          ],
        );
        expect(AppConfig.fromJson(v1(noWriting)).nudges.map((n) => n.id), [
          'read-paper',
        ]);
      });

      test('existing nudges are kept as they are', () {
        final mine = config.copyWith(nudges: [config.nudges.last]);
        expect(AppConfig.fromJson(v1(mine)).nudges, [config.nudges.last]);
      });
    });

    group('version 2', () {
      Map<String, Object?> v2(AppConfig c) {
        final json = encodeDecode(c)..['version'] = 2;
        json.remove('reading');
        for (final key in ['nudges', 'templates']) {
          for (final e in json[key]! as List<Object?>) {
            (e! as Map<String, Object?>).remove('paperQueue');
          }
        }
        return json;
      }

      test('the starter "read a paper" nudge and template name a paper', () {
        final migrated = AppConfig.fromJson(v2(config));
        expect(
          {for (final n in migrated.nudges) n.id: n.paperQueue},
          {'read-paper': true, 'write-blog': false},
        );
        expect(
          {for (final t in migrated.templates) t.id: t.paperQueue},
          {
            'deep-research': false,
            'read-paper': true,
            'news': false,
            'blog': false,
          },
        );
        expect(migrated.reading, ReadingSettings.defaults());
        expect(migrated.toJson()['version'], 3);
      });

      test('a file without templates still gets the default ones', () {
        final json = v2(config)..remove('templates');
        expect(AppConfig.fromJson(json).templates, defaultTemplates());
      });
    });

    test('an empty nudge list stays empty from version 2 on', () {
      final none = config.copyWith(nudges: const []);
      expect(AppConfig.fromJson(encodeDecode(none)).nudges, isEmpty);
    });

    test('duplicate category ids are rejected', () {
      final json = encodeDecode(config);
      final cats = json['categories']! as List<Object?>;
      json['categories'] = [...cats, cats.first];
      expect(() => AppConfig.fromJson(json), throwsFormatException);
    });
  });

  test('copyWith keeps other fields and lists are unmodifiable', () {
    final later = config.copyWith(updatedAt: DateTime.utc(2026, 12));
    expect(later.updatedAt, DateTime.utc(2026, 12));
    expect(later.categories, config.categories);
    expect(
      () => later.categories.add(config.categories.first),
      throwsUnsupportedError,
    );
  });
}
