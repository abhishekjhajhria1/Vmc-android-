import 'package:flutter_test/flutter_test.dart';
import 'package:vmc/src/settings.dart';

void main() {
  test('round-trips through JSON', () {
    const s = CueSettings(
      mode: CueMode.automatic,
      style: CueStyle.horizon,
      size: 12,
      density: 9,
      opacity: 0.5,
      palette: CuePalette.amber,
      sensitivity: 1.75,
      fadeWhenSteady: true,
    );
    expect(CueSettings.decode(s.encode()), s);
  });

  test('defaults are sensible', () {
    const d = CueSettings();
    expect(d.mode, CueMode.off);
    expect(d.style, CueStyle.dots);
    expect(d.sensitivity, 1.0);
  });

  test('tolerates garbage, unknown names and out-of-range values', () {
    expect(CueSettings.decode(null), const CueSettings());
    expect(CueSettings.decode('not json'), const CueSettings());
    expect(CueSettings.decode('[1,2,3]'), const CueSettings());
    final s = CueSettings.fromJson({
      'mode': 'sometimes',
      'style': 'field',
      'size': 999,
      'density': -4,
      'opacity': 'loud',
      'palette': 'blue',
      'sensitivity': double.nan,
      'fadeWhenSteady': 'yes',
    });
    expect(s.mode, CueMode.off);
    expect(s.style, CueStyle.field);
    expect(s.size, CueSettings.maxSize);
    expect(s.density, CueSettings.minDensity);
    expect(s.opacity, const CueSettings().opacity);
    expect(s.palette, CuePalette.blue);
    expect(s.sensitivity, 1.0);
    expect(s.fadeWhenSteady, false);
  });

  test('copyWith changes only what is asked', () {
    const s = CueSettings();
    final t = s.copyWith(style: CueStyle.field);
    expect(t.style, CueStyle.field);
    expect(t.copyWith(style: CueStyle.dots), s);
  });

  test('memory store saves and loads', () async {
    final store = MemorySettingsStore();
    await store.save(const CueSettings(mode: CueMode.always));
    expect((await store.load()).mode, CueMode.always);
    expect(store.saves, 1);
  });
}
