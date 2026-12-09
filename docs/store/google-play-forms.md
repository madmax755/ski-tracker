# Google Play Console forms

Lines marked `OWNER:` are facts or decisions only the account holder has; settle each one before
submitting. The answers below describe the app with the optional account and backup in it.

OWNER: accounts only appear in the app once the server has them switched on. If the default server
still has them off when you submit, the cautious course is to give these answers anyway: the
published build can do all of it from the moment the server is switched on.

## App content → Privacy policy
https://ski-tracker.maxkendall.com/privacy

## App content → Ads
No ads.

## App content → App access
Everything except the optional backup works without an account. For friends features, give
reviewers a group code: `4XXD-1VFT`.

The backup needs a sign-in: an email address and a six-digit code sent to it, no password. Google
asks for access instructions for any part of the app behind a sign-in, so choose "All or some
functionality is restricted" and describe it.

OWNER: decide how reviewers sign in. They cannot be given a password, because there is none; they can
sign in with an address of their own only if the server is sending codes when they try. If the server
offers no fixed reviewer address and code, say in the instructions that any email address works and
that the code arrives by email.

## App content → Target audience
18 and over is simplest (13+ is possible; not directed at children).

## App content → Data safety

Does the app collect or share user data? **Yes.**  
Is all data encrypted in transit? **Yes** (HTTPS).  
Can users request deletion? **Yes.** Account: "Delete account" in the app removes the account, its
email address and every backed-up day from the server at once. A backed-up day: delete it in the app
and it is deleted from the server at the next sync. Friend groups: leave the group; data expires;
contact address.

Does the app let users create an account? **Yes** (optional). Sign-in method: email address and a
one-time code, no password; pick the option for a username with other authentication (the wording in
the form may differ).

Account deletion: **in the app** ("Delete account"). Google also asks for a **web link** where a
user can ask for the account and its data to be deleted without opening the app. Play's user data
policy requires that link of any app that lets users create an account; check the wording in the
current form.

OWNER: give the account deletion URL. Nothing in the repository is published for this yet. The
privacy page now says how to delete an account, in the app or by writing to the contact address
(section "Deleting your data", anchor `#deleting-your-data`), so
`https://ski-tracker.maxkendall.com/privacy/#deleting-your-data` would do once the page is
republished, if you are willing to delete accounts on request by email as it says. A page of its own
is the alternative. Google wants the page to name the app, give the steps, and say what is deleted
and what is kept.

OWNER: the form also asks, optionally, for a link where a user can ask for some data to be deleted
without deleting the account. In the app that is deleting a day. Leave it blank or give the same
page.

| Data type | Collected (leaves the device) | Shared with third parties | Optional | Purpose |
|---|---|---|---|---|
| Precise location | Yes, in two cases: in a friend group with sharing on; and, signed in to an account, the full recorded track of each ski day, stored until the user deletes it | No | Yes | App functionality |
| Approximate location | Yes (weather: area rounded to ~1 km) | No | Yes | App functionality |
| Email address | Yes, only with an account | No | Yes | Account management |
| Name | Yes (the display name chosen for a group) | No | Yes | App functionality |
| Other user-generated content | Yes (status messages, meet-up points) | No | Yes | App functionality |
| Health info | Yes, only with an account and with Health Connect switched on: the heart rate recorded during a ski day is part of that day's backup. Workouts written to Health Connect stay on the device | No | Yes | App functionality |
| Fitness info | OWNER: decide, see below | No | – | – |
| App activity, device IDs, diagnostics | No (but see the device label below) | No | – | – |

Notes: data processed only on the device does not count as "collected". Location sent to the friend
server is processed ephemerally in part but stored for up to 2 hours, so declare it as collected.
Other group members seeing your position is a user-initiated transfer, not "sharing" in Google's
sense.

With an account, none of it is processed ephemerally: the email address and the backed-up days are
stored on the server until the user deletes them or the account. The email address is passed to the
email provider that sends the sign-in codes. A provider that only handles data on the developer's
behalf is a service provider, which Google does not count as "sharing", so "Shared" stays No.

OWNER: Fitness info. The answer so far was No. A backed-up ski day is a record of exercise held on
the server, so "Yes, only with an account, optional, App functionality" is the cautious answer; "No"
treats the day as location only.

OWNER: settle which email provider sends the codes before answering, and check that it only delivers
the messages and does not use the addresses for anything of its own. If it does, "Shared" for the
email address is Yes.

The device label stored with each sign-in is only the word "Android" or "iPhone" (`lib/services/app.dart`),
not an identifier of the device, so the last row stands.

## App content → Health apps declaration / Health Connect
- Permissions: `READ_HEART_RATE`, `WRITE_EXERCISE`, `WRITE_DISTANCE`.
- Category: Fitness and wellness → activity tracking.
- Read heart rate: "Shows the user's heart rate along their ski runs and time in heart-rate zones.
  It leaves the device in two cases only, both chosen by the user: with the optional backup account
  signed in, the heart rate recorded during a ski day is stored with that day's backup on the app's
  server; and a day the user uploads to Strava takes its heart rate with it. It is never used for
  advertising."

  OWNER: this replaces "Displayed in the app only; never transmitted", which stops being true once
  heart rate is part of the backup (and was already not true of a Strava upload). Health Connect
  data sent to a server falls under Google's Health Connect policy; read its limited-use terms
  before declaring. If you would rather keep the old declaration, heart rate has to be left out of
  the backup, which is a change to the app, not to this form.
- Write exercise and distance: "Saves each recorded ski day to Health Connect as a workout so it
  appears with the user's other activity."

## App content → Location permissions (background location)
- Core feature: "Recording a ski day (runs, lifts, speed, distance) while the phone is in a pocket
  with the screen off, and restarting the recording if the system interrupts it."
- Why background is needed: "A ski day is recorded for hours with the app not in view. Without
  background access the track would have gaps whenever the screen is off."
- Video (30 s or less): open the app → press Start → the in-app "Your location" disclosure →
  Continue → system prompt → recording screen with the ongoing notification → Settings checklist →
  "Allow location all the time".
  Recorded take (Android 14 emulator, mock GPS at Les Menuires, 24 s, 720x1600):
  `/workspace/ski-tracker-dist/store/play-location-video.mp4` (not in the repo). Google needs a link,
  so upload it as an unlisted YouTube video and paste the URL here.

## App content → Foreground service
Type: location. "Continuous GPS recording of a ski day, started by the user with the Start button
and shown in an ongoing notification until they stop it."

## Content rating questionnaire
Category: utility / other. No violence, no user-to-user free communication beyond short status
messages within a private group (answer yes to "users can interact" and "shares location with other
users").
