# App Store Connect forms

## App Privacy ("nutrition label")

Data collected: **Yes.** Tracking: **No.**

| Data type | Linked to the user | Purpose |
|---|---|---|
| Precise Location | No (no account; a group code and a chosen name) | App Functionality |
| Coarse Location | No | App Functionality |
| Name | No | App Functionality |
| Other User Content (status messages, meet-up points) | No | App Functionality |

Health & Fitness: **not collected** (HealthKit data is read and written on the device only and is
never sent off it).

## Capabilities and purpose strings
HealthKit (read heart rate; write workouts and distance), background mode "Location updates". The
purpose strings are in `ios/Runner/Info.plist`; read them once on a device for sense.

## Review notes (paste into "Notes")

Fall Line: Ski Tracker records a ski day by GPS and tells runs from lifts.

- No account or login is needed.
- Background location: recording continues with the screen off for the whole day; this is the core
  feature. Start it with the START button on the Track tab; an explanation of location use is shown
  before the system prompt.
- HealthKit: heart rate is read to show it along recorded runs; each ski day is written as a workout.
  Health data never leaves the device. Switch: Settings → Health.
- Friends (optional): Friends tab → Join with a code → `4XXD-1VFT` shows a demo group.
- Away from a ski area the map shows no pistes; to see them, open Map and move to Val Thorens,
  France (45.297, 6.580), or use Settings → Map → Offline maps.
- Live lift status covers the Three Valleys (France) only and is labelled unofficial.

## Age rating
4+ (no objectionable content). "Unrestricted web access": No.

## Export compliance
Uses only standard HTTPS: exempt (`ITSAppUsesNonExemptEncryption = NO`).
