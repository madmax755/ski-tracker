# Fall Line: Ski Tracker

A free, private ski-day tracker for Android and iOS, built with Flutter. It records your day by GPS
with the screen off, works out by itself which parts were lifts and which were runs, shows the track
on a piste map it draws itself, and lets a group of friends see each other on that map.

Package id `com.maxkendall.skitracker`. One codebase in `lib/`, a small server for friend groups and
optional accounts in `server/`.

## Features

- **Background recording.** Android: a foreground service (type `location`) with its own Dart
  isolate owns the GPS stream and writes every fix straight to SQLite, so recording carries on when
  the app is swiped away from Recents or Android destroys the activity; reopening the app picks the
  recording up from the database. The ongoing notification shows "Recording · 6 runs · 3120 m
  vertical" and has a **Stop** button. iOS: background location updates with the blue indicator.
  Each fix also stores barometric pressure (where the phone has a barometer) and GPS accuracy.
- **Automatic lift / run / idle detection** from altitude trend, speed and, where the area's piste
  data is saved, the mapped lift lines. See [docs/detection.md](docs/detection.md).
- **Track screen:** a ready panel that agrees with the background checklist, live speed and state,
  the run or lift in progress (with the piste name), today's totals, the mountain forecast, and a
  hold-to-stop button sized for gloves.
- **Nearly at the top:** on a mapped lift, a notification with a buzz of its own a minute before
  the top station (two long beats) and again at half a minute (four quick ones), felt with the
  phone in a pocket and the screen off, and repeated by a watch. A chime can be switched on as
  well. Given by the recorder itself, so it works with the app swiped away. Settings → *On the
  lift* has the switches and a **Try it** row.
- **Map:** pistes and lifts are drawn from OpenStreetMap vector data (difficulty colours, lift
  types, names), over an OSM base map in three styles (Night, Snow, Classic) with relief shading.
  Your track is coloured by speed; tap a run, a lift or a piste for its card. Follow-me, "show
  everyone", and a "use saved maps only" switch for roaming.
- **Offline maps for any resort:** frame an area, or find ski areas near the view, and save its
  base map, relief, pistes and lifts. Tiles are also stored as you view them.
- **The day, afterwards:** a hero with the day's numbers, an altitude profile with a timeline you
  can scrub (the map follows), run cards with speed and altitude profiles, a full-screen map that
  steps through runs, and a share picture with no map or place names on it.
- **History:** season totals with a cumulative chart against last season, personal bests, days by
  month. **Import GPX** brings in days recorded elsewhere, or this app's own export after a
  reinstall; nothing already stored is changed.
- **Friends:** create a group, invite with a link, a code or a QR code. See where everyone is in
  words ("Skiing Jerusalem (red)", "On Masse 1"), how far and which way, today's leaderboard, a
  shared meet-up point with a time, and one-tap statuses ("Lunch", "Last run"). Friends, their
  trails and the meet-up pin are on the map. Works through patchy signal.
- **Mountain conditions** (Open-Meteo): temperature and wind chill at the top and the base, wind at
  summit height, fresh and expected snow, an hourly strip. For the Three Valleys only so far; the
  card names its place and is not shown to someone known to be elsewhere.
- **Send to Strava** (a day's menu): the day as one Alpine Ski or Snowboard activity, named
  "Les Menuires · 12 runs · 6,480 m", lifts in, barometer heights and heart rate when there are
  some. One tap once a Strava account is connected in Settings (needs the server's optional Strava
  set-up, server/README.md); otherwise a ready file for strava.com/upload/select.
- **Your data:** GPX export per day, **Export all days** as one zip, and **Share diagnostics**, a
  text log of what the recorder did. Recorded days stay on the phone unless you export them, send
  one to Strava or sign in to an account. Settings → About → *What leaves this phone* lists every
  server the app talks to and what each request tells it.
- **Optional account and backup:** nothing needs an account. Signing in (an email address and a
  six-digit code sent to it, no password) backs each finished ski day up to the server, and a new
  or reinstalled phone that signs in gets the days back. Only on a server that has accounts
  switched on. See [Accounts and backup](#accounts-and-backup).
- **Raw GPS as well (Android):** beside each recording the app keeps the satellite receiver's own
  fixes (Android's GPS provider, one a second) and the fused fixes exactly as they were delivered,
  for 30 days. A day's menu → **Export GPS comparison** shares one zip: the day's GPX, both
  sources as CSV and the diagnostics. The recording takes one thing from them: its altitude, on
  a phone whose fused altitude is caught stuck (the very same number fix after fix while the
  receiver's climbs or falls; seen on a OnePlus without a barometer, where it doubled a day's
  runs and vertical). On any other phone the recording is what it was. `tool/compare_gnss.dart`
  reads the CSV of an export. Switch: Settings → Advanced → *Record raw GPS as well*.
- A first-run introduction (never shown to an existing install) and a background-recording
  checklist with steps for the phone in hand (OnePlus/Oppo/Realme, Xiaomi, Samsung, Huawei/Honor,
  generic Android, iPhone).
- Dark, high-contrast UI with big numbers. Everything except friends, the forecast, the optional
  backup and fetching new map data works with no signal at all.

## Install

Builds are published as **GitHub Releases** of this repo (also reachable from the GitHub mobile app:
repo → *Releases*). Since v1.2.3 (9 Dec 2026) a release has these files:

| File | For |
| --- | --- |
| `ski-tracker-X.Y.Z.aab` | Google Play only (an app bundle; it cannot be installed directly). See [Google Play internal testing](#google-play-internal-testing). |
| `ski-tracker-X.Y.Z-ios-unsigned.ipa` | iPhone, after re-signing (below). Added by the iOS release workflow when it runs for the release. |

No APKs are built any more: on Android the app is installed from Google Play, where CI uploads each
release to the internal testing track. The AAB is signed with the release key. A Build run also
leaves the signed AAB as a workflow artifact (*Actions* → the run → *Artifacts*). Releases up to
v1.2.2 also carry `ski-tracker-X.Y.Z-arm64.apk` and `ski-tracker-X.Y.Z-universal.apk`, signed with
the same key.

### Android (OnePlus and others)

1. Install Fall Line from Google Play; updates come from there. A phone that still has an APK from
   a Release up to v1.2.2 cannot be updated from Play: Google signs what Play delivers with its own
   key (see [Google Play internal testing](#google-play-internal-testing)), so the APK has to be
   uninstalled first, and **uninstalling deletes the recorded days**. Run **Settings → Export all
   days** before that and bring the days back afterwards with **Import GPX**. An APK you build
   yourself (see [Build and test](#build-and-test)) installs over an existing one only if it is
   signed with the same key, and an arm64 APK must be updated with an arm64 one, not the universal
   one: Flutter's split-per-abi build numbers the arm64 versionCode as `2 × 1000 + build` (1.0.3 is
   12003, 1.0.4 is 12004) while the universal APK is just `build` (10003 / 10004), so Android sees
   the universal APK as older than the arm64 one already installed and refuses it.
2. Open Fall Line. A new install walks through a short introduction; an existing one goes
   straight to the Track screen.
3. Open **Settings → Background recording** and work through the checklist until it says
   **Ready**. It checks what it can (location, precise location, notification, battery
   optimisation) and lists the settings that have to be changed by hand on your make of phone. On
   OnePlus / OxygenOS those are *Allow background activity*, *Don't optimise* and locking the app
   in Recents.
4. Swiping the app away from Recents is fine (the notification stays and recording continues), but
   **Force stop** ends it, and extreme power-saving mode may too.
5. Before the trip, on Wi-Fi: **Settings → Offline maps**, frame your resort and download it. Check
   that the saved area lists pistes and lifts.
6. After an update, run **Settings → Export all days** once and keep the zip somewhere else. Unless
   you are signed in to an account (see [Accounts and backup](#accounts-and-backup)) it is the only
   copy of your days outside the phone (Android's cloud backup stops working once the app's data
   passes 25 MB, about a week of skiing).

Do a 20-minute test walk with the screen off before relying on it for a ski day.

### iPhone (SideStore)

Each GitHub Release includes an unsigned IPA. Because this repo is private, SideStore cannot
download it from GitHub, so each version tag also publishes the IPA and an [AltStore / SideStore
source](https://faq.altstore.io/developers/make-a-source) to:

- Source: `https://ski-tracker.maxkendall.com/ios/source.json`
- IPA: `https://ski-tracker.maxkendall.com/ios/ski-tracker-X.Y.Z.ipa`
- Deep link: `sidestore://source?url=https://ski-tracker.maxkendall.com/ios/source.json`

The source lists `bundleIdentifier` `com.maxkendall.skitracker`, which is the IPA's
`CFBundleIdentifier`. SideStore re-signs with your Apple ID and may append a Team ID suffix to the
*installed* bundle id; leave the source as it is.

**One-time, from a Linux PC** (Impactor, iloader, or AltServer-Linux): plug the iPhone in over USB,
trust the computer, install [SideStore](https://sidestore.io), and finish SideStore's pairing /
VPN (StosVPN) setup. Then on the phone: *Settings → General → VPN & Device Management* → trust
your Apple ID, and on iOS 16+ turn on *Settings → Privacy & Security → Developer Mode* and restart.

**Add the source once:** in SideStore, add
`https://ski-tracker.maxkendall.com/ios/source.json` (or open the `sidestore://` link above while
SideStore is already installed). Install Fall Line: Ski Tracker from that source.

**Updates:** after a Release is published (automatically from `main`, or from a version tag), SideStore shows an Update button. One tap, no PC.
SideStore also re-signs the app every 7 days on the phone. Do not delete the app to update — that
wipes recorded days. A free Apple ID allows at most three sideloaded apps (SideStore counts as one).

**Permissions, or recording stops when the phone is locked:** open Fall Line, press START, choose
**Allow While Using App** and keep **Precise** on. When iOS asks about background use, choose
**Change to Always Allow** (or *Settings → Fall Line → Location → Always*, Precise on). Always
is required for recording in a pocket and for sharing your position with a ski group.

## How lift / run detection works

In short: clean the fixes, smooth the altitude, find lifts by their climb and (with saved piste
data) by the mapped lift lines, call what lies between two lifts a run if it really descends, and
count standing still inside a run as idle. The steps, the thresholds, an evaluation against twelve
real ski days with 200 map-proven lift rides, and the known limits are in
[docs/detection.md](docs/detection.md).

To look at a recording yourself:

```sh
dart run tool/analyze_gpx.dart day.gpx            # lifts, runs, gaps, suspicious spots
dart run tool/analyze_gpx.dart day.gpx --json     # the same for scripts
```

`test/corpus/README.md` says how to add a real day with what really happened (`<name>.expect.json`)
so it is checked on every test run.

## Friend groups

- **Friends tab → Create a group** gives a code like `7KQ2-M4XD` and an invite link; friends tap the
  link, scan the QR code or use **Join with a code**. No account is needed, and a group does not use
  one. Anyone with the code can join, so share it privately.
- Your position is sent only while you are **recording**, in a group, and **Share my position** is on.
  It is sent by the recorder itself (so also with the app swiped away) from the recording's GPS
  stream: one update every 20 s, every 60 s when the battery is under 20 %. While you stand still a
  heartbeat keeps your "last seen" fresh. Each update carries your day so far (runs, vertical,
  distance, top speed) for the leaderboard.
- **Meet-up point:** anyone in the group can set one (where they are, a lift or piste by name, or a
  pin on the map) with an optional time; everyone sees it with distance, direction and countdown.
- **Offline:** updates go into a small queue stored on the phone. Failed sends back off (5 s, 10 s,
  … up to 5 min). When signal returns only the newest 5 queued positions are sent and the rest are
  dropped. The Friends tab and the map say when the list is stale.
- The friend list is refreshed every 20 s while the map or Friends tab is on screen. No two requests
  are ever sent less than 3 s apart, so a phone stays far below the server's rate limit.
- The server keeps only the latest position, a short trail, the day's totals, a status and the
  meet-up point per group; it forgets positions after 2 hours, members after 3 idle days and groups
  after 14 idle days. A group never receives your recorded tracks; they leave the phone only if
  you export them, send a day to Strava or sign in to an account (below).
- An older server keeps working with a newer app and the other way round: features the server does
  not have are simply not shown.
- Server address is under Settings → Advanced (default `https://ski-tracker.maxkendall.com`). See
  [`server/README.md`](server/README.md) for the API and deployment (copy `server.js` and restart;
  no migration).

## Accounts and backup

- **Optional.** Nothing the app does needs an account: recording, history, maps and friend groups
  work as before without one. An account does one thing: it backs your recorded days up to the
  server, so that a new or reinstalled phone gets them back.
- **Off unless the server has it switched on.** Sign-in codes go out by email, so whoever runs the
  server has to give it an SMTP provider and switch accounts on (see
  [`server/README.md`](server/README.md)). On a server without that, the app shows no account
  feature. The server is the one used for friend groups (Settings → Advanced, default
  `https://ski-tracker.maxkendall.com`), and it can be self-hosted.
- **Signing in:** an email address and a six-digit code sent to it. No password. The address is
  used only to send the codes.
- **What is sent:** while you are signed in, each finished ski day: the full GPS track of the day
  (positions, times, altitude, speed, accuracy, and barometer and heart-rate readings where
  recorded), gzip-compressed, one file per calendar day. Nothing else: no settings, piste ratings,
  saved places or maps.
- **What the server keeps:** the email address, when the account was made and last seen, a hashed
  session token per signed-in phone with an optional device label, and the day files. A sign-in
  code lives in memory for 10 minutes and is never written to disk. Sessions unused for 400 days
  expire. Backed-up days are kept until you delete them or the account.
- **Deleting:** a day deleted in the app is deleted from the server at the next sync. **Delete
  account** in the app removes the account and every stored day from the server at once; the days
  on the phone stay.
- Friend groups are separate and unchanged: joined by code, positions only while recording.

The privacy policy is [docs/privacy-policy.md](docs/privacy-policy.md).

## Project layout

```
lib/core/        pure Dart, unit tested: classifier, lift lines, stats, season, GPX in and out,
                 piste data and matching, tile maths, geoid, weather, friends (API client,
                 persistent queue, sync engine, whereabouts, leaderboard, invites), account
                 (account/: sign-in and the backup of recorded days)
lib/data/        SQLite (sqflite, schema v5) and settings (shared_preferences)
lib/services/    recorder (GPS → SQLite → sharing), its Android service and the UI's link to it,
                 barometer, diagnostics log, export, friends, tile cache, offline regions,
                 piste data, weather, the lift warnings' notifications, the account and its
                 backup (account_service.dart)
lib/ui/design/   the design system: tokens, panels, stats, buttons, rows, sheets, motion, haptics
lib/ui/          screens: Track, Map (map/), History and Day (history/, day/), Friends (friends/),
                 Settings (settings/), background checklist (setup/), introduction (onboarding/),
                 the account and backup screens
packages/raw_gnss/  Android-only plugin: the fixes of LocationManager's GPS provider as a stream
server/          Node 20 server for friend groups and optional accounts (zero dependencies),
                 tests, simulator
docs/            how detection works and how it was evaluated, the privacy policy (and its
                 public page, privacy/), store listing and form answers (store/)
tool/            analyze_gpx.dart (inspect a recording), shots.sh (render every screen),
                 make_lift_sounds.py (the lift warnings' chimes)
test/            Dart tests, the synthetic ski-day generator, screenshot tests (test/shots/)
```

## Build and test

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi   # build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
flutter build apk --release                   # build/app/outputs/flutter-apk/app-release.apk (universal)
# Play AAB: versionCode must be 2000 + (X×10000+Y×100+Z), e.g. v1.0.4 → 12004
flutter build appbundle --release --build-name=1.0.4 --build-number=12004
node --test server/test/*.test.js
```

Since 8 Dec 2026, pushes to `main` or a `claude/**` branch and pull requests only run tests, in
the **Tests** workflow (`.github/workflows/tests.yml`): `flutter analyze`, `flutter test` and the
server tests. Docs-only changes (`docs/`, `*.md`) skip it, and a newer push to the same branch or
pull request cancels the older test run. Builds and releases only happen when asked.

CI: the Flutter and server tests, and the Android release builds, run on self-hosted runners on the `action-runner` box (`ski-tracker-linux`), which do not use GitHub-hosted minutes. The iOS IPA builds on GitHub's macOS runners, only for releases. Server deploys and the SideStore source publish stay on server1. See [server/README-infra.md](server/README-infra.md).

**Releases (manual).** To cut a release, run the **Build** workflow (`.github/workflows/ios.yml`):

```sh
gh workflow run ios.yml -R madmax755/ski-tracker --ref main            # next patch version, e.g. v1.0.12 -> v1.0.13
gh workflow run ios.yml -R madmax755/ski-tracker --ref main -f tag=v1.0.13   # a specific version
```

With the tag left blank it publishes the next patch version after the latest `vX.Y.Z` tag, exactly
what an app-changing merge into `main` used to publish. Build runs no tests (they are the Tests
workflow's job, which `main` requires) and, since 9 Dec 2026, builds no APKs. It builds the signed
Play AAB (using the repo signing secrets), creates the GitHub Release with it, and uploads the AAB
to the Google Play internal track once `PLAY_SERVICE_ACCOUNT_JSON` is set. It then starts the
separate **iOS release** workflow, which builds the unsigned IPA on macOS, attaches it to the Release and updates the SideStore source at
`https://ski-tracker.maxkendall.com/ios/source.json`.

Publishing a GitHub Release yourself (GitHub UI or `gh release create v1.0.13`) also starts Build
for that tag. Build adds the AAB to that Release without changing its title or notes,
and starts the iOS release for it. The tag must be `vX.Y.Z`. Pushing a bare tag no longer builds
anything.

Claude Code web sessions can only push to a `claude/**` branch. After that branch's Tests run
goes green, GitHub merges it into `main` (fast-forward when it can, otherwise a merge
commit; never a force), and deploys the server if `server/` changed. It does not publish a
Release. If the branch conflicts with `main`, the merge is skipped and an ntfy alert is sent instead.

**Version numbers.** CI builds `vX.Y.Z` as build name `X.Y.Z` and build number
`X×10000 + Y×100 + Z` (v1.0.4 → 10004). Flutter then sets the arm64 versionCode to
`2 × 1000 + build number` (12004) and the universal APK to the build number alone (10004).
The Play AAB is built with `--build-number=2000 + build number`, so its versionCode matches the
arm64 APK's (12004) and is never lower than any APK of the same release. Releases stamp this at build time from the release tag (the next patch tag for a blank manual run); they do not bump
`pubspec.yaml`. `tool/ci_version.sh` still accepts a `vX.Y.Z` tag or, for local builds, the
`version:` line in `pubspec.yaml` (which may lag the latest Release). Minor
and patch must stay below 100 and each release must be a higher version than the last, or
Android refuses the update.

**Screens without a phone.** `tool/shots.sh <out-dir> [test-file...]` renders every screen in its
main states to PNG files (412×892 at 2x, plus small-phone and large-text variants) from the tests
in `test/shots/`. Set `TILE_DIR` to a folder of map tiles (`base/z/x/y.png`) for real map
backgrounds. Look at them before and after changing a screen.

**Signing.** If `android/key.properties` exists (it is gitignored) the release build is signed with
that key, otherwise with the debug key so it still installs:

```properties
storeFile=/absolute/or/relative-to-android/path/to/release.jks
storePassword=...
keyAlias=...
keyPassword=...
```

CI signs with the same key from the repository secrets `ANDROID_KEYSTORE_BASE64` (the `.jks`
file, `base64 -w0 release.jks`), `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and
`ANDROID_KEY_PASSWORD`: it writes `android/upload-keystore.jks` and `android/key.properties` for the
build and deletes them afterwards. Without the secrets a Build run still builds the AAB, but with
the debug key, and does not upload it; a release run fails instead.

An APK signed with a different key cannot be installed over an existing one: uninstalling first
deletes recorded days, so export GPX files before switching keys.

### Google Play internal testing

CI builds a signed Play app bundle (`ski-tracker-X.Y.Z.aab`, versionCode `2000 + build number`,
so v1.0.4 → 12004) on every run, attaches it to each GitHub Release, and on a release run (the same
conditions as the GitHub Release and SideStore publish) uploads it to the **internal** track of
`com.maxkendall.skitracker` with status *completed*, using
[r0adkll/upload-google-play](https://github.com/r0adkll/upload-google-play) (the job *Google Play
internal track*). If the repo secret `PLAY_SERVICE_ACCOUNT_JSON` is missing or empty that job
skips the upload with a notice and stays green; if the secret is set and the upload fails, the job
fails.

**Signing key.** The AAB is signed with the same release key as the APKs (the four
`ANDROID_KEY*` secrets above). That key is the Play **upload key**; do not rotate it or create a
second one, or sideloaded installs and Play builds stop matching. Its certificate SHA-256 is

```
AE:24:C3:6A:3C:02:D3:E3:64:E3:0A:1A:C5:EE:B5:92:5C:FB:C2:C6:C0:6A:7E:05:E3:48:A9:5D:F2:37:0C:63
```

which must equal the *Upload key certificate* SHA-256 in Play Console → the app → *Test and
release → App integrity → App signing*. Check a keystore with
`keytool -list -v -keystore release.jks -alias skitracker` (it asks for the password). With Play App
Signing, Google re-signs what it delivers with its own app-signing key, so installs from Play
cannot update a sideloaded APK (or the other way round) without uninstalling, which deletes
recorded days; export them first.

**One-time setup:**

1. **Upload the first AAB by hand.** The Play API cannot create an app or its first release. Create
   the app in Play Console, take `ski-tracker-X.Y.Z.aab` from a GitHub Release (or the
   `ski-tracker-android-aab` artifact), and upload it under *Test and release → Testing → Internal
   testing → Create new release*. Accept Play App Signing, check the upload-key fingerprint above,
   add testers and roll the release out. Later releases can be uploaded by CI; each needs a higher
   versionCode, which every new tag gives.
2. **Create a service account.** In [Google Cloud Console](https://console.cloud.google.com/)
   pick or create a project, enable the **Google Play Android Developer API** (*APIs & Services →
   Library*), then *IAM & Admin → Service accounts → Create service account* (no Cloud roles are
   needed). On the new account, *Keys → Add key → Create new key → JSON* downloads the key file.
   Keep it out of this repo.
3. **Invite it in Play Console.** *Users and permissions → Invite new users*, enter the service
   account's email (`…@….iam.gserviceaccount.com`), add **app permissions** for Fall Line: Ski Tracker only,
   and grant *Release apps to testing tracks* (plus *View app information*). Send the invite; it
   is accepted at once. New permissions can take a while to work.
4. **Store the key as a secret.** In GitHub: *Settings → Secrets and variables → Actions → New
   repository secret*, name `PLAY_SERVICE_ACCOUNT_JSON`, value the whole JSON file. Or
   `gh secret set PLAY_SERVICE_ACCOUNT_JSON < key.json`. Then delete the local copy of the file.

The next release run uploads to the internal track. To see it working sooner, *Actions → Build →
Run workflow* with a new `vX.Y.Z` tag.

On a low-memory machine keep `android/gradle.properties` as is (2 GB heap, no parallel workers) and
run `./gradlew --stop` in `android/` after building.

## Known limits

- **Built on CI for both platforms, used on a phone very little.** The barometer, the diagnostics
  log, the vector map, offline areas, the friends features and GPX import have tests but have not
  been through a ski day yet.
- **Detection** is checked against synthetic days and twelve public recordings from other devices;
  none of them is from this app. The first day recorded by the app itself is in `test/corpus/`
  (Les Menuires, 9 Dec 2026), with what was really ridden beside it. The limits that remain (gentle gondolas ridden down, lifts under
  25 m of gain away from a mapped line, two lifts back to back) are listed in
  [docs/detection.md](docs/detection.md).
- **Raw GPS has run on one phone** (a OnePlus on Android 17, one morning): there the receiver's
  altitude was sound all morning and the fused one wrong a third of the time, and the choice
  between them is made from that one phone's evidence. A fused altitude that is wrong without
  ever repeating itself is not caught. Days recorded before this keep the altitudes they were
  stored with. Raw GPS adds about 5 to 10 MB to the database per ski day (dropped after 30
  days), which brings Android's 25 MB backup limit closer.
- **The notification and the screen can count differently** for a while when an area's piste data
  is saved during a recording: the screen uses the lift lines at once, the recording service from
  its next start. Stored totals always come from the full classification.
- **The lift warnings have not been felt on a lift yet.** When they come is tested against drawn
  rides; the notifications themselves (the buzz patterns, the chime, an iPhone in a pocket) only
  on paper. They need the area's piste data saved and the lift on it, are for the top of the whole
  lift (a mid-station passes without one), and follow the phone's own rules: nothing on silent or
  in Do Not Disturb unless the phone lets alarms through. An iPhone chooses the buzz itself, so
  there the two warnings feel alike and differ in the chime and the words. Each one is written to
  the diagnostics log with what it was worked out from.
- **The swipe-away behaviour depends on the phone.** It is built on Android's documented
  foreground-service behaviour, but OxygenOS and others can still kill a process; if that happens
  the service restarts itself and continues the same recording with a gap, and the diagnostics log
  says so. A **Force stop**, a reboot, or (on iOS) force-quitting the app ends recording until the
  app is reopened, which resumes the same recording if less than 6 hours have passed.
- A recording that runs past midnight is shown whole on the live screen; History splits it by day.
- A run is lift-to-lift: skiing down, hiking up and skiing again without a lift is one run.
- Altitude: Android reports height above the ellipsoid; the app subtracts the geoid height for
  where you are (EGM96, chosen once per recording). A fixed value can be set under Settings →
  Advanced. Vertical totals are unaffected.
- Walking around at more than 1 m/s between lifts counts towards "skiing" time.
- Days are split at local midnight; phone time-zone changes mid-trip can move a late run to the
  neighbouring day.
- **Map tiles** come from the public OpenStreetMap servers. Their tile usage policy does not allow
  bulk downloading for offline use, which is what saving an area does for the base map; downloads
  are throttled to about 2 requests a second and capped at 4000 tiles, but a block would affect
  every install. `allowBulkBaseTilesFromOsm` in `lib/services/offline_regions.dart` turns the
  base-map part off (pistes, lifts and relief are still saved), and Settings → Advanced takes
  another tile URL. Relief comes from the Mapzen Terrain Tiles on AWS Open Data, piste data from
  Overpass.
- Piste colours follow the European convention (green, blue, red, black).
- The mountain forecast covers the Three Valleys only.
- Friend groups do not use accounts: the join code is the only secret.
- **Accounts and backup** exist only on a server that has them switched on. The backup holds
  recorded days and nothing else: settings, piste ratings, saved places and offline maps are not in
  it. There is no password, so signing in needs the email to arrive.
- Speeds and distances are km/h and km, or mph and miles (Settings → *Miles and mph*). Heights are
  metres only.
