// Lifts and descents as they looked on real recordings (lengths, speeds,
// height profiles, waits and stoppages measured on public traces from Les 3
// Vallées, Laax, Ischgl, Nauders, Alpbachtal and Hintertux, with the lift
// lines from OpenStreetMap), redrawn with [TrackSketch]. Each function draws one
// ride from wherever the sketch stands, adds the lift's line to [ways] as
// the map has it, and says when the ride really began and ended.
import 'package:skitracker/core/pistes.dart';
import 'package:skitracker/core/track_point.dart';

import 'track_sketch.dart';

/// One ride as it really happened.
class Ridden {
  final String name;
  final int startMs;
  final int endMs;
  final Place bottom;
  final Place top;
  const Ridden(this.name, this.startMs, this.endMs, this.bottom, this.top);
}

/// The gondola "Olympe" up to Méribel: three sections of 2536, 2257 and
/// 1553 m that share their mid-stations, where the cabin crawls round for
/// 40 to 70 s. Gentle: the upper two sections climb at 9 %.
const _olympe = [
  (name: 'Olympe 1', alongM: 2536.0, gainM: 484.0, bearing: 150.0),
  (name: 'Olympe 2', alongM: 2257.0, gainM: 201.0, bearing: 165.0),
  (name: 'Olympe 3', alongM: 1553.0, gainM: 140.0, bearing: 140.0),
];

/// Ride the valley gondola up through both mid-stations.
Ridden valleyGondolaUp(TrackSketch k, List<MapWay> ways) {
  final stations = <Place>[k.here];
  final start = k.timeMs;
  for (int i = 0; i < 3; i++) {
    final s = _olympe[i];
    if (i > 0) k.straight(alongM: 6, gainM: 0, speed: 0.25, bearing: s.bearing);
    k.straight(alongM: s.alongM - 12, gainM: s.gainM, speed: 4.9, bearing: s.bearing);
    k.straight(alongM: 6, gainM: 0, speed: i < 2 ? 0.25 : 1.5, bearing: s.bearing);
    stations.add(k.here);
    ways.add(liftLine(s.name, LiftType.gondola, [stations[i], stations[i + 1]]));
  }
  return Ridden('Olympe 1 · Olympe 2 · Olympe 3', start, k.timeMs, stations.first, stations.last);
}

/// Ride the same gondola down from the top station, where the sketch must
/// be standing. As measured: 3.9 m/s, 50 and 69 s through the mid-stations.
Ridden valleyGondolaDown(TrackSketch k) {
  final top = k.here;
  final start = k.timeMs;
  for (int i = 2; i >= 0; i--) {
    final s = _olympe[i];
    final back = s.bearing + 180;
    if (i < 2) k.straight(alongM: 6, gainM: 0, speed: i == 1 ? 0.24 : 0.17, bearing: back);
    k.straight(alongM: s.alongM - 12, gainM: -s.gainM, speed: 3.9, bearing: back);
    k.straight(alongM: 6, gainM: 0, speed: i > 0 ? (i == 2 ? 0.24 : 0.17) : 1.5, bearing: back);
  }
  return Ridden('Olympe 3 · Olympe 2 · Olympe 1', start, k.timeMs, k.here, top);
}

/// Courchevel "Jardin Alpin": one gondola line of 1574 m that bends 18° at an
/// angle station 406 m up. The cabin takes a minute through the station,
/// dipping on the way in, and the next 350 m beyond it are almost flat.
Ridden angleStationGondola(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 349, gainM: 63, speed: 4.1, bearing: 178);
  k.straight(alongM: 57, gainM: -13, speed: 1.07, bearing: 178);
  final angle = k.here;
  k.straight(alongM: 354, gainM: 26, speed: 4.2, bearing: 196);
  k.straight(alongM: 67, gainM: 5, speed: 1.26, bearing: 196);
  k.straight(alongM: 514, gainM: 67, speed: 4.1, bearing: 196);
  k.straight(alongM: 164, gainM: 2, speed: 3.8, bearing: 196);
  k.straight(alongM: 64, gainM: 24, speed: 2.6, bearing: 196);
  ways.add(liftLine('Jardin Alpin', LiftType.gondola, [bottom, angle, k.here]));
  return Ridden('Jardin Alpin', start, k.timeMs, bottom, k.here);
}

/// Les 3 Vallées "Plan des Mains", 762 m and +271 m: the chair stopped 54 m
/// short of the top for three minutes, during which the logger wrote a fix
/// a minute, then crept in.
Ridden stoppedChair(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 696, gainM: 271, speed: 3.43, bearing: 250);
  k.stand(190, every: 60);
  k.straight(alongM: 12, gainM: 0, speed: 0.24, bearing: 250);
  k.straight(alongM: 54, gainM: 0, speed: 1.1, bearing: 250);
  ways.add(liftLine('Plan des Mains', LiftType.chairLift, [bottom, k.here]));
  return Ridden('Plan des Mains', start, k.timeMs, bottom, k.here);
}

/// Nauders "Lärchenhanglift I": a fixed-grip chair doing 1.7 m/s over
/// 1548 m. The first 655 m gain 55 m, less than a lift is known by.
Ridden slowChairWithFlatStart(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 655, gainM: 55, speed: 1.68, bearing: 250);
  k.straight(alongM: 250, gainM: 88, speed: 1.68, bearing: 250);
  k.straight(alongM: 204, gainM: 19, speed: 1.68, bearing: 250);
  k.straight(alongM: 439, gainM: 140, speed: 1.68, bearing: 250);
  ways.add(liftLine('Lärchenhanglift I', LiftType.chairLift, [bottom, k.here]));
  return Ridden('Lärchenhanglift I', start, k.timeMs, bottom, k.here);
}

/// "Lärchenhanglift II" (1366 m, +476 m, 1.7 m/s), whose bottom station
/// stands 68 m from the top of the first: off one chair, 25 s later on the
/// next.
Ridden secondChair(TrackSketch k, List<MapWay> ways) {
  k.straight(alongM: 68, gainM: -3, speed: 2.7, bearing: 200);
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 1366, gainM: 476, speed: 1.68, bearing: 265);
  ways.add(liftLine('Lärchenhanglift II', LiftType.chairLift, [bottom, k.here]));
  return Ridden('Lärchenhanglift II', start, k.timeMs, bottom, k.here);
}

/// "Zirmbahn" (1137 m, +311 m, 3.6 m/s), 88 m further on: 48 s between
/// leaving the second chair and sitting on this one.
Ridden thirdChair(TrackSketch k, List<MapWay> ways) {
  k.straight(alongM: 88, gainM: -5, speed: 1.85, bearing: 180);
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 1137, gainM: 311, speed: 3.6, bearing: 240);
  ways.add(liftLine('Zirmbahn', LiftType.chairLift, [bottom, k.here]));
  return Ridden('Zirmbahn', start, k.timeMs, bottom, k.here);
}

/// Hintertux "Olperer 2", a T-bar of 1085 m on the glacier: 340 m of
/// almost level ground (+19 m) before it climbs, and level again at the top.
Ridden tBarWithFlatEnds(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 78, gainM: 2, speed: 2.4, bearing: 170);
  k.straight(alongM: 343, gainM: 19, speed: 2.4, bearing: 170);
  k.straight(alongM: 561, gainM: 188, speed: 2.3, bearing: 170);
  k.straight(alongM: 103, gainM: 0, speed: 2.0, bearing: 170);
  ways.add(liftLine('Olperer 2', LiftType.tBar, [bottom, k.here]));
  return Ridden('Olperer 2', start, k.timeMs, bottom, k.here);
}

/// Alpbachtal "Koglmooslift": a platter of 205 m that is level for 180 m and
/// gains its 14 m at the very end.
Ridden shortPlatter(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 180, gainM: 3, speed: 2.2, bearing: 300);
  k.straight(alongM: 25, gainM: 11, speed: 2.2, bearing: 300);
  ways.add(liftLine('Koglmooslift', LiftType.platter, [bottom, k.here]));
  return Ridden('Koglmooslift', start, k.timeMs, bottom, k.here);
}

/// Laax "Mughels": a rope tow of 169 m gaining 20 m at 1.5 m/s.
Ridden ropeTow(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 169, gainM: 20, speed: 1.5, bearing: 20);
  ways.add(liftLine('Mughels', LiftType.ropeTow, [bottom, k.here]));
  return Ridden('Mughels', start, k.timeMs, bottom, k.here);
}

/// Ischgl "Schwarzwasserlift": a platter that tows skiers 725 m along a
/// valley floor, losing 15 m and regaining 5.
Ridden flatPlatter(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 550, gainM: -15, speed: 2.3, bearing: 75);
  k.straight(alongM: 175, gainM: 5, speed: 2.3, bearing: 75);
  ways.add(liftLine('Schwarzwasserlift', LiftType.platter, [bottom, k.here]));
  return Ridden('Schwarzwasserlift', start, k.timeMs, bottom, k.here);
}

/// Les 3 Vallées "Fontany": a level rope tow of 154 m.
Ridden flatRopeTow(TrackSketch k, List<MapWay> ways) {
  final bottom = k.here;
  final start = k.timeMs;
  k.straight(alongM: 154, gainM: -1, speed: 1.6, bearing: 110);
  ways.add(liftLine('Fontany', LiftType.ropeTow, [bottom, k.here]));
  return Ridden('Fontany', start, k.timeMs, bottom, k.here);
}

/// A day that strings the above together with runs in between, some of them
/// back down under the lifts just ridden.
class ResortDay {
  final TrackSketch sketch;
  final List<MapWay> ways = [];
  final List<Ridden> ridden = [];

  /// Height really skied down, metres.
  double skiedM = 0;

  ResortDay({int seed = 1, int everyS = 1}) : sketch = TrackSketch(seed: seed, everyS: everyS) {
    final k = sketch;
    void queue() {
      k.walk(40);
      k.stand(90);
    }

    void run(double dropM, double bearing, {double speed = 13}) {
      k.stand(30);
      k.ski(dropM: dropM, speed: speed, bearing: bearing);
      skiedM += dropM;
      queue();
    }

    // Ends in the queue right at the station.
    void runTo(Place target, double dropM, {double speed = 13}) {
      k.stand(30);
      k.skiTo(target, dropM: dropM, speed: speed);
      skiedM += dropM;
      k.stand(90);
    }

    k.stand(120);
    final gondola = valleyGondolaUp(k, ways);
    ridden.add(gondola);
    run(260, 240);
    ridden.add(angleStationGondola(k, ways));
    run(180, 300);
    ridden.add(flatRopeTow(k, ways));
    run(220, 60);
    final stopped = stoppedChair(k, ways);
    ridden.add(stopped);
    // Straight back down under the chair, and up it again.
    runTo(stopped.bottom, 271);
    k.straight(alongM: 762, gainM: 271, speed: 3.43, bearing: 250);
    ridden.add(Ridden(stopped.name, k.timeMs - 222000, k.timeMs, stopped.bottom, k.here));
    run(240, 120);
    final first = slowChairWithFlatStart(k, ways);
    ridden.add(first);
    ridden.add(secondChair(k, ways));
    final third = thirdChair(k, ways);
    ridden.add(third);
    runTo(third.bottom, 311, speed: 15);
    run(150, 40);
    ridden.add(shortPlatter(k, ways));
    run(200, 330);
    ridden.add(flatPlatter(k, ways));
    run(150, 20);
    ridden.add(tBarWithFlatEnds(k, ways));
    // Lunch, then home: ski to the top of the valley gondola and ride it down.
    k.stand(30);
    k.ski(dropM: 120, speed: 12, bearing: 10);
    skiedM += 120;
    k.walk(30);
    k.stand(40 * 60, every: 20);
    runTo(gondola.top, 300);
    ridden.add(valleyGondolaDown(k));
    k.walk(90, bearing: 60);
    k.stand(120);
  }

  List<TrackPoint> get points => sketch.points;
}
