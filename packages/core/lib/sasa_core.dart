/// Pure-Dart domain logic for Sasa.
///
/// This library must never import Flutter, so it can be tested on the plain
/// Dart VM and reused by the command-line tool.
library;

export 'src/brief/brief_renderer.dart';
export 'src/brief/brief_schedule.dart';
export 'src/brief/brief_settings.dart';
export 'src/categoriser.dart';
export 'src/clock.dart';
export 'src/config/app_config.dart';
export 'src/config/config_edits.dart';
export 'src/config/defaults.dart';
export 'src/config/reading_settings.dart';
export 'src/config/suggester_weights.dart';
export 'src/display.dart';
export 'src/focus/focus.dart';
export 'src/focus/focus_choices.dart';
export 'src/free_blocks.dart';
export 'src/greeting.dart';
export 'src/inbox.dart';
export 'src/log/app_state.dart';
export 'src/log/event_log.dart';
export 'src/log/events.dart';
export 'src/log/log_event.dart';
export 'src/log/sasa_folder.dart';
export 'src/log/sync_folder.dart';
export 'src/models/activity.dart';
export 'src/models/activity_template.dart';
export 'src/models/cal_event.dart';
export 'src/models/category.dart';
export 'src/models/energy.dart';
export 'src/models/focus_session.dart';
export 'src/models/free_block.dart';
export 'src/models/inbox_ignore.dart';
export 'src/models/local_time.dart';
export 'src/models/mapping_rule.dart';
export 'src/models/nudge.dart';
export 'src/models/paper.dart';
export 'src/models/project.dart';
export 'src/models/task_item.dart';
export 'src/nudges.dart';
export 'src/projects.dart';
export 'src/reading/reading_queue.dart';
export 'src/reading/triage_time.dart';
export 'src/secrets.dart';
export 'src/sources/calendar_source.dart';
export 'src/sources/fallback_source.dart';
export 'src/sources/source_selector.dart';
export 'src/stats/iso_week.dart';
export 'src/stats/weekly_report.dart';
export 'src/stats/weekly_stats.dart';
export 'src/suggester/deck.dart';
export 'src/suggester/suggester.dart';
export 'src/time_zones.dart';
export 'src/today.dart';
