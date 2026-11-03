# Summary file

NOOP can keep a small JSON file, `noop-summary.json`, in the Backup & Sync folder. It is for the user's own
scripts. A backup holds the whole database and can be tens of MB, so a cloud folder can take a long time to
carry it off the phone. The summary file holds only recent figures and is a few hundred KB.

It is off by default. Turn it on in Backup & Sync, under Summary file. It needs a backup folder. It is not
encrypted, like the backups beside it.

The file is available on macOS and iOS. Android does not write it yet.

## When it is written

- After a strap sync completes.
- After a re-score that was deferred to a background task finishes.
- When the iOS app goes to the background.
- Straight away when the user turns it on.

NOOP builds it at most once every 15 minutes, and only replaces the file when the data in it has changed.
The file is replaced in one step, so a reader never sees a half-written file. Cloud folders can still take
a few seconds to carry it to another device.

## Format, version 1

```json
{
  "format": "noop-summary",
  "version": 1,
  "generatedAt": "2026-10-27T09:30:00+11:00",
  "timeZone": "Australia/Sydney",
  "fromDay": "2026-09-23",
  "toDay": "2026-10-27",
  "heartRateFromTs": 1792414800,
  "profile": { "age": 52, "weightKg": 85 },
  "app": { "version": "12.1.0", "build": "438" },
  "tables": {
    "dailyMetric": { "columns": ["deviceId", "day", "..."], "rows": [["my-whoop-noop", "2026-10-27", "..."]] }
  }
}
```

- `fromDay` and `toDay` are local days in `timeZone`. The window is 35 days, counting today.
- `heartRateFromTs` is the start of the first local day of heart rate. That window is 8 days, counting today.
- `profile.age` and `profile.weightKg` are left out when they are not set.
- Each table has `columns` and `rows`. Each row lists its values in the order of `columns`. A value is a
  number, a string or null. Day keys are `yyyy-MM-dd` strings and timestamps are unix seconds.
- The column names are the database's own, so a script can load each table into SQLite and run the same
  queries it would run against a backup.
- A reader should look up columns by name. New columns can appear without a version change. A change to
  the meaning of an existing column or table raises `version`.

## Tables

| Table | Rows | Columns |
|---|---|---|
| `dailyMetric` | Days from `fromDay`, every source | Every column of the table |
| `metricSeries` | Days from `fromDay`, every source | `deviceId`, `day`, `key`, `value` |
| `sleepSession` | Sessions ending on or after the start of `fromDay` | `deviceId`, `startTs`, `endTs`, `efficiency`, `restingHr`, `avgHrv`, `stagesJSON`, `userEdited`, `startTsAdjusted`, `stagingSparse` |
| `workout` | Workouts starting on or after the start of `fromDay` | `deviceId`, `startTs`, `endTs`, `sport`, `source`, `durationS`, `energyKcal`, `avgHr`, `maxHr`, `strain`, `distanceM`, `zonesJSON`, `steps` |
| `appleDaily` | Days from `fromDay` | Every column of the table |
| `hrMinute` | Minutes from `heartRateFromTs`, for each strap in `device` or `pairedDevice` | `deviceId`, `ts` (start of the minute), `bpm` (mean of that minute's samples, 1 decimal place) |
| `device` | All | `id`, `name`, `firstSeen`, `lastSeen` |
| `pairedDevice` | All | `id`, `brand`, `model`, `nickname`, `sourceKind`, `status`, `addedAt`, `lastSeenAt` |

Left out on purpose:
- `sleepSession.motionJSON` and `sleepStateJSON`, which are large and only used inside the app.
- `workout.notes`, which is free text the user typed.

## Which source is which

- `my-whoop-noop` holds NOOP's own scores from the strap. In `dailyMetric`, `recovery` is NOOP's recovery
  score (0 to 100) and `strain` is NOOP's Effort (0 to 100).
- `my-whoop` holds the strap's raw data and anything imported from a WHOOP export. WHOOP's own scores are on
  a different scale from NOOP's.
- `apple-health` holds data imported from Apple Health.

NOOP works out sleep need, sleep debt and stress on screen and does not store them, so the file does not
have them for NOOP's own scores.
