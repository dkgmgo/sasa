import '../brief/brief_settings.dart';
import '../clock.dart';
import '../free_blocks.dart';
import '../json.dart';
import '../models/activity_template.dart';
import '../models/category.dart';
import '../models/inbox_ignore.dart';
import '../models/mapping_rule.dart';
import '../models/nudge.dart';
import '../time_zones.dart';
import 'defaults.dart';
import 'suggester_weights.dart';

/// Thrown when `config.json` was written by a newer app version.
final class UnsupportedConfigVersion implements Exception {
  const UnsupportedConfigVersion(this.found, this.supported);
  final int found;
  final int supported;

  @override
  String toString() =>
      'UnsupportedConfigVersion: config.json is version $found, '
      'this app supports up to $supported. Update the app.';
}

/// Contents of `config.json` in the synced folder.
///
/// Last writer wins, using [updatedAt]. Holds no secrets.
final class AppConfig {
  AppConfig({
    required DateTime updatedAt,
    required this.timeZone,
    required this.freeBlocks,
    required List<Category> categories,
    required List<MappingRule> rules,
    required List<Nudge> nudges,
    required this.weights,
    List<InboxIgnore> inboxIgnored = const [],
    List<ActivityTemplate>? templates,
    BriefSettings? brief,
  }) : templates = List.unmodifiable(templates ?? defaultTemplates()),
       brief = brief ?? BriefSettings.defaults(),
       updatedAt = utcInstant(updatedAt),
       inboxIgnored = List.unmodifiable(inboxIgnored),
       categories = List.unmodifiable(categories),
       rules = List.unmodifiable(rules),
       nudges = List.unmodifiable(nudges) {
    final ids = <String>{};
    for (final c in categories) {
      if (!ids.add(c.id)) throw ArgumentError('Duplicate category id ${c.id}');
    }
    final templateIds = <String>{};
    for (final t in this.templates) {
      if (!templateIds.add(t.id)) {
        throw ArgumentError('Duplicate template id ${t.id}');
      }
    }
  }

  /// Fresh configuration with the default categories and settings.
  factory AppConfig.defaults({required Clock clock}) => AppConfig(
    updatedAt: clock.now(),
    timeZone: defaultTimeZone,
    freeBlocks: FreeBlockSettings.defaults(),
    categories: defaultCategories(),
    rules: const [],
    nudges: const [],
    weights: const SuggesterWeights(),
  );

  /// Parses `config.json`, migrating older versions.
  ///
  /// Throws [UnsupportedConfigVersion] for a newer version and
  /// [FormatException] for anything malformed. Unknown keys are ignored.
  factory AppConfig.fromJson(Json json) {
    final version = json.req<int>('version');
    if (version < 1) throw FormatException('Invalid config version $version');
    if (version > currentVersion) {
      throw UnsupportedConfigVersion(version, currentVersion);
    }
    var data = json;
    for (var v = version; v < currentVersion; v++) {
      data = _migrations[v]!(data);
    }
    final categories = data.reqList(
      'categories',
      (e) => Category.fromJson(asJson(e)),
    );
    final ids = <String>{};
    for (final c in categories) {
      if (!ids.add(c.id)) {
        throw FormatException('Duplicate category id ${c.id}');
      }
    }
    final templates = switch (data.opt<List<Object?>>('templates')) {
      // Absent in files written before templates existed: the starters.
      null => null,
      final list => [
        for (final e in list) ActivityTemplate.fromJson(asJson(e)),
      ],
    };
    final templateIds = <String>{};
    for (final t in templates ?? const <ActivityTemplate>[]) {
      if (!templateIds.add(t.id)) {
        throw FormatException('Duplicate template id ${t.id}');
      }
    }
    return AppConfig(
      updatedAt: data.reqInstant('updatedAt'),
      timeZone: data.req<String>('timeZone'),
      freeBlocks: FreeBlockSettings.fromJson(data.reqObject('freeBlocks')),
      categories: categories,
      rules: data.reqList('rules', (e) => MappingRule.fromJson(asJson(e))),
      nudges: data.reqList('nudges', (e) => Nudge.fromJson(asJson(e))),
      weights: SuggesterWeights.fromJson(data.reqObject('weights')),
      // Optional: absent in files written before it existed.
      inboxIgnored: switch (data.opt<List<Object?>>('inboxIgnored')) {
        null => const [],
        final list => [for (final e in list) InboxIgnore.fromJson(asJson(e))],
      },
      templates: templates,
      // Optional: absent in files written before it existed.
      brief: switch (data.optObject('brief')) {
        null => null,
        final b => BriefSettings.fromJson(b),
      },
    );
  }

  /// Schema version written by this code.
  static const int currentVersion = 1;

  /// `_migrations[n]` turns a version-n document into version n+1.
  static final Map<int, Json Function(Json)> _migrations = {};

  int get version => currentVersion;
  final DateTime updatedAt;

  /// IANA zone used to interpret working hours and windows.
  final String timeZone;
  final FreeBlockSettings freeBlocks;
  final List<Category> categories;
  final List<MappingRule> rules;
  final List<Nudge> nudges;
  final SuggesterWeights weights;

  /// Calendars and lists hidden from the Unclassified inbox for now.
  final List<InboxIgnore> inboxIgnored;

  /// Standing activities the suggester offers besides tasks and nudges.
  final List<ActivityTemplate> templates;

  /// When the morning brief is sent.
  final BriefSettings brief;

  Category? categoryById(String id) {
    for (final c in categories) {
      if (c.id == id) return c;
    }
    return null;
  }

  AppConfig copyWith({
    DateTime? updatedAt,
    String? timeZone,
    FreeBlockSettings? freeBlocks,
    List<Category>? categories,
    List<MappingRule>? rules,
    List<Nudge>? nudges,
    SuggesterWeights? weights,
    List<InboxIgnore>? inboxIgnored,
    List<ActivityTemplate>? templates,
    BriefSettings? brief,
  }) => AppConfig(
    updatedAt: updatedAt ?? this.updatedAt,
    timeZone: timeZone ?? this.timeZone,
    freeBlocks: freeBlocks ?? this.freeBlocks,
    categories: categories ?? this.categories,
    rules: rules ?? this.rules,
    nudges: nudges ?? this.nudges,
    weights: weights ?? this.weights,
    inboxIgnored: inboxIgnored ?? this.inboxIgnored,
    templates: templates ?? this.templates,
    brief: brief ?? this.brief,
  );

  Json toJson() => {
    'version': version,
    'updatedAt': instantToJson(updatedAt),
    'timeZone': timeZone,
    'freeBlocks': freeBlocks.toJson(),
    'categories': [for (final c in categories) c.toJson()],
    'rules': [for (final r in rules) r.toJson()],
    'nudges': [for (final n in nudges) n.toJson()],
    'weights': weights.toJson(),
    'inboxIgnored': [for (final i in inboxIgnored) i.toJson()],
    'templates': [for (final t in templates) t.toJson()],
    'brief': brief.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is AppConfig &&
      other.updatedAt == updatedAt &&
      other.timeZone == timeZone &&
      other.freeBlocks == freeBlocks &&
      listEquals(other.categories, categories) &&
      listEquals(other.rules, rules) &&
      listEquals(other.nudges, nudges) &&
      other.weights == weights &&
      listEquals(other.inboxIgnored, inboxIgnored) &&
      listEquals(other.templates, templates) &&
      other.brief == brief;

  @override
  int get hashCode => Object.hash(
    updatedAt,
    timeZone,
    freeBlocks,
    Object.hashAll(categories),
    Object.hashAll(rules),
    Object.hashAll(nudges),
    weights,
    Object.hashAll(inboxIgnored),
    Object.hashAll(templates),
    brief,
  );
}
