import 'package:flutter/foundation.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import '../data_controller.dart';
import '../source_controller.dart';
import '../source_setup.dart';

/// The week shown on the Stats screen: loads its calendar events from the
/// current source and keeps the stats (computed in core) up to date with
/// the log. Can save the week's Markdown report to `reports/`.
final class StatsController extends ChangeNotifier {
  StatsController({
    required this.data,
    required this.sources,
    required this.clock,
    required this.zone,
  }) {
    data.addListener(_rebuild);
  }

  final DataController data;
  final SourceController sources;
  final Clock clock;

  /// The configured zone (with the app's fallback).
  final tz.Location Function() zone;

  IsoWeek? _week;
  List<CalEvent>? _events;
  List<TaskItem> _tasks = const [];
  (IsoWeek, CalendarSource)? _loadedFor;
  String? _eventsError;
  WeeklyStats? _stats;
  bool _loading = false;
  int _generation = 0;

  /// The week of now.
  IsoWeek get currentWeek => IsoWeek.of(clock.now(), zone());

  /// The week shown; the current one at first.
  IsoWeek get week => _week ?? currentWeek;

  bool get isCurrentWeek => week == currentWeek;

  /// Null until the config is there.
  WeeklyStats? get stats => _stats;

  /// Why planned time is unknown, when it is.
  String? get eventsError => _eventsError;
  bool get loading => _loading;

  /// Shows [week] (never after the current one) and loads it.
  Future<void> show(IsoWeek week) {
    final current = currentWeek;
    _week = week.compareTo(current) > 0 ? current : week;
    return load();
  }

  Future<void> previous() => show(week.previous);
  Future<void> next() => show(week.next);
  Future<void> thisWeek() => show(currentWeek);

  /// Loads the shown week's events (again with [force]) and recomputes.
  Future<void> load({bool force = false}) async {
    final w = week;
    final source = sources.setup?.source;
    if (!force && source != null && _loadedFor == (w, source)) {
      _rebuild();
      return;
    }
    final gen = ++_generation;
    _loading = true;
    _stats = null;
    notifyListeners();
    List<CalEvent>? events;
    var tasks = const <TaskItem>[];
    String? error;
    if (source == null) {
      error = 'No calendar set up: planned time is unknown.';
    } else {
      final (start, end) = w.bounds(zone());
      try {
        events = await source.events(start, end);
      } on SourceUnavailable catch (e) {
        error = e.reason == calDavNotConfigured
            ? 'No CalDAV account yet: planned time is unknown.'
            : 'Calendar unavailable (${e.reason}): planned time is unknown.';
      } on Exception catch (e) {
        error = 'The calendar did not load ($e): planned time is unknown.';
      }
      final config = data.config;
      if (config != null &&
          weekNeedsTasks(
            config: config,
            state: data.snapshot?.state ?? AppState.empty,
            week: w,
            zone: zone(),
          )) {
        // Older sessions get their project from their task's rule; without
        // the tasks they count as no project.
        try {
          tasks = await source.tasks();
        } on Exception catch (e) {
          debugPrint('Stats without the tasks: ${e.runtimeType}');
        }
      }
    }
    if (gen != _generation) return;
    _events = events;
    _tasks = tasks;
    _eventsError = error;
    _loadedFor = source == null || events == null ? null : (w, source);
    _loading = false;
    _rebuild();
  }

  void _rebuild() {
    final config = data.config;
    _stats = config == null || _loading
        ? null
        : computeWeeklyStats(
            config: config,
            state: data.snapshot?.state ?? AppState.empty,
            events: _events,
            tasks: _tasks,
            week: week,
            now: clock.now(),
            zone: zone(),
          );
    notifyListeners();
  }

  /// Saves the shown week's report; returns its path in the synced folder,
  /// or throws [StateError] with a message for the user.
  Future<String> saveReport() async {
    final folder = data.folder;
    final s = _stats;
    if (folder == null || s == null) {
      throw StateError('No synced folder is open.');
    }
    await folder.saveReport(s.week, renderWeeklyReport(s, zone: zone()));
    return folder.reportPath(s.week);
  }

  @override
  void dispose() {
    data.removeListener(_rebuild);
    super.dispose();
  }
}
