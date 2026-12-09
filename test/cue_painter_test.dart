import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vmc/src/cues/cue_painter.dart';
import 'package:vmc/src/engine/motion.dart';
import 'package:vmc/src/settings.dart';

/// Renders the painter and returns the raw RGBA pixels.
Future<ByteData> render(
  CueSettings settings,
  CueVisual visual, {
  Size size = const Size(200, 400),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  CuePainter(settings: settings, visual: ValueNotifier(visual)).paint(canvas, size);
  final image = await recorder.endRecording().toImage(size.width.toInt(), size.height.toInt());
  return (await image.toByteData())!;
}

int paintedPixels(ByteData data) {
  var count = 0;
  for (var i = 3; i < data.lengthInBytes; i += 4) {
    if (data.getUint8(i) > 0) count++;
  }
  return count;
}

void main() {
  const moving = CueVisual(
    frame: MotionFrame(offset: Offset(0.8, -0.6), intensity: 0.5),
    visibility: 1,
  );

  for (final style in CueStyle.values) {
    for (final palette in [CuePalette.auto, CuePalette.white, CuePalette.pink]) {
      test('paints $style in $palette', () async {
        final pixels = await render(CueSettings(style: style, palette: palette), moving);
        expect(paintedPixels(pixels), greaterThan(50));
      });
    }
  }

  test('paints nothing when hidden', () async {
    final pixels = await render(const CueSettings(), CueVisual.hidden);
    expect(paintedPixels(pixels), 0);
  });

  test('cues shift with the engine offset', () async {
    const settings = CueSettings(style: CueStyle.horizon);
    Future<int> firstPaintedRow(CueVisual v) async {
      final data = await render(settings, v);
      for (var y = 0; y < 400; y++) {
        for (var x = 0; x < 200; x++) {
          if (data.getUint8((y * 200 + x) * 4 + 3) > 0) return y;
        }
      }
      return -1;
    }

    final rest = await firstPaintedRow(const CueVisual(frame: MotionFrame.rest, visibility: 1));
    final braking = await firstPaintedRow(
      const CueVisual(frame: MotionFrame(offset: Offset(0, -1)), visibility: 1),
    );
    expect(braking, lessThan(rest), reason: 'braking lifts the horizon');
  });

  test('the horizon stays level with the world as the phone tilts', () async {
    const settings = CueSettings(style: CueStyle.horizon);
    // Middle row of the painted pixels in one column near the edge, where
    // only the main line is drawn.
    Future<double> lineAt(CueVisual v, int x) async {
      final data = await render(settings, v);
      final rows = [
        for (var y = 0; y < 400; y++)
          if (data.getUint8((y * 200 + x) * 4 + 3) > 0) y,
      ];
      return rows.reduce((a, b) => a + b) / rows.length;
    }

    const level = CueVisual(frame: MotionFrame.rest, visibility: 1);
    expect((await lineAt(level, 5)) - (await lineAt(level, 195)), closeTo(0, 1));

    // Phone rolled counter-clockwise: the real horizon turns clockwise on
    // screen, so the right end sits lower.
    const tilted = CueVisual(frame: MotionFrame(horizonRoll: 0.5), visibility: 1);
    final drop = (await lineAt(tilted, 195)) - (await lineAt(tilted, 5));
    expect(drop, closeTo(190 * 0.546, 6)); // tan(0.5) ≈ 0.546
  });

  test('travel scales with screen size within limits', () {
    expect(cueTravel(const Size(100, 200)), 12);
    expect(cueTravel(const Size(400, 900)), closeTo(24, 0.01));
    expect(cueTravel(const Size(2000, 3000)), 34);
  });

  test('repaints only when needed', () {
    final visual = ValueNotifier(CueVisual.hidden);
    final a = CuePainter(settings: const CueSettings(), visual: visual);
    expect(a.shouldRepaint(CuePainter(settings: const CueSettings(), visual: visual)), isFalse);
    expect(
      a.shouldRepaint(CuePainter(settings: const CueSettings(size: 12), visual: visual)),
      isTrue,
    );
  });
}
