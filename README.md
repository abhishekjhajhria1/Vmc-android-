# Motion Cues for Android

**Vehicle motion cues for Android users**: animated dots that move with the car so
your eyes and inner ear agree, reducing motion sickness while you read or watch in
a moving vehicle. It is inspired by the iPhone's *Vehicle Motion Cues*, rebuilt for
Android with **Flutter** (UI) and **Rust** (motion engine), and extended with what
motion-sickness research says works best (see [Research behind it](#research-behind-it)).

| App | Cues over another app | Horizon style, dark |
|:---:|:---:|:---:|
| ![Home screen](docs/screenshots/home_light.png) | ![Cues over a news app](docs/screenshots/over_app.png) | ![Horizon style](docs/screenshots/home_dark.png) |
| **Comfort meter** | **Break reminder** | **Breathing exercise** |
| ![Comfort meter](docs/screenshots/comfort.png) | ![Break reminder over an app](docs/screenshots/break_reminder.png) | ![Breathing exercise](docs/screenshots/breathing.png) |

<sub>Top row: rendered by `tool/screenshots_test.dart` with the real Rust engine running its demo drive (left curve, braking). Bottom row: the same tool with example values for a winding road about fifteen minutes in.</sub>

## What it does

* **Cues over every app.** A transparent, touch-through overlay draws the cues on top of
  whatever you are using. Taps go straight through to the app underneath.
* **Automatic mode.** The cues appear on their own when the phone senses a moving
  vehicle and fade away after you get out. Detection runs on-device from the motion
  sensors, with no Google Play services, location permission or network.
* **Physically honest motion.** Cues drift the way your body is pushed: up when the car
  brakes, down when it pulls away, sideways in curves. They work with the phone flat on
  your lap, held upright, or anywhere in between, in portrait or landscape.
* **Cues that keep pace instead of trailing.** Studies find cues help most when they
  match, or even come before, what you feel. A plain spring animation trails the motion
  by about three quarters of a second; the engine's anticipatory dynamics cut that to
  about 0.17 s by default, and an **Anticipation** slider goes further.
* **A horizon that stays level with the world.** The Horizon style counter-rotates as
  you tilt the phone, the one kind of horizon shown to reduce sickness.
* **Comfort meter and break reminders.** A model of how motion sickness builds up
  estimates the ride's *motion dose*. When it climbs, a short note over your apps
  suggests looking at the horizon and shows a breathing pacer for a few breaths.
* **Breathing exercise.** Paced slow breathing at six breaths a minute, with a light
  vibration at each change, as used in the breathing studies.

### Beyond the iPhone feature

| | iPhone | Motion Cues for Android |
|---|---|---|
| Styles | Dots | **Dots, Field** (whole-screen grid), **Horizon** (artificial horizon) |
| Look | Fixed | **7 colours** (including adaptive), **size, amount, opacity** |
| Strength | Fixed | **Sensitivity** slider (0.25× to 3×) |
| Timing | Not published | **Anticipatory** dynamics: ~0.17 s behind a 0.2 Hz sway by default instead of ~0.75 s for a plain spring; adjustable |
| Horizon | — | **Earth-fixed** artificial horizon |
| Ride awareness | — | **Motion dose** estimate (frequency-weighted, accumulates and recovers over minutes) |
| When it gets bad | — | **Break reminders** with a built-in breathing pacer, and a **breathing exercise** |
| Clutter | Always visible when on | Optional **fade out at steady speed** |
| Try it parked | — | **Live preview + Demo drive** |
| Battery | — | Overlay sleeps (1 check/s) while no vehicle is detected; sensors at 50 Hz |

Google has started rolling out a similar *Motion Assist* in Android 17 on some Pixel
phones. This app runs on Android 7.0 and later, on any phone with an accelerometer.

## How it works

```
┌──────────────── Android process ─────────────────────────────────────────────┐
│                                                                              │
│  Rust: libvmc_core.so                       Flutter (Dart)                   │
│  ┌────────────────────────────────┐   FFI   ┌──────────────────────────────┐ │
│  │ sensor thread (NDK ASensor)    │ ◄─────► │ main isolate: app + preview  │ │
│  │  → gravity fusion (gyro+accel) │         ├──────────────────────────────┤ │
│  │  → screen-relative projection  │ ◄─────► │ overlay isolate: cues drawn  │ │
│  │  → anticipatory cue physics    │         │ over other apps + reminders  │ │
│  │  → vehicle detector            │         └──────────────────────────────┘ │
│  │  → motion-sickness dose model  │                                          │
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
   the inertial force. This makes the motion smooth, bounded and natural. A plain spring
   lags, so two terms scaled by *Anticipation* remove the lag: velocity feed-forward
   (the damper resists motion relative to the target, not all motion) and a short jerk
   lead (the target is extrapolated along the trend of the acceleration). Two cascaded
   input filters remove road buzz with less delay than one slower filter.
5. **Vehicle detection (`detector.rs`).** Each second is classified as *still*,
   *walking/handling*, *vehicle-like* or *other*. Consistent vehicle evidence, plus a
   couple of smooth horizontal pushes such as pulling away or braking, switches
   Automatic mode on. Walking switches it off. Stopping at a red light does not.
6. **Motion dose (`comfort.rs`).** The horizontal acceleration is weighted flat from
   0.0315 Hz to 0.25 Hz, where people are most sensitive, and falls off outside that band.
   The result goes through the accumulation stage of the subjective vertical conflict
   model: a Hill function with half effect at 0.5 m/s², then a second-order lag with a
   720 s time constant (Bos & Bles 1998). The dose only accrues while the detector is
   confident you are in a vehicle, and it recovers when you are not.
7. **Level horizon (`engine.rs`).** The angle of gravity in the screen plane gives the
   rotation that keeps the drawn horizon level with the real one. It fades to flat when
   the phone lies flat.
8. **Rendering (Dart, `lib/src/cues/`).** A `CustomPainter` driven by a `Ticker` reads
   one 48-byte frame per vsync from Rust over `dart:ffi`. The overlay also polls the
   dose every 5 s to decide on break reminders (`lib/src/comfort/`).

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
(cd rust && cargo test)   # 43 tests: fusion, projection, physics (incl. lag at 0.2 Hz), dose, detector, C ABI
flutter test              # 44 tests: settings, painter, home screen, overlay, reminders, Rust via FFI
flutter test tool/screenshots_test.dart   # regenerate docs/screenshots
```

## Project layout

```
rust/                    Rust motion engine (no third-party crates)
  src/android.rs           NDK sensor thread
  src/fusion.rs            gravity estimation
  src/cues.rs              screen projection + anticipatory spring physics
  src/comfort.rs           motion-sickness dose model
  src/detector.rs          vehicle detection
  src/sim.rs               scripted demo drive
  src/engine.rs            ties it together (pure, testable)
  src/ffi.rs               C ABI used by Dart
hook/build.dart          builds the Rust crate with Cargo for the target ABI
lib/
  main.dart                app entry + `overlayMain` entry for the overlay window
  src/engine/              FFI bindings (`@Native`) and a Dart-friendly wrapper
  src/cues/                CuePainter (dots, field, horizon) + CueLayer
  src/comfort/             break reminders, dose levels, breathing pacer
  src/overlay/             overlay isolate and the app-side controller
  src/ui/                  home screen, preview and breathing exercise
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

## Research behind it

Each feature beyond the basic cues follows a published finding. The evidence base is
still small: most studies are short, involve tens of people, and report moderate
average effects with large differences between people.

| Finding | What the app does |
|---|---|
| Moving visual cues at the screen edge, driven by the vehicle's acceleration, reduced passengers' carsickness in a driving simulator and a real car without hurting task performance ([Int. J. Human–Computer Interaction, 2024](https://www.tandfonline.com/doi/full/10.1080/10447318.2024.2359204); see also [Bubble Margin](https://www.semanticscholar.org/paper/Bubble-Margin:-Motion-Sickness-Prevention-While-on-Meschtscherjakov-Strumegger/b451cda0784cec2611906d4eaa9243b0a6ed4422)). | The core cues, at the edges or as a field. |
| Cues that tell passengers what is coming reduce sickness: peripheral and anticipatory visual cues ([de Winkel et al., Applied Ergonomics](https://publications.tno.nl/publication/34637359/PRaw0I/winkel-2020-efficacy.pdf)), auditory cues 1 s ahead ([Kuiper et al., 2019](https://researchonline.rca.ac.uk/4350/1/Kuiper%20et%20al.%202019%20-%20Unpredictable%20Motion%20Auditory%20motion%20cues.pdf)), and anticipatory cues on real roads ([Reuten et al., 2024](https://personal.fgb.vu.nl/~jsmeets/2024/Anticipation_sickness_road-TRA04.pdf)). Being able to anticipate motion is a central theme ([Diels & Bos](https://researchonline.rca.ac.uk/4840/1/Diels%20Bos_Great%20Expectations_HCII21.pdf)). | Phone sensors cannot see the road ahead, so true preview is not possible. Instead the cue dynamics are designed to never lag: velocity feed-forward plus a jerk lead. With the default setting the cue reaches half its travel 0.5 s sooner on braking (0.55 s vs 1.05 s), with about 16% overshoot. |
| Horizontal sway around 0.2 Hz is the most nauseogenic ([fore-aft](https://core.ac.uk/works/8396757), [2021 fore-aft study](https://link.springer.com/doi/10.1007/s00221-021-06093-w)); sensitivity to lateral acceleration is roughly flat from 0.0315 Hz to 0.25 Hz ([lateral](https://core.ac.uk/works/412108)). | The dose model weights acceleration by that band, so a winding road counts heavily and road buzz barely at all. The lag tests check 0.2 Hz specifically. |
| Sickness builds up and recovers over many minutes. The subjective vertical conflict model ([Bos & Bles, 1998](https://research.vu.nl/en/publications/modelling-motion-sickness-and-subjective-vertical-mismatch-detail/)) passes the conflict through a Hill function (b = 0.5 m/s², n = 2) and a second-order lag (τ = 720 s); the parameters are as tabulated in [Liu, Inoue & Wada, 2023](https://arxiv.org/pdf/2302.08642). | Same accumulation stage, published parameters. The full model's vestibular conflict is approximated by the band-weighted acceleration, so the dose is an estimate for pacing reminders, not a prediction of who will be sick. |
| Only an earth-fixed horizon, not one tied to the head, significantly reduced visually induced sickness ([Hemmerich, Keshavarz & Hecht, 2020](https://www.frontiersin.org/journals/virtual-reality/articles/10.3389/frvir.2020.582095/pdf)); an artificial-horizon display reduced sickness during computer work on a moving platform ([Bos, 2012](https://publications.tno.nl/publication/101097/No1dby/bos-2012-optimising.pdf)). | The Horizon style stays level with the real horizon as you tilt the phone. |
| Slow diaphragmatic breathing, trained at six breaths a minute, reduced motion sickness and raised heart-rate variability ([Stromberg et al., 2015](https://pubmed.ncbi.nlm.nih.gov/25945662/)); controlled breathing delayed sickness during real motion ([2003](https://core.ac.uk/works/8405727)). | Breathing exercise (4 s in, 6 s out) and a small pacer in each break reminder. |
| Breaks from the screen and a view of the road are classic advice, and a [2025 test-track study](https://www.sciencedirect.com/science/article/abs/pii/S1369847825001548) evaluated countermeasures in real cars. Adding music, scent and airflow to visual cues showed no extra benefit ([Applied Ergonomics](https://pubmed.ncbi.nlm.nih.gov/39486345)). | Break reminders suggest looking at the horizon. Nothing was built around music or ambience. |

## Permissions and privacy

| Permission | Why |
|---|---|
| Display over other apps | Draw cues on top of other apps (you grant it in system settings) |
| Foreground service (special use) | Keep the overlay alive; shows a silent "Motion Cues" notification |

No internet, location, account, ads or analytics. Motion data never leaves the phone.

## Limitations

* The motion dose is a research-inspired estimate, not a medical measurement, and Motion
  Cues is not a medical device. Its thresholds have not been validated against real rides
  yet, and susceptibility varies a lot between people.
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
  `INPUT_TAU` (smoothing), `MAX_LEAD`/`JERK_TAU` (anticipation)
* `rust/src/comfort.rs`: frequency band, Hill constant and accumulation time constant
* `lib/src/comfort/comfort_nudge.dart`: reminder thresholds and duration
* `rust/src/detector.rs`: vehicle-detection thresholds and timing
* `lib/src/cues/cue_painter.dart`: cue layout and travel distance
