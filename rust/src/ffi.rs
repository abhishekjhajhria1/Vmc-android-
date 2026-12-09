//! C ABI used by the Flutter app (`lib/src/engine/native.dart`).
//!
//! The process holds one shared engine. The main app's preview and the
//! overlay window run in separate Dart isolates in the same process; both
//! talk to this one engine, so they always show the same motion.

use std::sync::{LazyLock, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use crate::engine::{Engine, SensorStatus};
use crate::math::Vec3;

/// Bumped whenever the ABI below changes; Dart checks it at startup.
pub const ABI_VERSION: u32 = 2;

/// Sensor data older than this counts as stopped, and the cues glide home.
const STALE_AFTER: Duration = Duration::from_millis(300);

struct Global {
    engine: Engine,
    users: u32,
    last_sample: Option<Instant>,
    last_frame: Option<Instant>,
    #[cfg(target_os = "android")]
    sensors: Option<crate::android::SensorThread>,
}

static GLOBAL: LazyLock<Mutex<Global>> = LazyLock::new(|| {
    Mutex::new(Global {
        engine: Engine::new(),
        users: 0,
        last_sample: None,
        last_frame: None,
        #[cfg(target_os = "android")]
        sensors: None,
    })
});

fn global() -> MutexGuard<'static, Global> {
    // A panic aborts the process (panic = "abort"), so poisoning cannot
    // leave half-updated state behind; recover the guard regardless.
    GLOBAL
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// One frame of cue state. Field order and types must match `VmcFrame` in
/// `lib/src/engine/native.dart`.
#[repr(C)]
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct VmcFrame {
    pub offset_x: f32,
    pub offset_y: f32,
    pub velocity_x: f32,
    pub velocity_y: f32,
    pub lateral: f32,
    pub longitudinal: f32,
    pub intensity: f32,
    pub provocation: f32,
    pub dose: f32,
    pub horizon_roll: f32,
    pub vehicle_confidence: f32,
    pub in_vehicle: u8,
    pub simulating: u8,
    /// 0 = no motion sensors, 1 = accelerometer only, 2 = accelerometer + gyroscope.
    pub sensor_level: u8,
    /// 1 while sensor samples are arriving.
    pub live: u8,
}

const _: () = assert!(core::mem::size_of::<VmcFrame>() == 48);

#[cfg(target_os = "android")]
struct GlobalSink;

#[cfg(target_os = "android")]
impl crate::android::SensorSink for GlobalSink {
    fn status(&mut self, status: SensorStatus) {
        global().engine.note_sensors(status);
    }

    fn samples(&mut self, batch: &[crate::android::Sample]) {
        use crate::android::Sample;
        let mut g = global();
        for sample in batch {
            match *sample {
                Sample::Accel(t, v) => g.engine.push_accel(t, v),
                Sample::Gyro(t, v) => g.engine.push_gyro(t, v),
            }
        }
        if !batch.is_empty() {
            g.last_sample = Some(Instant::now());
        }
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn vmc_abi_version() -> u32 {
    ABI_VERSION
}

/// Register a user of the engine. The first user starts the motion sensors.
#[unsafe(no_mangle)]
pub extern "C" fn vmc_start() {
    let mut g = global();
    g.users = g.users.saturating_add(1);
    #[cfg(target_os = "android")]
    if g.sensors.is_none() {
        g.sensors = Some(crate::android::spawn(GlobalSink));
    }
}

/// Unregister a user. When the last one leaves, the sensors are released.
#[unsafe(no_mangle)]
pub extern "C" fn vmc_stop() {
    let mut g = global();
    g.users = g.users.saturating_sub(1);
    if g.users == 0 {
        #[cfg(target_os = "android")]
        {
            g.sensors = None; // the thread winds down on its own
        }
        g.engine.set_simulating(false);
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn vmc_set_sensitivity(value: f32) {
    global().engine.set_sensitivity(value);
}

/// 0 (cues trail the motion) … 1 (cues run slightly ahead of it).
#[unsafe(no_mangle)]
pub extern "C" fn vmc_set_anticipation(value: f32) {
    global().engine.set_anticipation(value);
}

#[unsafe(no_mangle)]
pub extern "C" fn vmc_set_landscape(landscape: u8) {
    global().engine.set_landscape(landscape != 0);
}

#[unsafe(no_mangle)]
pub extern "C" fn vmc_set_simulation(on: u8) {
    global().engine.set_simulating(on != 0);
}

/// Feed an accelerometer sample (m/s², device frame). Used by tests and by
/// platforms where the app supplies sensor data itself.
#[unsafe(no_mangle)]
pub extern "C" fn vmc_push_accel(t_ns: i64, x: f32, y: f32, z: f32) {
    let mut g = global();
    g.engine.push_accel(t_ns, Vec3::new(x, y, z));
    g.last_sample = Some(Instant::now());
}

/// Feed a gyroscope sample (rad/s, device frame).
#[unsafe(no_mangle)]
pub extern "C" fn vmc_push_gyro(t_ns: i64, x: f32, y: f32, z: f32) {
    let mut g = global();
    g.engine.push_gyro(t_ns, Vec3::new(x, y, z));
    g.last_sample = Some(Instant::now());
}

/// Current cue state. Call once per rendered frame.
#[unsafe(no_mangle)]
pub extern "C" fn vmc_frame() -> VmcFrame {
    let mut g = global();
    let now = Instant::now();
    let dt = g
        .last_frame
        .map_or(0.0, |t| now.saturating_duration_since(t).as_secs_f32())
        .min(0.1);
    g.last_frame = Some(now);

    let live = g
        .last_sample
        .is_some_and(|t| now.saturating_duration_since(t) < STALE_AFTER);
    if g.engine.simulating() {
        g.engine.step_simulation(dt);
    } else if !live {
        g.engine.relax(dt);
    }

    let s = g.engine.snapshot();
    let SensorStatus {
        accelerometer,
        gyroscope,
    } = s.sensors;
    VmcFrame {
        offset_x: s.offset[0],
        offset_y: s.offset[1],
        velocity_x: s.velocity[0],
        velocity_y: s.velocity[1],
        lateral: s.lateral,
        longitudinal: s.longitudinal,
        intensity: s.intensity,
        provocation: s.provocation,
        dose: s.dose,
        horizon_roll: s.horizon_roll,
        vehicle_confidence: s.vehicle_confidence,
        in_vehicle: s.in_vehicle as u8,
        simulating: s.simulating as u8,
        sensor_level: match (accelerometer, gyroscope) {
            (true, true) => 2,
            (true, false) => 1,
            _ => 0,
        },
        live: live as u8,
    }
}

/// Forget all motion history (gravity, cue position, vehicle detection).
#[unsafe(no_mangle)]
pub extern "C" fn vmc_reset() {
    global().engine.reset_motion();
}

#[cfg(test)]
mod tests {
    use super::*;

    // The engine is process-global; keep everything in one test so parallel
    // test threads cannot interfere.
    #[test]
    fn c_api_round_trip() {
        assert_eq!(vmc_abi_version(), ABI_VERSION);
        vmc_start();
        vmc_reset();
        vmc_set_sensitivity(1.0);
        vmc_set_anticipation(0.6);
        vmc_set_landscape(0);

        let mut t = 0i64;
        for i in 0..400 {
            let braking = if i >= 200 { 2.5 } else { 0.0 };
            vmc_push_gyro(t, 0.0, 0.0, 0.0);
            vmc_push_accel(t, 0.0, 9.81, braking);
            t += 10_000_000;
        }
        let f = vmc_frame();
        assert!(f.offset_y < -0.4, "{f:?}");
        assert_eq!(f.sensor_level, 2);
        assert_eq!(f.live, 1);
        assert_eq!(f.simulating, 0);
        assert!(f.horizon_roll.abs() < 0.05, "{f:?}");
        assert!(f.dose >= 0.0 && f.provocation >= 0.0, "{f:?}");

        vmc_set_simulation(1);
        assert_eq!(vmc_frame().simulating, 1);
        assert_eq!(vmc_frame().in_vehicle, 1);
        vmc_stop();
        // The last user leaving also ends the demo drive.
        assert_eq!(vmc_frame().simulating, 0);
    }
}
