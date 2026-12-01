import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:sasa_core/sasa_core.dart';
import 'package:timezone/timezone.dart' as tz;

import 'brief_command.dart';
import 'context.dart';

/// `sasa report`: computes a week's stats, saves the Markdown report to
/// `reports/YYYY-Www.md` in the synced folder and prints it. Reads the
/// calendar only.
final class ReportCommand extends Command<int> {
  ReportCommand(this.s) {
    argParser
      ..addOption(
        'week',
        defaultsTo: 'this',
        help: 'The ISO week: 2026-W45, "this" or "last".',
        valueHelp: 'week',
      )
      ..addFlag(
        'save',
        defaultsTo: true,
        help:
            'Save the report to reports/ in the synced folder (--no-save '
            'only prints it).',
      );
  }

  final CliServices s;

  @override
  String get name => 'report';

  @override
  String get description =>
      'Print the weekly report (planned, actual and target time per '
      'category, nudges) and save it as Markdown in reports/.';

  @override
  Future<int> run() async {
    final now = s.clock.now();
    final ctx = await openFolder(globalResults!, s.env, s.err);
    if (ctx == null) return exitConfig;
    final config = await loadConfig(ctx, s.clock, s.err);
    if (config == null) return exitConfig;
    final zone = zoneOf(config, s.err);
    if (zone == null) return exitConfig;

    final IsoWeek week;
    try {
      week = parseWeekOption(argResults!.option('week')!, now, zone);
    } on FormatException catch (e) {
      throw UsageException(e.message, usage);
    }
    final state =
        (await ctx.folder
                .eventLog(
                  deviceId: ctx.device.deviceId ?? 'cli',
                  clock: s.clock,
                )
                .load())
            .state;
    final stats = await loadWeekStats(
      s,
      globalResults!,
      ctx,
      config,
      zone,
      state,
      week,
    );
    final markdown = renderWeeklyReport(stats, zone: zone);
    s.out.write(markdown);
    if (argResults!.flag('save')) {
      await ctx.folder.saveReport(week, markdown);
      s.err.writeln('Saved to ${ctx.path}/${ctx.folder.reportPath(week)}');
    }
    return 0;
  }
}

/// `2026-W45`, `this` or `last` (the weeks of [now] and the one before).
IsoWeek parseWeekOption(String value, DateTime now, tz.Location zone) =>
    switch (value.trim().toLowerCase()) {
      'this' => IsoWeek.of(now, zone),
      'last' => IsoWeek.of(now, zone).previous,
      _ => IsoWeek.parse(value),
    };

/// [week]'s stats, with the calendar events read from the CalDAV account
/// (planned time is unknown when they cannot be loaded), and the tasks when
/// older sessions need them for their project.
Future<WeeklyStats> loadWeekStats(
  CliServices s,
  ArgResults g,
  FolderContext ctx,
  AppConfig config,
  tz.Location zone,
  AppState state,
  IsoWeek week,
) async {
  final (start, end) = week.bounds(zone);
  final (events, tasks) = await loadRange(
    s,
    g,
    ctx,
    zone,
    start,
    end,
    tasks: weekNeedsTasks(config: config, state: state, week: week, zone: zone),
  );
  return computeWeeklyStats(
    config: config,
    state: state,
    events: events,
    tasks: tasks ?? const [],
    week: week,
    now: s.clock.now(),
    zone: zone,
  );
}
