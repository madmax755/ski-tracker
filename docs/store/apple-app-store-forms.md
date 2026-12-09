# App Store Connect forms

Lines marked `OWNER:` are facts or decisions only the account holder has; settle each one before
submitting. The answers below describe the app with the optional account and backup in it.

## App Privacy ("nutrition label")

Data collected: **Yes.** Tracking: **No.**

| Data type | Linked to the user | Purpose |
|---|---|---|
| Contact Info: Email Address | Yes (only with an account: it is the sign-in) | App Functionality |
| Precise Location | Yes (with an account, the full recorded track of each ski day is stored against it. In a friend group without an account it is not linked: a group code and a chosen name) | App Functionality |
| Coarse Location | No | App Functionality |
| Name | No (the name chosen for a group; groups do not use the account) | App Functionality |
| Other User Content (status messages, meet-up points) | No | App Functionality |
| Health & Fitness: Health | Yes (only with an account and with Apple Health switched on: the heart rate recorded during a ski day is part of that day's backup) | App Functionality |
| Health & Fitness: Fitness | OWNER: decide, see below | App Functionality |

Apple's label has one answer per data type, so a type that is linked to the user in any case is
answered Yes. None of it is used for tracking: nothing is combined with data from other companies,
and there is no advertising and no analytics.

Workouts and distance written to Apple Health stay on the device. Heart rate read from it leaves
the device in two cases only: in the backup, as above, and with a day the user uploads to Strava.

OWNER: Fitness. The answer so far was "not collected". A backed-up ski day is a record of exercise
held on the server, so "collected, linked, App Functionality" is the cautious answer; leaving it out
treats the day as location only.

OWNER: HealthKit. The earlier answer was "Health & Fitness: not collected (never sent off the
device)", which stops being true once heart rate is part of the backup. App Review guideline 5.1.3
limits what may be done with HealthKit data; read it before submitting. If you would rather keep
the old answer, heart rate has to be left out of the backup, which is a change to the app, not to
this form.

The device label stored with each sign-in is only the word "Android" or "iPhone" (`lib/services/app.dart`),
not an identifier of the device, so "Identifiers: Device ID" is not collected.

## Account deletion

Apple requires an app that lets users create an account to let them delete it from inside the app.
"Delete account" in the app does that: it removes the account, its email address and every
backed-up day from the server at once. The days on the phone stay.

In the app it is under Settings → Account (shown when signed in) → Delete account, with a question to
confirm. Say so in the review notes.

## Capabilities and purpose strings
HealthKit (read heart rate; write workouts and distance), background mode "Location updates". The
purpose strings are in `ios/Runner/Info.plist`; read them once on a device for sense.

## Review notes (paste into "Notes")

Fall Line: Ski Tracker records a ski day by GPS and tells runs from lifts.

- No account or login is needed. An account is optional and only backs up recorded days to the
  app's server: sign in with an email address and the six-digit code sent to it, no password. With
  an account, each finished ski day is uploaded and comes back on a new phone. "Delete account" in
  the app removes the account and everything stored for it at once.
- Background location: recording continues with the screen off for the whole day; this is the core
  feature. Start it with the START button on the Track tab; an explanation of location use is shown
  before the system prompt.
- HealthKit: heart rate is read to show it along recorded runs; each ski day is written as a workout.
  Heart rate leaves the device only at the user's choice: in the backup of a ski day when signed in
  to the optional account, and with a day uploaded to Strava. It is never used for advertising.
  Switch: Settings → Health.
- Friends (optional): Friends tab → Join with a code → `4XXD-1VFT` shows a demo group.
- Away from a ski area the map shows no pistes; to see them, open Map and move to Val Thorens,
  France (45.297, 6.580), or use Settings → Map → Offline maps.
- Live lift status covers the Three Valleys (France) only and is labelled unofficial.

OWNER (not for pasting): App Review normally wants a way into anything behind a sign-in. There is
no password to give them. Either say in the notes that any email address works and the code arrives
by email (the server must be sending codes during review), or give a reviewer address and code if
the server offers one.

OWNER (not for pasting): if accounts are still switched off on the default server during review, the
app shows no account feature. Say so in the notes, or switch them on first.

## Age rating
4+ (no objectionable content). "Unrestricted web access": No.

## Export compliance
Uses only standard HTTPS: exempt (`ITSAppUsesNonExemptEncryption = NO`).
