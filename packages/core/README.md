# sasa_core

Pure-Dart domain logic for Sasa: models, free blocks, categoriser, suggester, nudges, stats and the event log.

## Event log

`EventLog` stores app history as append-only JSON lines in the synced folder:

```
Sasa/
├── config.json # AppConfig, newest updatedAt wins
└── devices/<deviceId>/log-YYYY-MM.jsonl
```

Each line is `{id, ts, device, type, v, data}`. `load()` reads every device's files, skips lines it
cannot parse (e.g. one torn by a crash), de-duplicates by `id` (so sync-conflict copies are
harmless), sorts by `ts`, device, id, and folds the events into an `AppState`. Events from a newer
schema version are counted, not applied. `SasaFolder` also finds and resolves conflict copies of
`config.json`.

Storage goes through the `SyncFolder` interface: `MemorySyncFolder` for tests, `IoSyncFolder`
(`package:sasa_core/io.dart`) for a plain directory, and the `saf_folder` plugin on Android.

## How suggestions are picked

"I'm free" (or `sasa suggest` on Linux) takes the free block you are in now and proposes one activity, with the reasons behind it. The rules are plain and the weights live in `config.json` (`weights`):

- **Candidates:** your open tasks that a rule gives a category, reminders (nudges) that are due and not done yet, and standing templates (`templates`: "Deep research block", "Read next paper from queue", "News/veille", "Write blog"), so there is always something to suggest.
- **Left out:** anything longer than your free time (unless its `minChunkMin` lets it be shortened), anything needing more energy than you reported, and templates whose daily cap (`maxPerDay`) is used up.
- **Projects:** focus time per project against the project's "time a week", set in the project editor; left empty, it is 4 h per project day (8 h for a project with two days), and 0 while the project is on hold. The calendar plays no part here. Each focus session records its project. Sessions logged before that take the project of the rule that classifies their task, if the task is still in the CalDAV account. Time without a project is shown as "No project". Without any project, the section is left out.
- **Score:** urgency (due date within a week), neglect (a category behind its prorated weekly target), fit (how well it fills the gap), time of day (the category's preferred window) and energy match, minus a penalty for each time you skipped it in the last 24 h. On a tie, tasks come before templates, then the earlier due date.

**Another one** shows the next best, twice; then you pick among the three seen. **Start** runs a focus timer for the activity (**Start just 10 min** for a short one), and **Done** or **Abandon** records the session in your log.

`sasa suggest --minutes 30` overrides the calendar, `--energy low` filters, `--count 3` lists more.

## Nudges

A nudge is a recurring reminder, such as "Read a paper" or "Write a blog post". Fresh configurations start with these two; edit them in Settings -> Nudges.

- **Schedule:** the weekdays it runs on and a reminder window (e.g. weekdays, 09:00–11:00).
- **Done when:** at least so many minutes of focus sessions in its category, counted over the current local day or ISO week (Monday 00:00 to Monday 00:00, so a daylight-saving change never shifts it). Completed and abandoned sessions both count for the time they lasted.
- **Due:** on a scheduled day, from the window start until midnight, if it is not done, not dismissed for the day or week, and not snoozed. A due nudge is a candidate for "I'm free" and is listed in the morning brief.
- **One notification:** the background tick (every 15 min with `sasa tick` on Linux, about hourly on Android) sends it once when the window starts, and records `nudge.fired` in the log so no other tick or device sends it again. A window missed entirely (device off) stays silent.
- **Snooze:** moves it to the start of the next free block today, or one hour later when you are free until the end of the day, and brings exactly one more notification then (up to 2 h late). With no free time left today, dismiss it instead.

## Weekly stats and report

The Stats screen ("Weekly stats" in the top bar of the app) and `sasa report` show one ISO week, Monday 00:00 to Monday 00:00 local time:

- **Planned:** timed calendar events that a rule puts in a category, cut at the week's edges. Overlapping events of one category count once. All-day events are left out, and events no rule matches are shown apart as "unclassified". When the calendar cannot be loaded, planned time is shown as unknown.
- **Actual:** focus sessions, completed or abandoned, for the time they lasted. A session that runs past midnight is split between the two days; it counts as one session on the day it started. A running session counts once it ends.
- **Target:** each category's weekly target.
- **Projects:** planned time from the project of the rule that classified each event; actual time from the project logged with each focus session. Sessions logged before projects were recorded take the project of the rule that classifies their task, if the task is still in the CalDAV account. Projects on hold are listed only when they have time; classified time without a project is shown as "No project". Without any project, the section is left out.
- **Nudges:** each nudge is judged like on Today (enough minutes in its category): once per scheduled day for a daily nudge, once for the week for a weekly one. A period that ended without enough time is missed, even if it was dismissed. Today and the current week stay open until they end. Nudges come from the current settings.
- **Papers read:** papers marked as read during the week.

The report is Markdown, saved as `Sasa/reports/YYYY-Www.md` in the synced folder. On Sunday from 18:00 (until Monday 18:00 for a device that was off), the background tick saves it, unless another device already did, and sends a notification. Each device does this once per week and records `report.generated` in the log. On Android, the notification opens the Stats screen on that week. `sasa report --week 2026-W45` (or `this`, `last`) prints any week and saves it again; `--no-save` only prints.
