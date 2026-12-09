# Motion Cues for Android

**Vehicle motion cues for Android users**: animated dots that move with the car so
your eyes and inner ear agree, reducing motion sickness while you read or watch in
a moving vehicle. It is inspired by the iPhone's *Vehicle Motion Cues*, rebuilt for
Android with **Flutter** (UI) and **Rust** (motion engine).

| App | Cues over another app | Horizon style, dark |
|:---:|:---:|:---:|
| ![Home screen](docs/screenshots/home_light.png) | ![Cues over a news app](docs/screenshots/over_app.png) | ![Horizon style](docs/screenshots/home_dark.png) |

<sub>Screenshots are rendered by `tool/screenshots_test.dart` with the real Rust engine running its demo drive (left curve, braking).</sub>

## What it does

* **Cues over every app.** A transparent, touch-through overlay draws the cues on top of
  whatever you are using. Taps go straight through to the app underneath.
* **Automatic mode.** The cues appear on their own when the phone senses a moving
  vehicle and fade away after you get out. Detection runs on-device from the motion
  sensors, with no Google Play services, location permission or network.
* **Physically honest motion.** Cues drift the way your body is pushed: up when the car
  brakes, down when it pulls away, sideways in curves. They work with the phone flat on
  your lap, held upright, or anywhere in between, in portrait or landscape.

### Beyond the iPhone feature

| | iPhone | Motion Cues for Android |
|---|---|---|
| Styles | Dots | **Dots, Field** (whole-screen grid), **Horizon** (artificial horizon) |
| Look | Fixed | **7 colours** (including adaptive), **size, amount, opacity** |
| Strength | Fixed | **Sensitivity** slider (0.25× to 3×) |
| Clutter | Always visible when on | Optional **fade out at steady speed** |
| Try it parked | — | **Live preview + Demo drive** |
| Battery | — | Overlay sleeps (1 check/s) while no vehicle is detected; sensors at 50 Hz |

## How it works

```
┌──────────────── Android process ─────────────────────────────────────────────┐
│                                                                              │
│  Rust: libvmc_core.so                       Flutter (Dart)                   │
│  ┌────────────────────────────────┐   FFI   ┌──────────────────────────────┐ │
│  │ sensor thread (NDK ASensor)    │ ◄─────► │ main isolate: app + preview  │ │
│  │  → gravity fusion (gyro+accel) │         ├──────────────────────────────┤ │
│  │  → screen-relative projection  │ ◄─────► │ overlay isolate: cues drawn  │ │
│  │  → spring–damper cue physics   │         │ over other apps              │ │
│  │  → vehicle detector            │         └──────────────────────────────┘ │
│  └────────────────────────────────┘                                          │
└──────────────────────────────────────────────────────────────────────────────┘
```

1. **Sensors (Rust, `rust/src/android.rs`).** A dedicated thread reads the
   accelerometer and gyroscope straight from the NDK (`libandroid.so`). No Java,
   Kotlin or sensor plugin is involved.
2. **Gravity fusion (`fusion.rs`).** A complementary filter tracks "up" in the phone's
   frame. The gyroscope follows tilts instantly and the accelerometer removes drift.
   Subtracting gravity leaves the vehicle's own acceleration.
3. **Projection (`cues.rs`).** That acceleration is split into *forward* and *sideways*
   relative to the viewer. Forward is worked out from the phone's top edge and screen
   normal, so it holds for any grip.
4. **Cue physics (`cues.rs`).** The cues behave like small masses on springs, pushed by
   the inertial force. This makes the motion smooth, bounded and natural.
5. **Vehicle detection (`detector.rs`).** Each second is classified as *still*,
   *walking/handling*, *vehicle-like* or *other*. Consistent vehicle evidence, plus a
   couple of smooth horizontal pushes such as pulling away or braking, switches
   Automatic mode on. Walking switches it off. Stopping at a red light does not.
6. **Rendering (Dart, `lib/src/cues/`).** A `CustomPainter` driven by a `Ticker` reads
   one 36-byte frame per vsync from Rust over `dart:ffi`.

The Rust library is compiled automatically by a Dart **build hook** (`hook/build.dart`)
whenever you run `flutter run`, `flutter build` or `flutter test`. There is no manual
Cargo step.

## Build and run

Prerequisites:

* Flutter **3.50+** (Dart 3.14+)
* Rust via [rustup](https://rustup.rs), plus the Android targets:
  ```sh
  rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
  ```
* Android SDK with **NDK 28.2.13676358** (Android Studio → SDK Manager → SDK Tools → NDK).
  Flutter tells you if the version is missing.

Then:

```sh
flutter run                  # on a connected phone
flutter build apk --release  # build/app/outputs/flutter-apk/app-release.apk
```

On first launch choose **Automatic** or **Always**, then allow **Display over other
apps** when Android asks. Use **Demo drive** to see the cues move without driving.

### Tests

```sh
(cd rust && cargo test)   # 30 tests: fusion, projection, physics, detector, C ABI
flutter test              # 29 tests: settings, painter, home screen, overlay, Rust via FFI
flutter test tool/screenshots_test.dart   # regenerate docs/screenshots
```

## Project layout

```
rust/                    Rust motion engine (no third-party crates)
  src/android.rs           NDK sensor thread
  src/fusion.rs            gravity estimation
  src/cues.rs              screen projection + spring physics
  src/detector.rs          vehicle detection
  src/sim.rs               scripted demo drive
  src/engine.rs            ties it together (pure, testable)
  src/ffi.rs               C ABI used by Dart
hook/build.dart          builds the Rust crate with Cargo for the target ABI
lib/
  main.dart                app entry + `overlayMain` entry for the overlay window
  src/engine/              FFI bindings (`@Native`) and a Dart-friendly wrapper
  src/cues/                CuePainter (dots, field, horizon) + CueLayer
  src/overlay/             overlay isolate and the app-side controller
  src/ui/                  home screen and preview
  src/settings.dart        settings model and persistence
test/                    Dart tests
tool/                    screenshot generator
android/                 Flutter's standard Android project (manifest, icon, Gradle)
```

### "Flutter and Rust only"

All app code is Dart and Rust. The rest is what any Flutter Android app needs:

* `android/` is the standard project generated by `flutter create`: Gradle files, the
  manifest, resources and the stock one-line `MainActivity.kt`. No Kotlin or Java was
  written for this app.
* The overlay window comes from the
  [`flutter_overlay_window`](https://pub.dev/packages/flutter_overlay_window) Flutter
  plugin. Settings are saved with `shared_preferences`. Motion sensing does not use a
  plugin: the Rust engine reads the sensors itself.

## Permissions and privacy

| Permission | Why |
|---|---|
| Display over other apps | Draw cues on top of other apps (you grant it in system settings) |
| Foreground service (special use) | Keep the overlay alive; shows a silent "Motion Cues" notification |

No internet, location, account, ads or analytics. Motion data never leaves the phone.

## Limitations

* Automatic detection is a heuristic tuned on synthetic data. It needs about 20 seconds
  of driving to switch on, and it can be fooled, for example by a phone resting on a
  vibrating surface while it is being moved. Use **Always** if it does not suit you.
* After a phone restart, open the app once to bring the overlay back.
* Android does not allow overlays on a few system screens, such as permission dialogs.
* Built and tested for Android. The engine and UI are portable, but iOS would need a
  different overlay mechanism.

## Tuning

The feel of the cues is set by a few constants:

* `rust/src/cues.rs`: `REFERENCE_ACCEL` (strength), `OMEGA`/`ZETA` (spring feel),
  `INPUT_TAU` (smoothing)
* `rust/src/detector.rs`: vehicle-detection thresholds and timing
* `lib/src/cues/cue_painter.dart`: cue layout and travel distance
