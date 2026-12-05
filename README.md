# Ski Tracker ("Piste")

A free, private ski-day tracker for Android and iOS, built with Flutter. It records your day by GPS
with the screen off, works out by itself which parts were lifts and which were runs, shows the track
on a piste map, and lets a group of friends see each other on that map.

Package id `com.maxkendall.skitracker`. One codebase in `lib/`, a tiny friend-location server in
`server/`.

## Features

- **Background recording.** Android: a foreground service (type `location`) with its own Dart
  isolate owns the GPS stream and writes every fix straight to SQLite, so recording carries on when
  the app is swiped away from Recents or Android destroys the activity; reopening the app picks the
  recording up from the database. The ongoing notification shows "Recording · 6 runs · 3120 m
  vertical" and has a **Stop** button. iOS: background location updates with the blue indicator.
- **Automatic lift / run / idle detection** from altitude trend and speed (details below).
- **Stats, live and per day:** runs, top speed, vertical descent, ski distance, lifts, max altitude,
  lift vertical, time skiing / on lifts / idle, and a per-run list (vertical, distance, max and
  average speed, duration, piste name when known).
- **Map:** OpenStreetMap base + OpenSnowMap piste overlay; runs coloured by speed with a legend,
  lifts dashed grey. Tiles are stored as you view them, and *Settings → Download Three Valleys for
  offline* pre-fetches the whole area (zoom 11–16).
- **Piste names:** piste and lift lines for the Three Valleys are fetched once from OpenStreetMap
  (Overpass) and used to name each run ("Jerusalem · Biolley") and lift, with the piste colour.
- **Friends:** create a group, share the 8-character code, see everyone on the map with name, state
  (skiing / on a lift / idle) and "2 min ago". Works through patchy signal.
- **GPX export** of any day: share sheet or save to a file.
- Dark, high-contrast UI with big numbers. Everything except friends and fetching new map tiles
  works with no signal at all.

## Install

### Android (OnePlus and others)

1. Copy `app-release.apk` to the phone and open it; allow "install unknown apps" for the file manager
   or browser you used.
2. Open Ski Tracker, press **START** once and accept the location and notification prompts.
3. Open **Settings → Background recording checklist** and get every line green. The important one is
   **No battery optimisation**.
4. OnePlus / OxygenOS is aggressive about killing background apps. Also do these by hand:
   - *Settings → Apps → App management → Ski Tracker → Battery usage*: enable **Allow background
     activity** (and **Allow auto-launch** if shown).
   - *Settings → Battery → Battery optimisation*: set Ski Tracker to **Don't optimise**.
   - In Recents, long-press the Ski Tracker card (or tap ⋮) and choose **Lock**.
   - Swiping the app away from Recents is fine (the notification stays and recording continues),
     but **Force stop** ends it, and extreme power-saving mode may too.
5. Before the trip, on Wi-Fi: **Settings → Download Three Valleys for offline** and **Piste and lift
   names**.

Do a 20-minute test walk with the screen off before relying on it for a ski day.

### iPhone (sideloaded, free Apple ID)

The GitHub Actions workflow (`.github/workflows/ios.yml`) builds an **unsigned** IPA
(`SkiTracker-unsigned.ipa`, artifact `SkiTracker-unsigned-ipa`). To install it:

1. On a Mac or PC install [Sideloadly](https://sideloadly.io) or [AltStore](https://altstore.io).
2. Plug in the iPhone, pick the IPA, sign in with a (free) Apple ID. The tool re-signs the app with
   your personal certificate and installs it.
3. On the iPhone: *Settings → General → VPN & Device Management* → tap your Apple ID → **Trust**.
4. iOS 16+: *Settings → Privacy & Security → Developer Mode* → on, then restart the phone.
5. Open the app, press START, choose **Allow While Using App** and keep **Precise** on. If iOS later
   asks about background use, choose **Always Allow**.

Free Apple IDs sign for **7 days** only: re-sign with the same tool before it expires (AltStore can
refresh automatically over Wi-Fi). Re-signing keeps your recorded days as long as you don't delete
the app. A free Apple ID allows at most 3 sideloaded apps per device.

## How lift / run detection works

All of it is pure Dart in `lib/core/motion_classifier.dart` (no Flutter imports). History and the
saved day totals always come from classifying the whole stored day. While recording, the live view
uses `lib/core/incremental_analyzer.dart`: everything up to the last lift that finished more than
10 minutes ago is frozen and only the part after it is re-classified (tests check that this gives
the same result as the full pass). It runs at most every 3 s and only while the app is on screen;
the recording service refreshes its own copy every 30 s for the notification.

1. **Clean.** Drop fixes with accuracy worse than 40 m, out-of-order timestamps and "teleports"
   (implied speed above 70 m/s).
2. **Smooth altitude.** GPS altitude is noisy (±10 m wander, occasional 50–100 m spikes). Spikes are
   removed with a Hampel-style filter (a fix far from the median of the surrounding 12 s is replaced
   by the median; the tolerance grows with the trend so real steep descents are kept), then a local
   linear fit over ±10 s smooths the rest.
3. **Find lifts.** Vertical rate is measured over a ±15 s window. A climb faster than 0.35 m/s starts
   a lift candidate, and it continues until the climb has stalled below 0.10 m/s for 25 s
   (hysteresis). Candidates separated by a short gap (≤ 90 s: gondola mid-station) or by a longer
   pause without movement (≤ 5 min: the lift stopped) are merged, as long as there was no real
   descent in between. A candidate becomes a lift only if it gains ≥ 25 m, lasts ≥ 40 s, averages
   0.8–15 m/s and is reasonably straight (net displacement / path ≥ 0.7), which rejects short
   uphill skates and zig-zag hikes.
4. **Runs.** Everything between two lifts is one potential run. It counts if it descends ≥ 30 m
   (summed with a 3 m dead band so noise doesn't add up) over ≥ 100 m. So a run is "top of one lift
   to the bottom of the next", including cat tracks and short uphill bits.
5. **Idle.** Inside a run, intervals where you were not moving (net displacement under 1 m/s over a
   30 s window: lunch, waiting, lift queue) count as idle rather than skiing, and altitude drift
   during a stop is not counted as descent.
6. **Speed.** Uses the receiver's Doppler speed, median-filtered over 5 fixes and capped by what the
   positions imply, so a bad reading can't become your top speed. Top speed only counts inside runs.
7. **Lifts ridden down.** A descent is labelled a lift (shown with ↓, not counted as a run) only
   when it looks mechanical: at least 3 minutes and 80 m down at a near-constant 2.5–8.5 m/s, on a
   dead-straight line (90 % of fixes within 12 m of it), steeper than 15 %. Skiers do not hold a
   constant speed on a ruler-straight line for that long, so real runs are not at risk; a gondola
   with a bend or a mid-station slowdown is simply left as a run.
8. **Live state.** The newest segment plus a provisional rule (climbing for the last 20 s → "on a
   lift") so the display reacts before a lift is formally confirmed.

Tested against a synthetic ski day (`test/support/synthetic_day.dart`): chairlift, gondola with
mid-station, long drag lift, four runs, a 45-minute lunch mid-run, a 90 s GPS outage, a cat track, an
uphill skate, altitude wander and spikes, speed spikes and bad-accuracy fixes, across many random
seeds.

## Friend groups

- **Friends tab → Create a group** gives a code like `7KQ2-M4XD`; friends use **Join with a code**.
  No accounts. Anyone with the code can join, so share it privately.
- Your position is sent only while you are **recording**, in a group, and **Share my position** is on.
  It is sent by the recorder itself (so also with the app swiped away) from the recording's GPS
  stream: one update every 20 s, every 60 s when the battery is under 20 %. While you stand still a
  heartbeat keeps your "last seen" fresh.
- **Offline:** updates go into a small queue stored on the phone. Failed sends back off (5 s, 10 s,
  … up to 5 min). When signal returns only the newest 5 queued positions are sent and the rest are
  dropped. The Friends tab and the map show *Online* or *Offline · last synced …*.
- The friend list is refreshed every 20 s while the map or Friends tab is on screen. No two requests
  are ever sent less than 3 s apart, so a phone stays far below the server's rate limit.
  Tap a friend in the list or on the map to centre on them.
- The server keeps only the latest position and a 15-minute trail per member, forgets positions
  after 2 hours, members after 3 idle days and groups after 14 idle days. Your recorded tracks never
  leave the phone.
- Server address is editable in Settings (default `https://ski-tracker.maxkendall.com`). See
  [`server/README.md`](server/README.md) for the API and deployment.

## Project layout

```
lib/core/        pure Dart, unit tested: classifier, stats, GPX, piste matching, tile maths,
                 friends (API client, persistent queue, sync engine)
lib/data/        SQLite (sqflite) and settings (shared_preferences)
lib/services/    recorder (GPS → SQLite → sharing), its Android service and the UI's link to it,
                 friend list, tile cache + offline download, piste data
lib/ui/          screens: Track, Map, History/Day, Friends, Settings, background checklist
server/          Node 20 friend server (zero dependencies), tests, simulator
test/            Dart tests and the synthetic ski-day generator
```

## Build and test

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release        # build/app/outputs/flutter-apk/app-release.apk
node --test server/test/*.test.js
```

**Signing.** If `android/key.properties` exists (it is gitignored) the release build is signed with
that key, otherwise with the debug key so it still installs:

```properties
storeFile=/absolute/or/relative-to-android/path/to/release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

An APK signed with a different key cannot be installed over an existing one: uninstalling first
deletes recorded days, so export GPX files before switching keys.

On a low-memory machine keep `android/gradle.properties` as is (2 GB heap, no parallel workers) and
run `./gradlew --stop` in `android/` after building.

## Known limits

- **Not tested on a real phone or on snow yet.** Detection thresholds were tuned on synthetic data.
- **The swipe-away behaviour has not been verified on a device.** It is built on Android's
  documented foreground-service behaviour, but OxygenOS can still kill a process it considers
  abusive; if that happens the service restarts itself and continues the same recording with a gap.
  A **Force stop**, a reboot, or (on iOS) force-quitting the app ends recording until the app is
  reopened, which resumes the same recording if less than 6 hours have passed.
- Riding a lift **down** is recognised only in the clear-cut case (see above); otherwise it counts
  as a run.
- A recording that runs past midnight is shown whole on the live screen; History splits it by day.
- Two lifts taken back to back with less than 90 s and no descent between them count as one lift.
- A run is lift-to-lift: skiing down, hiking up and skiing again without a lift is one run.
- Altitude: Android reports height above the ellipsoid, so a fixed correction (default 51 m, right
  for the northern French Alps) is subtracted; change it in Settings elsewhere. Vertical totals are
  unaffected by this offset.
- Walking around at more than 1 m/s between lifts counts towards "skiing" time.
- Days are split at local midnight; phone time-zone changes mid-trip can move a late run to the
  neighbouring day.
- Map tiles come from the public OpenStreetMap and OpenSnowMap servers. The offline download is
  throttled (2 connections, pauses) but OSM's tile usage policy discourages bulk downloads: use it
  once, on Wi-Fi, or set another tile URL in Settings.
- The friend server has no accounts: the join code is the only secret.
- Speeds are km/h and heights metres only.
