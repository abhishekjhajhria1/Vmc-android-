import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../engine/motion.dart';
import '../settings.dart';
import 'cue_painter.dart';

/// Full-size, touch-transparent layer that animates motion cues.
///
/// Reads the engine once per frame while cues are visible. When they are
/// hidden (Automatic mode with no vehicle around) the frame loop stops and
/// the layer only checks once a second, to save battery.
class CueLayer extends StatefulWidget {
  const CueLayer({
    super.key,
    required this.settings,
    required this.source,
    this.alwaysVisible = false,
  });

  final CueSettings settings;
  final MotionSource source;

  /// Ignore [CueSettings.mode] and always show the cues (in-app preview).
  final bool alwaysVisible;

  @override
  State<CueLayer> createState() => _CueLayerState();
}

class _CueLayerState extends State<CueLayer> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final ValueNotifier<CueVisual> _visual = ValueNotifier(CueVisual.hidden);
  Timer? _idleCheck;
  Duration _lastTick = Duration.zero;

  /// 0..1: shown because of the mode (and vehicle detection).
  double _presence = 0;

  /// 0..1: shown because something is happening (fade-when-steady).
  double _activity = 1;

  @override
  void initState() {
    super.initState();
    widget.source.start();
    _configure();
    _wake();
  }

  void _configure() {
    widget.source
      ..setSensitivity(widget.settings.sensitivity)
      ..setAnticipation(widget.settings.anticipation);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final orientation = MediaQuery.maybeOrientationOf(context) ?? Orientation.portrait;
    widget.source.setLandscape(orientation == Orientation.landscape);
  }

  @override
  void didUpdateWidget(CueLayer old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      old.source.stop();
      widget.source.start();
    }
    _configure();
    _wake();
  }

  @override
  void dispose() {
    _idleCheck?.cancel();
    _ticker.dispose();
    _visual.dispose();
    widget.source.stop();
    super.dispose();
  }

  double _target(MotionFrame frame) {
    if (widget.alwaysVisible) return 1;
    return switch (widget.settings.mode) {
      CueMode.off => 0,
      CueMode.always => 1,
      CueMode.automatic => frame.inVehicle ? 1 : 0,
    };
  }

  /// Exponential approach of `value` to `target` with time constant `tau`.
  static double _approach(double value, double target, double dt, double tau) =>
      value + (target - value) * (1 - math.exp(-dt / tau));

  void _tick(Duration elapsed) {
    final dt = ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _lastTick = elapsed;

    final frame = widget.source.read();
    final target = _target(frame);
    _presence = _approach(_presence, target, dt, target > _presence ? 0.4 : 1.0);

    if (widget.settings.fadeWhenSteady) {
      // Full strength from ~1.7 m/s²; quick to appear, slow to leave.
      final wanted = (frame.intensity * 3).clamp(0.0, 1.0);
      _activity = _approach(_activity, wanted, dt, wanted > _activity ? 0.12 : 1.8);
    } else {
      _activity = 1;
    }

    _visual.value = CueVisual(frame: frame, visibility: _presence * _activity);
    if (target == 0 && _presence < 0.003) _sleep();
  }

  void _sleep() {
    _ticker.stop();
    _presence = 0;
    _visual.value = CueVisual.hidden;
    _idleCheck ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (_target(widget.source.read()) > 0) _wake();
    });
  }

  void _wake() {
    _idleCheck?.cancel();
    _idleCheck = null;
    if (!_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: CuePainter(settings: widget.settings, visual: _visual),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}
