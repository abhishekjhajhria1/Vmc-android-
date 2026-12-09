import 'dart:convert';
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// When the cues are drawn over other apps.
enum CueMode {
  /// Never.
  off,

  /// Only while the phone senses a moving vehicle.
  automatic,

  /// All the time.
  always,
}

/// What the cues look like.
enum CueStyle {
  /// Columns of dots along the screen edges.
  dots,

  /// A light grid of dots across the whole screen.
  field,

  /// A floating horizon line that tilts and rises with the car.
  horizon,
}

/// Cue colour choices. [auto] is a dark dot with a light rim, which stays
/// visible on both light and dark content.
enum CuePalette {
  auto(Color(0xFF1C1C1E), 'Auto'),
  white(Color(0xFFFFFFFF), 'White'),
  black(Color(0xFF000000), 'Black'),
  blue(Color(0xFF3D8BFF), 'Blue'),
  green(Color(0xFF34C759), 'Green'),
  amber(Color(0xFFFFB020), 'Amber'),
  pink(Color(0xFFFF4F8B), 'Pink');

  const CuePalette(this.color, this.label);
  final Color color;
  final String label;
}

@immutable
class CueSettings {
  const CueSettings({
    this.mode = CueMode.off,
    this.style = CueStyle.dots,
    this.size = 9,
    this.density = 6,
    this.opacity = 0.85,
    this.palette = CuePalette.auto,
    this.sensitivity = 1.0,
    this.fadeWhenSteady = false,
  });

  static const double minSize = 4, maxSize = 16;
  static const int minDensity = 3, maxDensity = 12;
  static const double minOpacity = 0.25, maxOpacity = 1.0;
  static const double minSensitivity = 0.25, maxSensitivity = 3.0;

  final CueMode mode;
  final CueStyle style;

  /// Dot diameter in logical pixels.
  final double size;

  /// Dots per column (edge dots) or per row (field).
  final int density;
  final double opacity;
  final CuePalette palette;

  /// How far cues move for a given acceleration. 1.0 is the default.
  final double sensitivity;

  /// Fade cues away at steady speed; bring them back on turns, braking and
  /// pulling away.
  final bool fadeWhenSteady;

  CueSettings copyWith({
    CueMode? mode,
    CueStyle? style,
    double? size,
    int? density,
    double? opacity,
    CuePalette? palette,
    double? sensitivity,
    bool? fadeWhenSteady,
  }) {
    return CueSettings(
      mode: mode ?? this.mode,
      style: style ?? this.style,
      size: size ?? this.size,
      density: density ?? this.density,
      opacity: opacity ?? this.opacity,
      palette: palette ?? this.palette,
      sensitivity: sensitivity ?? this.sensitivity,
      fadeWhenSteady: fadeWhenSteady ?? this.fadeWhenSteady,
    );
  }

  Map<String, Object> toJson() => {
    'mode': mode.name,
    'style': style.name,
    'size': size,
    'density': density,
    'opacity': opacity,
    'palette': palette.name,
    'sensitivity': sensitivity,
    'fadeWhenSteady': fadeWhenSteady,
  };

  /// Lenient: unknown or out-of-range values fall back to defaults, so a
  /// settings file from another app version never breaks startup.
  factory CueSettings.fromJson(Object? json) {
    const d = CueSettings();
    if (json is! Map) return d;
    T pick<T extends Enum>(List<T> values, Object? name, T fallback) =>
        values.where((v) => v.name == name).firstOrNull ?? fallback;
    double number(Object? v, double fallback, double min, double max) =>
        v is num && v.isFinite ? v.toDouble().clamp(min, max) : fallback;
    return CueSettings(
      mode: pick(CueMode.values, json['mode'], d.mode),
      style: pick(CueStyle.values, json['style'], d.style),
      size: number(json['size'], d.size, minSize, maxSize),
      density: number(
        json['density'],
        d.density.toDouble(),
        minDensity.toDouble(),
        maxDensity.toDouble(),
      ).round(),
      opacity: number(json['opacity'], d.opacity, minOpacity, maxOpacity),
      palette: pick(CuePalette.values, json['palette'], d.palette),
      sensitivity: number(json['sensitivity'], d.sensitivity, minSensitivity, maxSensitivity),
      fadeWhenSteady: json['fadeWhenSteady'] is bool
          ? json['fadeWhenSteady'] as bool
          : d.fadeWhenSteady,
    );
  }

  String encode() => jsonEncode(toJson());

  static CueSettings decode(String? source) {
    if (source == null) return const CueSettings();
    try {
      return CueSettings.fromJson(jsonDecode(source));
    } on FormatException {
      return const CueSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is CueSettings &&
      other.mode == mode &&
      other.style == style &&
      other.size == size &&
      other.density == density &&
      other.opacity == opacity &&
      other.palette == palette &&
      other.sensitivity == sensitivity &&
      other.fadeWhenSteady == fadeWhenSteady;

  @override
  int get hashCode =>
      Object.hash(mode, style, size, density, opacity, palette, sensitivity, fadeWhenSteady);

  @override
  String toString() => 'CueSettings${toJson()}';
}

/// Persists [CueSettings].
abstract interface class SettingsStore {
  Future<CueSettings> load();
  Future<void> save(CueSettings settings);
}

/// Stores settings with shared_preferences. The async API reads from disk
/// every time, so the overlay (a separate Dart isolate) always sees the
/// latest values.
class PrefsSettingsStore implements SettingsStore {
  PrefsSettingsStore([SharedPreferencesAsync? prefs]) : _prefs = prefs ?? SharedPreferencesAsync();

  static const _key = 'cue_settings_v1';
  final SharedPreferencesAsync _prefs;

  @override
  Future<CueSettings> load() async {
    try {
      return CueSettings.decode(await _prefs.getString(_key));
    } catch (error) {
      debugPrint('Could not read settings: $error');
      return const CueSettings();
    }
  }

  @override
  Future<void> save(CueSettings settings) async {
    try {
      await _prefs.setString(_key, settings.encode());
    } catch (error) {
      debugPrint('Could not save settings: $error');
    }
  }
}

/// In-memory store for tests.
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([this.value = const CueSettings()]);

  CueSettings value;
  int saves = 0;

  @override
  Future<CueSettings> load() async => value;

  @override
  Future<void> save(CueSettings settings) async {
    value = settings;
    saves++;
  }
}
