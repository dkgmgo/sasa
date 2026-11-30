import 'package:args/command_runner.dart';
import 'package:sasa_core/sasa_core.dart';

import 'brief_command.dart';
import 'context.dart';

/// `sasa suggest`: "I'm free, what now?" in the terminal. Prints the top
/// suggestion for the free block containing now, with the reasons and the
/// score behind it. Reads the calendar only; logs `suggestion.shown` in this
/// device's folder when `device.json` names the device.
final class SuggestCommand extends Command<int> {
  SuggestCommand(this.s) {
    argParser
      ..addOption(
        'minutes',
        help:
            'Free minutes from now, instead of the free block from the '
            'calendar (e.g. a meeting was cancelled).',
        valueHelp: 'n',
      )
      ..addOption(
        'energy',
        help: 'Your energy now: leaves out work that needs more.',
        allowed: [for (final e in Energy.values) e.name],
      )
      ..addOption(
        'count',
        help: 'How many suggestions to print, best first.',
        defaultsTo: '1',
        valueHelp: 'n',
      )
      ..addFlag(
        'log',
        defaultsTo: true,
        help: 'Record the shown suggestion in the synced folder.',
      );
  }

  final CliServices s;

  @override
  String get name => 'suggest';

  @override
  String get description => 'Print the top suggestion for now, and why.';

  int? _positive(String option) {
    final raw = argResults!.option(option);
    if (raw == null) return null;
    final n = int.tryParse(raw);
    if (n == null || n <= 0) {
      usageException('--$option must be a positive whole number: "$raw"');
    }
    return n;
  }

  @override
  Future<int> run() async {
    final minutes = _positive('minutes');
    final count = _positive('count')!;
    final energyName = argResults!.option('energy');
    final energy = energyName == null ? null : Energy.values.byName(energyName);

    final ctx = await openFolder(globalResults!, s.env, s.err);
    if (ctx == null) return exitConfig;
    final config = await loadConfig(ctx, s.clock, s.err);
    if (config == null) return exitConfig;
    final zone = zoneOf(config, s.err);
    if (zone == null) return exitConfig;

    final now = s.clock.now();
    final (events, tasks) = await loadDay(s, globalResults!, ctx, zone, now);
    final deviceId = ctx.device.deviceId;
    final log = ctx.folder.eventLog(
      deviceId: deviceId ?? 'cli',
      clock: s.clock,
    );
    final snap = await log.load();

    final int freeMin;
    if (minutes != null) {
      freeMin = minutes;
      s.out.writeln('Free now: ${formatMinutes(minutes)} (as you said)');
    } else {
      if (events == null) {
        s.out.writeln(
          'Free time unknown: the calendar did not load. Say how long you '
          'have with --minutes.',
        );
        return 0;
      }
      final view = buildToday(
        config: config,
        events: events,
        tasks: const [],
        now: now,
        zone: zone,
      );
      final block = currentFreeBlock(view.free, now);
      if (block == null) {
        final next = nextFreeBlock(view.free, now);
        s.out.writeln(
          'Busy now, per your calendar. '
          '${next == null ? 'No more free time today.' : 'Next free: ${formatTimeRange(next.start, next.end, zone)}.'}'
          ' Free anyway? Use --minutes.',
        );
        return 0;
      }
      freeMin = freeMinutesLeft(block, now);
      s.out.writeln(
        'Free now: ${formatTimeRange(now, block.end, zone)} '
        '(${formatMinutes(freeMin)})',
      );
    }

    final result = suggest(
      tasks: tasks ?? const [],
      context: SuggestContext(
        config: config,
        state: snap.state,
        now: now,
        zone: zone,
        freeMin: freeMin,
        energy: energy ?? todaysEnergy(snap.state, now, zone),
      ),
    );
    if (result.ranked.isEmpty) {
      s.out.writeln(
        'Nothing fits ${formatMinutes(freeMin)}. Add a shorter template or '
        'task, or take a break.',
      );
      return 0;
    }
    final shown = result.ranked.take(count).toList();
    for (var i = 0; i < shown.length; i++) {
      final sug = shown[i];
      final mark = count == 1 ? '→' : '${i + 1}.';
      s.out
        ..writeln(
          '$mark ${sug.activity.title} '
          '(${sug.category.name} · ${formatMinutes(sug.plannedMin)})',
        )
        ..writeln('  why: ${sug.reasons.map((r) => r.text).join(' · ')}')
        ..writeln('  ${describeScore(sug.score)}');
    }
    if (argResults!.flag('log') && deviceId != null) {
      final best = shown.first;
      await log.append(
        SuggestionShown(
          activityId: best.activity.id,
          categoryId: best.activity.categoryId,
          freeMin: freeMin,
        ),
      );
    }
    return 0;
  }
}
