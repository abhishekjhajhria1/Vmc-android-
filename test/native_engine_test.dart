// Calls the real Rust engine through dart:ffi. `flutter test` builds it for
// the host machine via hook/build.dart.
import 'package:flutter_test/flutter_test.dart';
import 'package:vmc/src/engine/native.dart';

void main() {
  test('Rust engine answers through FFI', () {
    expect(vmcAbiVersion(), expectedAbiVersion);
    vmcStart();
    vmcReset();
    vmcSetSensitivity(1);
    vmcSetAnticipation(0.6);
    vmcSetLandscape(0);
    var t = 0;
    for (var i = 0; i < 400; i++) {
      final braking = i >= 200 ? 2.5 : 0.0;
      vmcPushGyro(t, 0, 0, 0);
      vmcPushAccel(t, 0, 9.81, braking);
      t += 10000000;
    }
    final frame = vmcFrame();
    expect(frame.offsetY, lessThan(-0.4), reason: 'braking moves cues up');
    expect(frame.sensorLevel, 2);
    expect(frame.live, 1);
    expect(frame.horizonRoll.abs(), lessThan(0.05), reason: 'held upright, level');
    expect(frame.dose, inInclusiveRange(0, 1));
    vmcStop();
  });
}
