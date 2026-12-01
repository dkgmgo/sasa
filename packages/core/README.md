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
- **Projects:** a rule can put a task in a project (`projects` in `config.json`). A project on hold is never suggested. On a day given to some projects, other projects' tasks wait unless they are due within 2 days. On a day given to no project, every active project is open. Templates, reminders and tasks without a project are never held back. A project's deadline is only shown on Today, as a countdown.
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
