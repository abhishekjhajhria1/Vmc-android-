import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vmc/src/app.dart';
import 'package:vmc/src/engine/motion.dart';
import 'package:vmc/src/settings.dart';

import 'support/fakes.dart';

void main() {
  late FakeMotionSource source;
  late MemorySettingsStore store;
  late FakeOverlayPort overlay;

  setUp(() {
    source = FakeMotionSource();
    store = MemorySettingsStore();
    overlay = FakeOverlayPort();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 7000); // tall enough to build every section
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(VmcApp(source: source, store: store, overlay: overlay));
    await tester.pump(); // settings load
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('shows the preview and starts the engine', (tester) async {
    await pumpApp(tester);
    expect(find.text('Motion Cues'), findsWidgets);
    expect(find.byKey(const ValueKey('preview-phone')), findsOneWidget);
    expect(source.users, 1, reason: 'preview cue layer holds the engine');
    expect(source.reads, greaterThan(0));
    expect(find.text('Waiting for motion sensors…'), findsOneWidget);
    source.frame = const MotionFrame(sensors: SensorLevel.full, live: true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Not in a vehicle'), findsOneWidget);
  });

  testWidgets('choosing Always saves settings and shows the overlay', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Always'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.value.mode, CueMode.always);
    expect(overlay.applied.last.mode, CueMode.always);
    expect(find.textContaining('shown over every app'), findsOneWidget);
  });

  testWidgets('asks for the overlay permission when it is missing', (tester) async {
    overlay.permission = false;
    overlay.grantOnRequest = false;
    await pumpApp(tester);
    await tester.tap(find.text('Automatic'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(overlay.permissionRequests, 1);
    expect(find.textContaining('Display over other apps'), findsOneWidget);

    overlay.grantOnRequest = true;
    await tester.tap(find.text('Allow'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(overlay.permissionRequests, 2);
    expect(find.textContaining('Display over other apps'), findsNothing);
  });

  testWidgets('restores the overlay at launch when it was on', (tester) async {
    store.value = const CueSettings(mode: CueMode.automatic, style: CueStyle.field);
    await pumpApp(tester);
    expect(overlay.applied.single.mode, CueMode.automatic);
    final button = tester.widget<SegmentedButton<CueStyle>>(find.byKey(const ValueKey('style')));
    expect(button.selected, {CueStyle.field});
  });

  testWidgets('demo drive toggles the simulation', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const ValueKey('demo-chip')));
    await tester.pump();
    expect(source.simulating, isTrue);
    source.frame = const MotionFrame(simulating: true, inVehicle: true);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Simulated drive'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('demo-chip')));
    await tester.pump();
    expect(source.simulating, isFalse);
  });

  testWidgets('status follows vehicle detection', (tester) async {
    await pumpApp(tester);
    source.frame = const MotionFrame(sensors: SensorLevel.full, live: true, vehicleConfidence: 0.4);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Sensing motion… 40%'), findsOneWidget);
    source.frame = const MotionFrame(
      sensors: SensorLevel.full,
      live: true,
      inVehicle: true,
      vehicleConfidence: 0.9,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('In a moving vehicle'), findsOneWidget);
    expect(find.text('Accelerometer + gyroscope'), findsOneWidget);
  });

  testWidgets('sensitivity reaches the engine', (tester) async {
    store.value = const CueSettings(sensitivity: 2.0);
    await pumpApp(tester);
    expect(source.sensitivity, 2.0);
  });

  testWidgets('anticipation reaches the engine and is saved', (tester) async {
    store.value = const CueSettings(anticipation: 0.3);
    await pumpApp(tester);
    expect(source.anticipation, 0.3);
    final slider = find.descendant(
      of: find.byKey(const ValueKey('anticipation')),
      matching: find.byType(Slider),
    );
    await tester.drag(slider, const Offset(400, 0));
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.value.anticipation, greaterThan(0.3));
    expect(source.anticipation, store.value.anticipation);
  });

  testWidgets('comfort meter follows the ride and the dose', (tester) async {
    await pumpApp(tester);
    expect(find.text('Calm'), findsOneWidget);
    expect(find.text('Low'), findsOneWidget);
    source.frame = const MotionFrame(
      sensors: SensorLevel.full,
      live: true,
      inVehicle: true,
      provocation: 0.7,
      dose: 0.32,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Rough'), findsOneWidget);
    expect(find.text('High'), findsOneWidget);
  });

  testWidgets('break reminders can be turned off', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const ValueKey('prompts')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.value.comfortPrompts, isFalse);
    expect(overlay.applied.last.comfortPrompts, isFalse);
  });

  testWidgets('opens the breathing exercise', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.byKey(const ValueKey('breathe')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Breathe'), findsOneWidget);
    expect(find.text('Breathe in'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Breathe out'), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
    expect(find.text('Breath 1'), findsOneWidget);
  });

  testWidgets('releases the engine when closed', (tester) async {
    await pumpApp(tester);
    await tester.pumpWidget(const SizedBox());
    expect(source.users, 0);
  });
}
