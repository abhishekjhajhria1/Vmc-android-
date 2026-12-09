// Renders README screenshots with real fonts and the real Rust engine
// running its demo drive. Not part of the normal test run:
//
//   flutter test tool/screenshots_test.dart
//
// Images are written to docs/screenshots/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vmc/src/app.dart';
import 'package:vmc/src/comfort/comfort_nudge.dart';
import 'package:vmc/src/cues/cue_layer.dart';
import 'package:vmc/src/engine/motion.dart';
import 'package:vmc/src/overlay/overlay_port.dart';
import 'package:vmc/src/settings.dart';
import 'package:vmc/src/ui/breathing_page.dart';

import '../test/support/fakes.dart';

class _NoOverlay implements OverlayPort {
  @override
  Future<bool> hasPermission() async => true;
  @override
  Future<bool> requestPermission() async => true;
  @override
  Future<void> apply(CueSettings settings) async {}
}

Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? '/opt/sdk/flutter'}/bin/cache/artifacts/material_fonts';
  Future<ByteData> read(String name) async =>
      ByteData.sublistView(await File('$fonts/$name').readAsBytes());
  final roboto = FontLoader('Roboto')
    ..addFont(read('Roboto-Regular.ttf'))
    ..addFont(read('Roboto-Medium.ttf'))
    ..addFont(read('Roboto-Bold.ttf'));
  await roboto.load();
  await (FontLoader('MaterialIcons')..addFont(read('MaterialIcons-Regular.otf'))).load();
}

/// Let the engine's demo drive run for `seconds` of real time.
Future<void> _drive(WidgetTester tester, double seconds) async {
  final steps = (seconds / 0.05).round();
  for (var i = 0; i < steps; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _save(WidgetTester tester, Finder finder, String name) async {
  await tester.runAsync(() async {
    final image = await captureImage(tester.element(finder));
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('docs/screenshots/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png!.buffer.asUint8List());
  });
}

void main() {
  setUpAll(_loadFonts);

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
  }

  Future<void> home(
    WidgetTester tester,
    String name,
    CueSettings settings,
    double seconds, {
    Brightness brightness = Brightness.light,
  }) async {
    phone(tester);
    tester.platformDispatcher.platformBrightnessTestValue = brightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final source = NativeMotionSource.shared;
    await tester.pumpWidget(
      VmcApp(source: source, store: MemorySettingsStore(settings), overlay: _NoOverlay()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const ValueKey('demo-chip')));
    await _drive(tester, seconds);
    await _save(tester, find.byType(VmcApp), name);
    source.setSimulation(false);
    await tester.pumpWidget(const SizedBox());
  }

  testWidgets('home, dots, left curve', (tester) async {
    await home(tester, 'home_light', const CueSettings(mode: CueMode.automatic), 7.5);
  });

  testWidgets('home, horizon, braking, dark', (tester) async {
    await home(
      tester,
      'home_dark',
      const CueSettings(mode: CueMode.always, style: CueStyle.horizon, palette: CuePalette.white),
      13.2,
      brightness: Brightness.dark,
    );
  });

  testWidgets('over another app', (tester) async {
    phone(tester);
    final source = NativeMotionSource.shared;
    const settings = CueSettings(mode: CueMode.always, style: CueStyle.dots, size: 10);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: VmcApp.theme(Brightness.light),
        home: Stack(
          children: [
            const _FakeNewsApp(),
            CueLayer(settings: settings, source: source),
          ],
        ),
      ),
    );
    source.setSimulation(true);
    await _drive(tester, 13.0);
    await _save(tester, find.byType(MaterialApp), 'over_app');
    source.setSimulation(false);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('comfort meter', (tester) async {
    phone(tester);
    // A winding road, about fifteen minutes in.
    final source = FakeMotionSource(
      frame: const MotionFrame(
        sensors: SensorLevel.full,
        live: true,
        inVehicle: true,
        vehicleConfidence: 1,
        provocation: 0.62,
        dose: 0.21,
        offset: Offset(0.7, 0.2),
      ),
    );
    await tester.pumpWidget(
      VmcApp(
        source: source,
        store: MemorySettingsStore(const CueSettings(mode: CueMode.automatic)),
        overlay: _NoOverlay(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.byKey(const ValueKey('breathe')), 300);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pump(const Duration(milliseconds: 300));
    await _save(tester, find.byType(VmcApp), 'comfort');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('break reminder over another app', (tester) async {
    phone(tester);
    final source = FakeMotionSource(
      frame: const MotionFrame(inVehicle: true, dose: 0.17, offset: Offset(-0.5, 0.4)),
    );
    const settings = CueSettings(mode: CueMode.always, style: CueStyle.dots, size: 10);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: VmcApp.theme(Brightness.light),
        home: Stack(
          children: [
            const _FakeNewsApp(),
            CueLayer(settings: settings, source: source),
            ComfortNudge(source: source, enabled: true),
          ],
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 2500));
    await _save(tester, find.byType(MaterialApp), 'break_reminder');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('breathing exercise', (tester) async {
    phone(tester);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: VmcApp.theme(Brightness.light),
        darkTheme: VmcApp.theme(Brightness.dark),
        home: const BreathingPage(),
      ),
    );
    for (var i = 0; i < 125; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _save(tester, find.byType(MaterialApp), 'breathing');
    await tester.pumpWidget(const SizedBox());
  });
}

class _FakeNewsApp extends StatelessWidget {
  const _FakeNewsApp();

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Reading on the road')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
        children: [
          Container(
            height: 180,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(colors: [Color(0xFF7FB2FF), Color(0xFFB9F3D6)]),
            ),
          ),
          const SizedBox(height: 16),
          Text('Why reading in a car makes you queasy', style: t.headlineSmall),
          const SizedBox(height: 12),
          for (var i = 0; i < 4; i++) ...[
            Text(
              'Your inner ear feels every turn and stop, but your eyes, locked on a '
              'still screen, say nothing is moving. The brain gets two different '
              'stories and responds with nausea. Motion cues bring the stories back '
              'together by letting the screen show the motion you feel.',
              style: t.bodyLarge,
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}
