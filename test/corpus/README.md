# Real recordings

Every `<name>.gpx` here is classified by `flutter test test/corpus_test.dart`, which prints the
day (totals, then one row per lift / run / idle) and checks it against `<name>.expect.json` if
there is one. Only add tracks you may redistribute.

## Adding a day

1. In the app: History → the day → export GPX. Copy the file here, e.g. `2026-12-06-courchevel.gpx`.
2. Look at it: `dart run tool/analyze_gpx.dart test/corpus/2026-12-06-courchevel.gpx`
3. Write `2026-12-06-courchevel.expect.json` with what you actually did. Everything is optional;
   put in what you know for sure:

```json
{
  "runs": 9,
  "lifts": 10,
  "verticalM": 5200,
  "topSpeedKmh": 72,
  "maxTopSpeedKmh": 90,
  "utcOffset": "+01:00",
  "liftList": [
    {"at": "09:12", "name": "Jardin Alpin"},
    {"at": "09:40"},
    {"at": "10:05", "name": "Saulire"}
  ],
  "tolerance": {"runs": 0, "lifts": 0, "verticalPct": 10, "topSpeedKmh": 8, "minutes": 3},
  "notes": "Lunch 12:30-13:15 at the top of Vizelle. Lift 4 stopped for two minutes."
}
```

- `at` is any local time at which you were sitting on that lift (note it on the chair). If every
  entry has an `at`, the list may be partial; otherwise it must be the complete day in order
  (plain names work too: `"liftList": ["Jardin Alpin", "Saulire"]`). `runList` works the same.
- `maxTopSpeedKmh`: "I never went faster than this", when you do not know the real top speed.
- `tolerance` shows the defaults. `"pending": true` reports mismatches without failing the test
  (for a day the classifier is known to get wrong, until it is fixed).
- Names are only compared when map data is present: `dart run tool/analyze_gpx.dart <file> --fetch-map`
  saves `<name>.map.json` (lift and piste lines from OpenStreetMap). With it the report also checks
  every detected lift against the mapped lift lines; `"liftsMatchMap": true` makes that a requirement.
