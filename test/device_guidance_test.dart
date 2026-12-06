import 'package:flutter_test/flutter_test.dart';
import 'package:skitracker/core/device_guidance.dart';
import 'package:skitracker/services/tracking_service.dart';

void main() {
  group('guidance per manufacturer', () {
    test('the table is keyed by lower-cased manufacturer and covers the strict makers', () {
      expect(
        androidGuidanceByManufacturer.keys,
        containsAll(['oneplus', 'oppo', 'realme', 'xiaomi', 'redmi', 'poco', 'samsung', 'huawei', 'honor']),
      );
      for (final key in androidGuidanceByManufacturer.keys) {
        expect(key, key.toLowerCase());
      }
    });

    test('whatever letter case the phone reports', () {
      expect(guidanceFor(ios: false, manufacturer: 'OnePlus').maker, 'OnePlus');
      expect(guidanceFor(ios: false, manufacturer: 'ONEPLUS').system, 'OxygenOS');
      expect(guidanceFor(ios: false, manufacturer: ' samsung ').system, 'One UI');
      expect(guidanceFor(ios: false, manufacturer: 'HUAWEI').system, 'EMUI');
      expect(guidanceFor(ios: false, manufacturer: 'HONOR').system, 'MagicOS');
    });

    test('OnePlus, Oppo and Realme share their steps but are called by their own names', () {
      final onePlus = guidanceFor(ios: false, manufacturer: 'OnePlus');
      final oppo = guidanceFor(ios: false, manufacturer: 'OPPO');
      final realme = guidanceFor(ios: false, manufacturer: 'realme');
      expect(onePlus.name, 'OnePlus (OxygenOS)');
      expect(oppo.name, 'Oppo (ColorOS)');
      expect(realme.name, 'Realme (realme UI)');
      expect(oppo.steps.map((s) => s.id), onePlus.steps.map((s) => s.id));
      expect(realme.steps.map((s) => s.id), onePlus.steps.map((s) => s.id));
      expect(onePlus.steps.map((s) => s.id), ['background-activity', 'lock-recents']);
      expect(onePlus.steps.first.path, ['Settings', 'Apps', 'App management', 'Ski Tracker', 'Battery usage']);
      expect(onePlus.batteryByHand, contains("Don't optimise"));
    });

    test('a sub-brand wins over the manufacturer it reports', () {
      // A Poco says manufacturer "Xiaomi", brand "POCO".
      expect(guidanceFor(ios: false, manufacturer: 'Xiaomi', brand: 'POCO').maker, 'Poco');
      expect(guidanceFor(ios: false, manufacturer: 'Xiaomi', brand: 'Redmi').maker, 'Redmi');
      expect(guidanceFor(ios: false, manufacturer: 'Xiaomi', brand: 'Xiaomi').maker, 'Xiaomi');
      expect(guidanceFor(ios: false, manufacturer: 'Xiaomi').steps.map((s) => s.id),
          ['battery-saver-none', 'autostart', 'lock-recents']);
    });

    test('Samsung and Huawei have their own steps', () {
      expect(guidanceFor(ios: false, manufacturer: 'samsung').steps.map((s) => s.id), ['never-sleeping', 'lock-recents']);
      expect(guidanceFor(ios: false, manufacturer: 'HUAWEI').steps.map((s) => s.id), ['app-launch', 'lock-recents']);
    });

    test('an unknown Android phone gets the generic entry, with nothing to do by hand', () {
      for (final maker in ['Google', 'motorola', 'Nothing', '']) {
        final g = guidanceFor(ios: false, manufacturer: maker);
        expect(g.maker, 'Android', reason: maker);
        expect(g.steps, isEmpty);
        expect(g.goodToKnow, isNotEmpty);
        expect(hasOwnGuidance(manufacturer: maker), isFalse);
      }
      expect(hasOwnGuidance(manufacturer: 'OnePlus'), isTrue);
    });

    test('an iPhone gets the iPhone entry whatever else is passed', () {
      final g = guidanceFor(ios: true, manufacturer: 'OnePlus');
      expect(g.maker, 'iPhone');
      expect(g.steps.single.id, 'ios-background-refresh');
      expect(g.goodToKnow.join(' '), contains('app switcher'));
    });
  });

  group('what the guidance says', () {
    final all = [
      ...androidGuidanceByManufacturer.values,
      guidanceFor(ios: false),
      guidanceFor(ios: true),
    ];

    test('every step says what to do, where or how, and why', () {
      for (final g in all) {
        expect(g.intro.trim(), isNotEmpty, reason: g.name);
        for (final s in g.steps) {
          expect(s.title.trim(), isNotEmpty, reason: '${g.name} ${s.id}');
          expect(s.how.trim(), isNotEmpty, reason: '${g.name} ${s.id}');
          expect(s.why.trim(), isNotEmpty, reason: '${g.name} ${s.id}');
          expect(s.why.trim().endsWith('.'), isTrue, reason: '${g.name} ${s.id}');
          // A step reached through the app's own settings page must say where
          // that page leads.
          if (s.viaAppPage) expect(s.path, contains(guidanceAppName), reason: '${g.name} ${s.id}');
        }
        expect(g.steps.map((s) => s.id).toSet().length, g.steps.length, reason: 'unique ids in ${g.name}');
      }
    });

    test('Android phones are told the truth about swiping the app away', () {
      for (final g in [...androidGuidanceByManufacturer.values, guidanceFor(ios: false)]) {
        final notes = g.goodToKnow.join(' ');
        // The recorder is a foreground service that outlives the task
        // (stopWithTask is false): swiping away does not stop it.
        expect(notes, contains('does not stop the recording'), reason: g.name);
        expect(notes, isNot(contains('Do not swipe')), reason: g.name);
        expect(notes, contains('Force stop'), reason: g.name);
      }
    });

    test('an iPhone is told not to swipe the app away', () {
      expect(guidanceFor(ios: true).goodToKnow.first, startsWith('Do not swipe'));
    });

    test('the promised resume window is the one the app uses', () {
      expect(guidanceResumeHours, TrackingService.resumeWindow.inHours);
      for (final g in all) {
        expect(g.goodToKnow.join(' '), contains('within $guidanceResumeHours hours'), reason: g.name);
      }
    });

    test('only characters the app can draw: no arrows, no emoji', () {
      final ok = RegExp('^[\\x20-\\x7E›]*\$');
      for (final g in all) {
        final texts = [
          g.intro,
          ?g.batteryByHand,
          ...g.goodToKnow,
          for (final s in g.steps) ...[s.title, s.how, s.why, ?s.note, formatGuidancePath(s.path)],
        ];
        for (final t in texts) {
          expect(ok.hasMatch(t), isTrue, reason: '${g.name}: $t');
        }
      }
    });
  });
}
