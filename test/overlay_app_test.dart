import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vmc/src/cues/cue_layer.dart';
import 'package:vmc/src/engine/motion.dart';
import 'package:vmc/src/overlay/overlay_app.dart';
import 'package:vmc/src/settings.dart';

import 'support/fakes.dart';

/// Delivers a message the way the app sends it through the plugin.
Future<void> send(WidgetTester tester, Map<String, Object> message) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'x-slayer/overlay_messenger',
    const JSONMessageCodec().encodeMessage(message),
    (_) {},
  );
  await tester.pump();
}

void main() {
  testWidgets('overlay stays dormant until started, then follows settings', (tester) async {
    final source = FakeMotionSource(frame: const MotionFrame(inVehicle: true));
    final store = MemorySettingsStore(const CueSettings(mode: CueMode.automatic));
    await tester.pumpWidget(OverlayApp(store: store, source: source));
    await tester.pump();
    expect(find.byType(CueLayer), findsNothing);
    expect(source.users, 0, reason: 'no sensors while the window is not shown');

    await send(tester, {
      'type': 'settings',
      'settings': const CueSettings(mode: CueMode.always, sensitivity: 1.5).toJson(),
    });
    await send(tester, {'type': 'start'});
    expect(find.byType(CueLayer), findsOneWidget);
    expect(source.users, 1);
    expect(source.sensitivity, 1.5);

    await send(tester, {'type': 'stop'});
    expect(find.byType(CueLayer), findsNothing);
    expect(source.users, 0);
  });

  testWidgets('automatic mode sleeps while no vehicle is detected', (tester) async {
    final source = FakeMotionSource();
    final store = MemorySettingsStore(const CueSettings(mode: CueMode.automatic));
    await tester.pumpWidget(OverlayApp(store: store, source: source));
    await tester.pump();
    await send(tester, {'type': 'settings', 'settings': store.value.toJson()});
    await send(tester, {'type': 'start'});

    await tester.pump(const Duration(milliseconds: 100));
    final readsWhileIdle = source.reads;
    await tester.pump(const Duration(milliseconds: 500));
    expect(source.reads, readsWhileIdle, reason: 'no per-frame polling when hidden');

    source.frame = const MotionFrame(inVehicle: true);
    await tester.pump(const Duration(seconds: 1)); // idle check notices
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 16));
    expect(source.reads, greaterThan(readsWhileIdle + 2), reason: 'frame loop resumed');

    await send(tester, {'type': 'stop'});
  });
}
