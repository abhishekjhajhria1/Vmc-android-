/// Raw bindings to the Rust motion engine (`rust/src/ffi.rs`).
///
/// The library is compiled and bundled by `hook/build.dart`; the `@Native`
/// functions below resolve against it automatically, with no manual
/// `DynamicLibrary.open`.
@DefaultAsset('package:vmc/src/engine/native.dart')
library;

import 'dart:ffi';

/// Version of the C ABI this file was written against. Must equal
/// `ABI_VERSION` in rust/src/ffi.rs.
const int expectedAbiVersion = 2;

/// Mirror of `VmcFrame` in rust/src/ffi.rs (same field order and types).
final class VmcFrame extends Struct {
  @Float()
  external double offsetX;
  @Float()
  external double offsetY;
  @Float()
  external double velocityX;
  @Float()
  external double velocityY;
  @Float()
  external double lateral;
  @Float()
  external double longitudinal;
  @Float()
  external double intensity;
  @Float()
  external double provocation;
  @Float()
  external double dose;
  @Float()
  external double horizonRoll;
  @Float()
  external double vehicleConfidence;
  @Uint8()
  external int inVehicle;
  @Uint8()
  external int simulating;
  @Uint8()
  external int sensorLevel;
  @Uint8()
  external int live;
}

@Native<Uint32 Function()>(symbol: 'vmc_abi_version', isLeaf: true)
external int vmcAbiVersion();

@Native<Void Function()>(symbol: 'vmc_start', isLeaf: true)
external void vmcStart();

@Native<Void Function()>(symbol: 'vmc_stop', isLeaf: true)
external void vmcStop();

@Native<Void Function(Float)>(symbol: 'vmc_set_sensitivity', isLeaf: true)
external void vmcSetSensitivity(double value);

@Native<Void Function(Float)>(symbol: 'vmc_set_anticipation', isLeaf: true)
external void vmcSetAnticipation(double value);

@Native<Void Function(Uint8)>(symbol: 'vmc_set_landscape', isLeaf: true)
external void vmcSetLandscape(int landscape);

@Native<Void Function(Uint8)>(symbol: 'vmc_set_simulation', isLeaf: true)
external void vmcSetSimulation(int on);

@Native<Void Function(Int64, Float, Float, Float)>(symbol: 'vmc_push_accel', isLeaf: true)
external void vmcPushAccel(int tNs, double x, double y, double z);

@Native<Void Function(Int64, Float, Float, Float)>(symbol: 'vmc_push_gyro', isLeaf: true)
external void vmcPushGyro(int tNs, double x, double y, double z);

@Native<VmcFrame Function()>(symbol: 'vmc_frame', isLeaf: true)
external VmcFrame vmcFrame();

@Native<Void Function()>(symbol: 'vmc_reset', isLeaf: true)
external void vmcReset();
