# Google Play Console forms

## App content → Privacy policy
https://ski-tracker.maxkendall.com/privacy

## App content → Ads
No ads.

## App content → App access
All functionality is available without an account. For friends features, give reviewers a group
code: `4XXD-1VFT`.

## App content → Target audience
18 and over is simplest (13+ is possible; not directed at children).

## App content → Data safety

Does the app collect or share user data? **Yes.**  
Is all data encrypted in transit? **Yes** (HTTPS).  
Can users request deletion? **Yes** (leave the group; data expires; contact address).

| Data type | Collected (leaves the device) | Shared with third parties | Optional | Purpose |
|---|---|---|---|---|
| Precise location | Yes, only in a friend group with sharing on | No | Yes | App functionality |
| Approximate location | Yes (weather: area rounded to ~1 km) | No | Yes | App functionality |
| Name | Yes (the display name chosen for a group) | No | Yes | App functionality |
| Other user-generated content | Yes (status messages, meet-up points) | No | Yes | App functionality |
| Health info / Fitness info | **No** (read and written on the device only) | No | – | – |
| App activity, device IDs, diagnostics | No | No | – | – |

Notes: data processed only on the device does not count as "collected". Location sent to the friend
server is processed ephemerally in part but stored for up to 2 hours, so declare it as collected.
Other group members seeing your position is a user-initiated transfer, not "sharing" in Google's
sense.

## App content → Health apps declaration / Health Connect
- Permissions: `READ_HEART_RATE`, `WRITE_EXERCISE`, `WRITE_DISTANCE`.
- Category: Fitness and wellness → activity tracking.
- Read heart rate: "Shows the user's heart rate along their ski runs and time in heart-rate zones.
  Displayed in the app only; never transmitted."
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
