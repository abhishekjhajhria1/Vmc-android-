import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import '../engine/motion.dart';
import '../settings.dart';

/// What to draw in one frame: the engine's motion plus an overall
/// visibility (0 = hidden, 1 = fully shown) from fades and the cue mode.
@immutable
class CueVisual {
  const CueVisual({required this.frame, required this.visibility});

  static const CueVisual hidden = CueVisual(frame: MotionFrame.rest, visibility: 0);

  final MotionFrame frame;
  final double visibility;
}

/// Pixels the cues travel per unit of engine offset, for a canvas of `size`.
double cueTravel(Size size) => (size.shortestSide * 0.06).clamp(12.0, 34.0);

/// Draws motion cues. Repaints whenever [visual] changes, without rebuilding
/// any widgets.
class CuePainter extends CustomPainter {
  CuePainter({required this.settings, required this.visual}) : super(repaint: visual);

  final CueSettings settings;
  final ValueListenable<CueVisual> visual;

  @override
  void paint(Canvas canvas, Size size) {
    final v = visual.value;
    final alpha = (settings.opacity * v.visibility).clamp(0.0, 1.0);
    if (alpha < 0.01 || size.isEmpty) return;

    final shift = v.frame.offset * cueTravel(size);
    final ink = _Ink(settings.palette, alpha);
    switch (settings.style) {
      case CueStyle.dots:
        _paintEdgeDots(canvas, size, shift, v.frame.intensity, ink);
      case CueStyle.field:
        _paintField(canvas, size, shift, ink.faded(0.55));
      case CueStyle.horizon:
        _paintHorizon(canvas, size, shift, v.frame, ink);
    }
  }

  /// Two staggered columns of dots along the left and right edges.
  void _paintEdgeDots(Canvas canvas, Size size, Offset shift, double intensity, _Ink ink) {
    final radius = settings.size / 2 * (1 + 0.15 * intensity);
    final spacing = math.max(radius * 4, size.longestSide / (settings.density + 1));
    final rows = math.max(2, (size.height / spacing).floor());
    final pitch = size.height / rows;
    // Leave room for the cues to swing outwards without leaving the screen.
    final margin = math.max(10.0, settings.size * 1.4) + cueTravel(size) * 0.6;
    final columnGap = math.max(settings.size * 2.2, 14.0);

    for (final side in const [-1.0, 1.0]) {
      final outerX = side < 0 ? margin : size.width - margin;
      final innerX = outerX - side * columnGap;
      for (var i = 0; i < rows; i++) {
        ink.dot(canvas, Offset(outerX, (i + 0.5) * pitch) + shift, radius);
        if (i < rows - 1) {
          ink.dot(canvas, Offset(innerX, (i + 1.0) * pitch) + shift, radius * 0.8);
        }
      }
    }
  }

  /// A hexagonal grid of small dots across the whole screen.
  void _paintField(Canvas canvas, Size size, Offset shift, _Ink ink) {
    final spacing = size.shortestSide / settings.density;
    final radius = settings.size / 2 * 0.75;
    final rowHeight = spacing * 0.866;
    final rows = (size.height / rowHeight).ceil() + 2;
    final cols = (size.width / spacing).ceil() + 2;
    for (var r = -1; r < rows; r++) {
      final rowShift = r.isOdd ? spacing / 2 : 0.0;
      for (var c = -1; c < cols; c++) {
        final p =
            Offset(c * spacing + rowShift + spacing / 2, r * rowHeight + rowHeight / 2) + shift;
        if (p.dx < -radius ||
            p.dy < -radius ||
            p.dx > size.width + radius ||
            p.dy > size.height + radius) {
          continue;
        }
        ink.dot(canvas, p, radius);
      }
    }
  }

  /// A horizon line, open in the middle so it never covers what you read.
  /// It stays level with the real horizon however the phone is tilted (only
  /// an earth-fixed horizon was found to reduce sickness), rises when the
  /// car brakes, sinks when it pulls away, and leans with the sideways push
  /// of a curve.
  void _paintHorizon(Canvas canvas, Size size, Offset shift, MotionFrame frame, _Ink ink) {
    final stroke = (settings.size * 0.4).clamp(2.0, 6.0);
    final half = size.width / 2;
    // Long enough to reach the screen edges even when tilted.
    final reach = size.longestSide;
    final lean = (frame.offset.dx * 0.14).clamp(-0.3, 0.3);
    final angle = (frame.horizonRoll + lean).clamp(-1.2, 1.2);

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2 + shift.dy);
    canvas.rotate(angle);
    for (final s in const [-1.0, 1.0]) {
      ink.line(canvas, Offset(s * half * 0.22, 0), Offset(s * reach, 0), stroke);
      // Short wing tips, like an aircraft attitude indicator.
      ink.line(canvas, Offset(s * half * 0.22, 0), Offset(s * half * 0.22, stroke * 3), stroke);
      // Faint pitch ladder above and below.
      final rung = cueTravel(size) * 2.4;
      for (final y in [-rung, rung]) {
        ink
            .faded(0.5)
            .line(canvas, Offset(s * half * 0.55, y), Offset(s * half * 0.8, y), stroke * 0.7);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CuePainter old) => old.settings != settings || old.visual != visual;
}

/// Fill + contrasting rim, so cues stay visible on any background.
class _Ink {
  _Ink(this.palette, this.alpha)
    : _fill = Paint()..color = palette.color.withValues(alpha: alpha),
      _rim = Paint()
        ..style = PaintingStyle.stroke
        ..color = _rimColor(palette).withValues(alpha: alpha * _rimStrength(palette));

  final CuePalette palette;
  final double alpha;
  final Paint _fill;
  final Paint _rim;

  static Color _rimColor(CuePalette p) {
    if (p == CuePalette.auto) return const Color(0xFFFFFFFF);
    return p.color.computeLuminance() > 0.5 ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  }

  static double _rimStrength(CuePalette p) => p == CuePalette.auto ? 0.9 : 0.35;

  _Ink faded(double factor) => _Ink(palette, alpha * factor);

  void dot(Canvas canvas, Offset center, double radius) {
    canvas.drawCircle(center, radius, _fill);
    _rim.strokeWidth = math.max(1.0, radius * 0.28);
    canvas.drawCircle(center, radius, _rim);
  }

  void line(Canvas canvas, Offset a, Offset b, double width) {
    _rim
      ..strokeWidth = width + 2
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(a, b, _rim);
    final fill = Paint()
      ..color = _fill.color
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(a, b, fill);
  }
}
