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
