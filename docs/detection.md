# How lift / run detection works

All of it is pure Dart under `lib/core` (no Flutter imports): `motion_classifier.dart` turns the
fixes of a recording into lifts, runs and idle time, and `lift_lines.dart` adds the lift lines of
the map when the area's piste data is loaded. History and the saved day totals come from
classifying the whole stored day. While recording, `incremental_analyzer.dart` keeps everything up
to the last settled lift frozen and re-classifies only what came after it; tests check that this
gives the same result as the full pass, with and without lift lines.

## The steps

1. **Clean.** Drop fixes with accuracy worse than 40 m, out-of-order timestamps and "teleports"
   (implied speed above 70 m/s).
2. **Smooth altitude.** GPS altitude is noisy (±10 m wander, occasional 50–100 m spikes). Spikes
   are removed with a Hampel-style filter (a fix far from the median of the surrounding 12 s is
   replaced by the median; the tolerance grows with the trend so real steep descents are kept),
   then a local linear fit over ±10 s smooths the rest.
3. **Find lifts by their climb.** Vertical rate is measured over a ±15 s window. A climb faster
   than 0.35 m/s starts a lift candidate, and it continues until the climb has stalled below
   0.10 m/s for 25 s. A hole in the recording (a cabin without sky, a watch that pauses on lifts)
   is judged as one step by its own average climb and speed. Candidates are merged when they are
   separated by a short gap (≤ 90 s: a mid-station), by a longer pause without movement (≤ 5 min:
   the lift stopped), or by a flat or dipping stretch of up to 5 min on one straight line (a cable
   over a ridge, a drag lift across a plateau), as long as there was no real descent in between.
   A candidate becomes a lift only if it gains ≥ 25 m, lasts ≥ 40 s, averages 0.8–15 m/s and is
   reasonably straight (net displacement / path ≥ 0.7), which rejects uphill skates and zig-zag
   hikes.
4. **Find lifts by their line** (only with map data, see below). A stretch of track that rides a
   mapped lift line is a lift from station to station, whatever it climbs, and takes the line's
   name.
5. **Runs.** Everything between two lifts is one potential run. It counts if it descends ≥ 30 m
   (summed with a 3 m dead band so noise doesn't add up) over ≥ 100 m. So a run is "top of one
   lift to the bottom of the next", including cat tracks and short uphill bits.
6. **Idle.** Inside a run, intervals where you were not moving (net displacement under 1 m/s over
   a 30 s window: lunch, waiting, lift queue) count as idle rather than skiing, and altitude drift
   during a stop is not counted as descent.
7. **Speed.** The receiver's Doppler speed (or, in an imported GPX, the speed the positions
   imply), each reading held between the two beside it and capped by what the positions around
   it say. The fastest second of a run stands if it is within 1.5 m/s of both its neighbours:
   speed rises to a peak and falls from it, a wild reading does not. The receiver's speed is the
   speed over the map; the app shows speed along the slope (`analysisVersion` 8), which on a
   20° pitch is 6 % more. The slope at a fix is read from the altitudes of the three fixes
   before and after it, two ways (the middle one of the six steps, and the middle one of the
   slopes between every two of the seven fixes), and the gentler answer is used: an altitude
   that sticks and then jumps, a single wild altitude, or fixes too slow or sparse to say
   (under 20 m of ground between them) add nothing, and the slope is never taken as steeper
   than 40°. On top of
   that an energy bound that needs no reported accuracy: against every fix 10–30 s earlier, the
   speed now cannot exceed the speed then plus a free fall through the height lost since (with
   10 m of slack). An honest 90 km/h is far inside that; a position that jumps half a kilometre
   while you stand at the restaurant is not. Top speed only counts inside runs.
8. **Lifts ridden down, without a map.** A descent is labelled a lift (shown with ↓, not counted
   as a run) only when it looks mechanical: at least 3 minutes and 80 m down at a near-constant
   2.5–8.5 m/s, on a dead-straight line (90 % of fixes within 12 m of it), steeper than 15 %.
9. **Live state.** The newest segment plus a provisional rule (climbing for the last 20 s → "on a
   lift") so the display reacts before a lift is formally confirmed.

## With the lift lines of the map

The piste data saved with an area (Offline maps) contains every lift as a line.
`LiftLines` indexes them; given to `MotionClassifier.analyze(points, lines: …)` or to
`IncrementalAnalyzer`, they are used as follows. Without them, or on a track that never comes
within 40 m of a lift line, the result is exactly what steps 1–9 give.

**A pass** is a stretch of track that stays within 40 m of one line and travels along it in one
direction. It ends when the track turns back by more than 50 m, leaves the line for more than
3 min, or makes no progress for 5 min; a hole in the recording of up to 30 min between two fixes
on the line is bridged. The ends are trimmed to where the rider actually moves along the line
(0.75 m/s over 20 s), which leaves out the queue and the stand-around at the top.

**The rule that tells a ride from a ski descent.** A pass is a ride when it covers at least
150 m of the line in at least 40 s, at 0.7 m/s or more on average, and no faster than a lift of
that kind runs (drag lifts 5.5 m/s, chairs 6.5, gondolas 10, cable cars and funiculars 15), and

- **it climbs** (15 m or more) over at least a quarter of the line: nobody travels along a lift
  line uphill at lift speed without sitting on the lift; or
- **it does not climb**, but looks like a machine and not like a skier on the piste underneath:
  it covers at least 90 % of the line, station to station; 90 % of the fixes stay within 8 m of
  the track's own typical offset from the line (a cabin runs parallel to the line even where the
  map is off; a skier wanders); at least three quarters of it is recorded with fixes no more
  than 10 s apart, so that the wander can be judged at all; and on a lift without cabins (drag
  lifts, chairs) it does not go down a slope steeper than 5 %. Nobody rides a platter downhill,
  but pistes run under chairs and along tow tracks all the time.

Skiing down under or beside a line therefore never becomes a lift by its direction alone: going
down, a pass has to be the whole line, laterally still, densely recorded, slow enough and in a
cabin.

**Sections and neighbours.** Lifts mapped in sections are one lift when the next pass starts
within 5 min, goes the same way (both climbing or both not), and the two lines end at the same
station (within 10 m; sections share a point on the map). Two different lifts taken one after
the other have their stations apart (17 m or more in the test days) and stay two lifts.

**Climb and line together.** The classifier walks forward one lift at a time. At each point it
has the next climb (step 3) and the next ride. If the climb ends before the ride begins, the
climb is a lift as before (an unmapped lift). Otherwise the ride is the lift, from where the pass
starts to where it ends: flat lead-ins and tails, bends at angle stations, stoppages short of
the top and rides that climb less than 25 m are all inside it. A climb that overlaps the ride
and sticks out by less than the smoothing blurs (35 s), or by a stretch that would be a lift in
its own right, is added to it; the lift is named after the line when the ride makes up at least
half of it. `Segment.name` set this way is left alone by `PisteIndex.label`, which still names
runs and the lifts found by their climb.

**Live.** `IncrementalAnalyzer` takes the same lines. A lift is frozen only once nothing on any
line can still change it: every pass that began before the lift's end (or within 5 min after
it, where a next section could start) must be over. A lift ridden down is first shown as a run
and turns into a lift when the pass reaches 90 % of its line; the result at every moment is the
same as a full classification of the fixes so far. Setting the lines in the middle of a
recording re-classifies it once from the start.

**In the app.** `TrackingService` builds the lines from the piste index of all saved areas and
classifies today, the live recording and every day opened from History with them; when piste
data is loaded, downloaded or removed, what is on screen is classified again. The recorder (on
Android the foreground service, which writes the notification) reads the same files by itself
when a recording starts or is continued. If there is nothing to read, or reading fails, it
classifies without lines. `analysisVersion` went to 3 with this, so every stored day is
recomputed once.

## Checking a recording

```
dart run tool/analyze_gpx.dart day.gpx                # totals and one row per lift / run / idle
dart run tool/analyze_gpx.dart day.gpx --fetch-map    # also fetch lift lines; saved as day.map.json
dart run tool/analyze_gpx.dart day.gpx --no-lift-lines  # classify as without a map, compare with it
flutter test test/corpus_test.dart                    # every GPX in test/corpus against its .expect.json
```

With `day.map.json` next to the GPX the tool classifies with the lift lines and prints, for
every ride along a mapped line, whether a lift was detected for it (`matched`, `MISSED`,
`PARTLY`, `SPLIT`, `MERGED`). That check (`lib/core/lift_oracle.dart`) is deliberately simple
and only knows rides that go up. `test/corpus/README.md` explains how to add a day of your own
with what you actually did.

## Measured on real days

Twelve public GPS traces of whole ski days (OpenStreetMap trace ids below; ten dense recordings
and two watch recordings with holes), each with the lift lines of its area from OpenStreetMap.
"Original" is the classifier before any of this, "climb only" after the fixes to step 3 (holes,
flat stretches on one line), "with lines" the current result. Per day: runs / lifts / vertical
descent in metres.

| Trace | Area, logger | Original | Climb only | With lines |
|---|---|---|---|---|
| 11715624 | Méribel, Garmin (pauses on lifts) | 1 / 0 / 2528 | 10 / 9 / 2528 | 10 / 9 / 2528 |
| 7021498 | 3 Vallées, Ski Tracks | 11 / 20 / 3357 | 11 / 19 / 3357 | 11 / 16 / 3019 |
| 7021501 | 3 Vallées, Ski Tracks | 14 / 21 / 6333 | 14 / 21 / 6333 | 14 / 19 / 5778 |
| 11314693 | 3 Vallées, OpenTracks | 20 / 22 / 8174 | 20 / 21 / 8174 | 20 / 21 / 8173 |
| 7708829 | Courchevel, unnamed app | 14 / 15 / 8028 | 14 / 15 / 8028 | 14 / 14 / 8020 |
| 12183103 | Ischgl, 27-min hole | 2 / 1 / 9461 | 18 / 17 / 9461 | 20 / 19 / 9451 |
| 11732420 | Laax, Ski Tracks | 11 / 16 / 6097 | 11 / 15 / 6097 | 10 / 14 / 6018 |
| 11732418 | Laax, Ski Tracks | 12 / 17 / 7118 | 12 / 17 / 7118 | 13 / 15 / 6553 |
| 11722595 | Nauders, Ski Tracks | 16 / 21 / 9334 | 16 / 20 / 9334 | 16 / 21 / 9324 |
| 11740338 | Alpbachtal, Ski Tracks | 17 / 19 / 7425 | 17 / 19 / 7425 | 17 / 19 / 7386 |
| 11723130 | Sulden, Ski Tracks | 18 / 20 / 7122 | 18 / 20 / 7122 | 18 / 20 / 7118 |
| 11711844 | Hintertux, Ski Tracks | 10 / 13 / 2877 | 10 / 13 / 2877 | 9 / 13 / 2803 |

The 200 uphill rides along mapped lines in those days, by what was detected for them:

| | Original | Climb only | With lines |
|---|---|---|---|
| One lift for the ride | 150 | 171 | 162 |
| Several sections of one lift detected as one lift | 20 | 20 | 38 |
| Missed | 20 | 4 | 0 |
| Only partly covered | 4 | 3 | 0 |
| Split in two | 6 | 2 | 0 |
| Lifts detected away from any mapped line | 1 | 10 | 10 |

With lines the classifier and the check both follow the lines, so the last column says little
more than that the two agree; what it is worth was judged ride by ride. The descents the lines
turned into lifts are the gondolas that were really ridden down (Olympe and Pas du Lac in Les 3
Vallées, Arena Express and Crap Masegn at Laax, Gletscherbus at Hintertux, a section in the
Alpbachtal, the Sulden cable car) and two level tows; of about 80 ski descents that follow a lift line for
more than half its length, none became a lift. The vertical lost with lines (for example 555 m
on the second day) is gondola descent that used to be counted as skiing.

## Known limits

- **No map, no help.** Without piste data for the area lifts are found by their climb alone: a
  lift ridden down a gentle slope is a run, a lift that gains under 25 m is missed, a flat
  lead-in is not part of the lift, and two lifts back to back on one line may count as one.
- **Piste data that arrives late.** The recorder reads the lift lines when it starts: an area
  saved while a recording is running reaches the screen at once, the notification only with the
  next recording, and the two can show different totals until then. The totals History keeps
  for a day are those of its last classification: a day recorded before its area was saved
  shows the old numbers in the list until it is opened.
- **Skiing down exactly along a cabin lift.** A descent that follows a gondola or cable car line
  for 90 % of its length, never more than 8 m to either side of its own mean, under 10 m/s (15
  under a cable car), with dense fixes, would be taken for a ride down. Real descents under lift
  lines wandered 12 m or more (one 8.3 m, on a platter) against 6.2 m at most for real rides, so
  the margin is real but not wide.
- **Walking up along a line.** 150 m uphill along a lift line at more than 0.75 m/s, gaining 15 m
  and covering a quarter of the line (so: a short tow), counts as a ride.
- **Chairs ridden down** steeper than 5 % are not recognised by their line (so that skiing under
  a chair never is); they fall under the mechanical-descent rule of step 8.
- **Short level tows** entered straight off a steep slope can be missed: the smoothed altitude at
  the ends of a 150 m pass is off by up to 10 m, which is more than the 5 % allows.
- **A ride down and up in one cabin** without getting out is two lifts, as is a ride with more
  than 5 min at a mid-station.
- **Mapped lifts under 150 m** (most magic carpets) are not found by their line.
- **An unmapped lift that leads straight onto a mapped one** on the same line can be merged with
  it and take its name.
- **Queues.** Shuffling forward in a queue is neither lift nor idle; with lines a lift starts
  where the rider starts moving along the line, so a few lifts start one to four minutes later
  than before and the run before them ends that much later (its moving time and vertical are
  unchanged).
- **Garbage positions** are only bounded, not removed: a burst of jumping positions longer than
  a minute, or one where the altitude jumps along with the position, still produces a high speed
  (one test day reads 151 km/h instead of 252), and its bogus vertical stays in the totals.
- **Altitude on Android** is the satellite receiver's, as position and speed are (Android's GPS
  provider; `lib/services/location_sources.dart`). Recordings used to be made of Google's fused
  provider, whose altitude sticks on some phones: the same number fix after fix while the skier
  rides up or down, then a jump (one day read 13 runs and 6,977 m where 6 and about 4,070 m
  were skied). A day recorded that way is mended once where the receiver's fixes were kept
  beside it (`lib/services/altitude_mending.dart`): a fused altitude still on the very same
  number after the receiver's had moved 8 m is replaced by the receiver's, and after three such
  fixes so is every later one of that recording (`lib/core/altitude_choice.dart`). A day with
  nothing kept beside it cannot be mended.
- **Barometric pressure** is used only where the fixes carry it. There the altitude that step 2
  smooths is the barometer's, held to GPS (`lib/core/fused_altitude.dart`, `analysisVersion` 4). A
  recording without pressure is classified from GPS altitude alone.
