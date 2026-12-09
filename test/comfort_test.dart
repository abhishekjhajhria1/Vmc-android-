import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vmc/src/comfort/breathing.dart';
import 'package:vmc/src/comfort/comfort_nudge.dart';
import 'package:vmc/src/engine/motion.dart';

import 'support/fakes.dart';

void main() {
  group('breathing pace', () {
    test('six breaths a minute with a longer exhale', () {
      expect(const Duration(minutes: 1).inMilliseconds / breathCycle.inMilliseconds, 6);
      expect(inhaleFraction, lessThan(0.5));
      expect(isInhaling(0.1), isTrue);
      expect(isInhaling(0.5), isFalse);
      expect(isInhaling(1.1), isTrue, reason: 'repeats every cycle');
    });

    test('lungs fill smoothly, then empty', () {
      expect(breathLevel(0), closeTo(0, 1e-9));
      expect(breathLevel(inhaleFraction), closeTo(1, 1e-9));
      expect(breathLevel(0.999), closeTo(0, 1e-3));
      var previous = 0.0;
      for (var t = 0.01; t <= inhaleFraction; t += 0.01) {
        expect(breathLevel(t), greaterThanOrEqualTo(previous));
        previous = breathLevel(t);
      }
    });
  });

  group('levels', () {
    test('dose levels', () {
      expect(DoseLevel.of(0), DoseLevel.low);
      expect(DoseLevel.of(0.1), DoseLevel.mild);
      expect(DoseLevel.of(0.2), DoseLevel.building);
      expect(DoseLevel.of(0.5), DoseLevel.high);
    });

    test('ride levels', () {
      expect(RideLevel.of(0.05), RideLevel.calm);
      expect(RideLevel.of(0.3), RideLevel.moderate);
      expect(RideLevel.of(0.9), RideLevel.rough);
    });
  });

  group('NudgePlanner', () {
    test('prompts once per threshold', () {
      final p = NudgePlanner();
      expect(p.update(0.05), isFalse);
      expect(p.update(0.16), isTrue);
      expect(p.update(0.2), isFalse);
      expect(p.update(0.31), isTrue);
      expect(p.update(0.31), isFalse);
    });

    test('a big jump prompts once, not for every threshold passed', () {
      final p = NudgePlanner();
      expect(p.update(0.5), isTrue);
      expect(p.update(0.5), isFalse);
    });

    test('re-arms only after the dose has recovered well below', () {
      final p = NudgePlanner();
      expect(p.update(0.16), isTrue);
      expect(p.update(0.12), isFalse);
      expect(p.update(0.16), isFalse, reason: 'small dip is not a new ride');
      expect(p.update(0.05), isFalse);
      expect(p.update(0.16), isTrue);
    });
  });

  group('ComfortNudge', () {
    Future<void> pumpNudge(WidgetTester tester, FakeMotionSource source, {bool enabled = true}) {
      return tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          // A fresh key each time, so every call starts a new ride.
          child: ComfortNudge(key: UniqueKey(), source: source, enabled: enabled),
        ),
      );
    }

    testWidgets('appears when the dose builds up, then steps aside', (tester) async {
      final source = FakeMotionSource(frame: const MotionFrame(dose: 0.02));
      await pumpNudge(tester, source);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byKey(const ValueKey('comfort-nudge')), findsNothing);

      source.frame = const MotionFrame(dose: 0.18, inVehicle: true);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('comfort-nudge')), findsOneWidget);
      expect(find.textContaining('horizon'), findsOneWidget);

      await tester.pump(const Duration(seconds: 31));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const ValueKey('comfort-nudge')), findsNothing);

      // Same level again: no repeat.
      await tester.pump(const Duration(seconds: 10));
      expect(find.byKey(const ValueKey('comfort-nudge')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('stays quiet when turned off or during the demo drive', (tester) async {
      final source = FakeMotionSource(frame: const MotionFrame(dose: 0.4));
      await pumpNudge(tester, source, enabled: false);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byKey(const ValueKey('comfort-nudge')), findsNothing);

      final demo = FakeMotionSource(frame: const MotionFrame(dose: 0.4, simulating: true));
      await pumpNudge(tester, demo);
      await tester.pump(const Duration(seconds: 6));
      expect(find.byKey(const ValueKey('comfort-nudge')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
