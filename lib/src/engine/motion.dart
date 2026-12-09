import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import 'native.dart' as native;

/// Which motion sensors the phone has.
enum SensorLevel { none, accelerometer, full }

/// One frame of motion-cue state, as computed by the Rust engine.
@immutable
class MotionFrame {
  const MotionFrame({
    this.offset = Offset.zero,
    this.velocity = Offset.zero,
    this.lateral = 0,
    this.longitudinal = 0,
    this.intensity = 0,
    this.provocation = 0,
    this.dose = 0,
    this.horizonRoll = 0,
    this.vehicleConfidence = 0,
    this.inVehicle = false,
    this.simulating = false,
    this.sensors = SensorLevel.none,
    this.live = false,
  });

  static const MotionFrame rest = MotionFrame();

  /// Cue displacement in screen units (+x right, +y down), roughly ±1.6.
  final Offset offset;
  final Offset velocity;

  /// Smoothed vehicle acceleration in m/s² (+lateral = right, +longitudinal = forward).
  final double lateral;
  final double longitudinal;

  /// 0..1 strength of the motion being shown.
  final double intensity;

  /// 0..1: how nauseogenic the last few seconds of motion were. Sway with a
  /// period of a few seconds counts most; road buzz hardly at all.
  final double provocation;

  /// 0..1: motion-sickness dose accumulated over the ride. Builds over tens
  /// of minutes and recovers as slowly (see rust/src/comfort.rs).
  final double dose;

  /// Radians to rotate an on-screen horizon so it stays level with the real
  /// one (positive = clockwise). 0 when the phone lies flat.
  final double horizonRoll;

  /// 0..1 confidence that we are in a moving vehicle.
  final double vehicleConfidence;
  final bool inVehicle;
  final bool simulating;
  final SensorLevel sensors;

  /// Whether sensor samples are currently arriving.
  final bool live;
}

/// Source of motion frames. The app uses [NativeMotionSource]; tests use fakes.
abstract interface class MotionSource {
  /// False when the engine could not be loaded; cues then stay at rest.
  bool get available;

  /// Start delivering motion. Calls nest: each [start] needs a [stop].
  void start();
  void stop();

  /// Latest frame. Cheap enough to call on every rendered frame.
  MotionFrame read();

  void setSensitivity(double value);

  /// 0 = cues trail the motion like a plain spring, 1 = they run slightly
  /// ahead of it.
  void setAnticipation(double value);
  void setLandscape(bool landscape);
  void setSimulation(bool on);
}

/// Talks to the Rust engine through `dart:ffi`.
class NativeMotionSource implements MotionSource {
  NativeMotionSource._();

  static MotionSource? _shared;

  /// The engine for this isolate, or an inert stand-in if the native
  /// library is missing or out of date.
  static MotionSource get shared => _shared ??= _create();

  static MotionSource _create() {
    try {
      final version = native.vmcAbiVersion();
      if (version == native.expectedAbiVersion) return NativeMotionSource._();
      debugPrint('Motion engine ABI $version, expected ${native.expectedAbiVersion}.');
    } catch (error) {
      debugPrint('Motion engine unavailable: $error');
    }
    return const StillMotionSource();
  }

  int _users = 0;
  double? _sensitivity;
  double? _anticipation;
  bool? _landscape;
  bool _simulating = false;

  @override
  bool get available => true;

  @override
  void start() {
    if (_users++ == 0) native.vmcStart();
  }

  @override
  void stop() {
    if (_users == 0) return;
    if (--_users == 0) {
      if (_simulating) setSimulation(false);
      native.vmcStop();
    }
  }

  @override
  MotionFrame read() {
    final f = native.vmcFrame();
    return MotionFrame(
      offset: Offset(f.offsetX, f.offsetY),
      velocity: Offset(f.velocityX, f.velocityY),
      lateral: f.lateral,
      longitudinal: f.longitudinal,
      intensity: f.intensity,
      provocation: f.provocation,
      dose: f.dose,
      horizonRoll: f.horizonRoll,
      vehicleConfidence: f.vehicleConfidence,
      inVehicle: f.inVehicle != 0,
      simulating: f.simulating != 0,
      sensors: switch (f.sensorLevel) {
        2 => SensorLevel.full,
        1 => SensorLevel.accelerometer,
        _ => SensorLevel.none,
      },
      live: f.live != 0,
    );
  }

  @override
  void setSensitivity(double value) {
    if (value == _sensitivity) return;
    _sensitivity = value;
    native.vmcSetSensitivity(value);
  }

  @override
  void setAnticipation(double value) {
    if (value == _anticipation) return;
    _anticipation = value;
    native.vmcSetAnticipation(value);
  }

  @override
  void setLandscape(bool landscape) {
    if (landscape == _landscape) return;
    _landscape = landscape;
    native.vmcSetLandscape(landscape ? 1 : 0);
  }

  @override
  void setSimulation(bool on) {
    _simulating = on;
    native.vmcSetSimulation(on ? 1 : 0);
  }
}

/// Used when the native engine is unavailable: cues simply stay still.
class StillMotionSource implements MotionSource {
  const StillMotionSource();

  @override
  bool get available => false;
  @override
  void start() {}
  @override
  void stop() {}
  @override
  MotionFrame read() => MotionFrame.rest;
  @override
  void setSensitivity(double value) {}
  @override
  void setAnticipation(double value) {}
  @override
  void setLandscape(bool landscape) {}
  @override
  void setSimulation(bool on) {}
}
