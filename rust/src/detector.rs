//! "Am I in a moving vehicle?" from the motion sensors alone.
//!
//! Every second we summarise the motion in a few numbers and sort the
//! second into one of four kinds:
//!
//! * **walking / handling**: strong vertical bouncing, or the phone being
//!   turned around quickly;
//! * **still**: almost no vibration at all (desk, parked car with the engine off);
//! * **vehicle-like**: steady low-level vibration from the road or engine,
//!   with the phone held fairly steady;
//! * anything else.
//!
//! Vehicle-like seconds build up a score, the others drain it, and the
//! state only flips after the evidence has been consistent for a while.
//! Real trips also contain smooth horizontal pushes (pulling away, braking,
//! curves) that hand tremor does not produce, so we also need a couple of those
//! before we decide we are on the road.
//!
//! This is a heuristic. It needs no Google Play services and no location
//! permission, and it uses no network.

use crate::math::{Vec3, is_positive, smoothing_factor};

const WINDOW_S: f32 = 1.0;
const VIB_TAU: f32 = 0.25;
const HORIZ_TAU: f32 = 0.5;

const STILL_VIBRATION: f32 = 0.035; // m/s² RMS
const STILL_HORIZONTAL: f32 = 0.06;
const MAX_VEHICLE_VIBRATION: f32 = 2.5;
const WALK_VERTICAL_RMS: f32 = 1.6;
const WALK_VERTICAL_PEAK: f32 = 6.0;
const HANDLING_GYRO_RMS: f32 = 1.2; // rad/s
const STEADY_GYRO_RMS: f32 = 0.6;
const PUSH_HORIZONTAL: f32 = 0.35; // m/s² sustained over a window
const PUSH_GYRO_RMS: f32 = 0.5;

const SCORE_MAX: f32 = 60.0;
const SCORE_ENTER: f32 = 20.0;
const SCORE_EXIT: f32 = 2.0;
const PUSHES_REQUIRED: f32 = 2.0;
/// Pushes are forgotten with this time constant (seconds).
const PUSH_MEMORY_S: f32 = 90.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WindowKind {
    Still,
    Vehicle,
    Walking,
    Other,
}

/// Summary of one analysis window, exposed for tests and tuning.
#[derive(Clone, Copy, Debug, Default)]
pub struct WindowStats {
    pub vibration_rms: f32,
    pub vertical_rms: f32,
    pub vertical_peak: f32,
    pub horizontal_rms: f32,
    pub gyro_rms: f32,
}

impl WindowStats {
    pub fn classify(&self) -> WindowKind {
        if self.gyro_rms > HANDLING_GYRO_RMS
            || self.vertical_rms > WALK_VERTICAL_RMS
            || self.vertical_peak > WALK_VERTICAL_PEAK
        {
            WindowKind::Walking
        } else if self.vibration_rms < STILL_VIBRATION && self.horizontal_rms < STILL_HORIZONTAL {
            WindowKind::Still
        } else if self.vibration_rms <= MAX_VEHICLE_VIBRATION && self.gyro_rms < STEADY_GYRO_RMS {
            WindowKind::Vehicle
        } else {
            WindowKind::Other
        }
    }

    /// A smooth horizontal push, as when a car pulls away, brakes or turns.
    pub fn is_push(&self) -> bool {
        self.horizontal_rms > PUSH_HORIZONTAL && self.gyro_rms < PUSH_GYRO_RMS
    }
}

#[derive(Clone, Debug, Default)]
struct Accumulator {
    time: f32,
    count: u32,
    sum_vib2: f32,
    sum_v: f32,
    sum_v2: f32,
    peak_v: f32,
    sum_h2: f32,
    sum_gyro2: f32,
}

#[derive(Clone, Debug, Default)]
pub struct VehicleDetector {
    fast: Vec3,
    horizontal: Vec3,
    acc: Accumulator,
    score: f32,
    pushes: f32,
    in_vehicle: bool,
    last: WindowStats,
    last_kind: Option<WindowKind>,
}

impl VehicleDetector {
    pub fn new() -> Self {
        Self::default()
    }

    /// Feed one sample: `dt` seconds since the previous one, the linear
    /// acceleration and "up" (device frame), and the gyroscope rate (rad/s).
    pub fn push(&mut self, dt: f32, linear: Vec3, up: Vec3, gyro_rate: f32) {
        if !is_positive(dt) || !linear.is_finite() || !gyro_rate.is_finite() {
            return;
        }
        let dt = dt.min(0.1);

        // High-frequency part = sample minus its own short-term average.
        self.fast += (linear - self.fast) * smoothing_factor(dt, VIB_TAU);
        let vibration = linear - self.fast;

        let vertical = linear.dot(up);
        let horizontal_now = linear.reject(up);
        self.horizontal += (horizontal_now - self.horizontal) * smoothing_factor(dt, HORIZ_TAU);

        let a = &mut self.acc;
        a.time += dt;
        a.count += 1;
        a.sum_vib2 += vibration.length_squared();
        a.sum_v += vertical;
        a.sum_v2 += vertical * vertical;
        a.peak_v = a.peak_v.max(vertical.abs());
        a.sum_h2 += self.horizontal.length_squared();
        a.sum_gyro2 += gyro_rate * gyro_rate;

        if a.time >= WINDOW_S {
            self.close_window();
        }
    }

    fn close_window(&mut self) {
        let a = core::mem::take(&mut self.acc);
        let n = a.count.max(1) as f32;
        let mean_v = a.sum_v / n;
        let stats = WindowStats {
            vibration_rms: (a.sum_vib2 / n).sqrt(),
            vertical_rms: (a.sum_v2 / n - mean_v * mean_v).max(0.0).sqrt(),
            vertical_peak: a.peak_v,
            horizontal_rms: (a.sum_h2 / n).sqrt(),
            gyro_rms: (a.sum_gyro2 / n).sqrt(),
        };
        let kind = stats.classify();

        self.pushes *= (-a.time / PUSH_MEMORY_S).exp();
        if kind == WindowKind::Vehicle && stats.is_push() {
            self.pushes += 1.0;
        }
        self.score += match kind {
            WindowKind::Vehicle => {
                if stats.is_push() {
                    2.0
                } else {
                    1.0
                }
            }
            // A red light should not end the trip; a minute stopped costs ~20 s.
            WindowKind::Still => -0.3,
            WindowKind::Walking => -4.0,
            WindowKind::Other => -1.0,
        };
        self.score = self.score.clamp(0.0, SCORE_MAX);

        if !self.in_vehicle && self.score >= SCORE_ENTER && self.pushes >= PUSHES_REQUIRED {
            self.in_vehicle = true;
        } else if self.in_vehicle && self.score <= SCORE_EXIT {
            self.in_vehicle = false;
        }
        self.last = stats;
        self.last_kind = Some(kind);
    }

    pub fn in_vehicle(&self) -> bool {
        self.in_vehicle
    }

    /// 0..1, how close we are to (or how firmly we are in) the vehicle state.
    pub fn confidence(&self) -> f32 {
        if self.in_vehicle {
            (0.6 + 0.4 * self.score / SCORE_MAX).min(1.0)
        } else {
            let score_part = (self.score / SCORE_ENTER).min(1.0);
            let push_part = (self.pushes / PUSHES_REQUIRED).min(1.0);
            0.6 * score_part.min(push_part)
        }
    }

    pub fn last_window(&self) -> (WindowStats, Option<WindowKind>) {
        (self.last, self.last_kind)
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sim::drive_profile;
    use crate::testing::Rng;

    const DT: f32 = 0.02;

    fn run(det: &mut VehicleDetector, seconds: f32, mut sample: impl FnMut(f32) -> (Vec3, f32)) {
        let steps = (seconds / DT) as usize;
        for i in 0..steps {
            let (lin, gyro) = sample(i as f32 * DT);
            det.push(DT, lin, Vec3::Z, gyro);
        }
    }

    fn still(rng: &mut Rng) -> impl FnMut(f32) -> (Vec3, f32) + '_ {
        move |_| (rng.vec3(0.01), rng.normal() * 0.002)
    }

    fn walking(rng: &mut Rng) -> impl FnMut(f32) -> (Vec3, f32) + '_ {
        move |t| {
            let step = (t * 2.0 * core::f32::consts::PI * 1.9).sin();
            let lin = Vec3::new(0.8 * step, 0.4 * step, 3.2 * step) + rng.vec3(0.3);
            (lin, 1.4 + 0.4 * rng.normal())
        }
    }

    fn driving(rng: &mut Rng) -> impl FnMut(f32) -> (Vec3, f32) + '_ {
        move |t| {
            let (lat, long) = drive_profile(t);
            let road = rng.vec3(0.12);
            (
                Vec3::new(lat, long, 0.0) + road,
                0.05 + 0.03 * rng.normal().abs(),
            )
        }
    }

    #[test]
    fn stays_off_when_still() {
        let mut rng = Rng::new(1);
        let mut d = VehicleDetector::new();
        run(&mut d, 120.0, still(&mut rng));
        assert!(!d.in_vehicle());
        assert_eq!(d.last_window().1, Some(WindowKind::Still));
    }

    #[test]
    fn stays_off_when_walking() {
        let mut rng = Rng::new(2);
        let mut d = VehicleDetector::new();
        run(&mut d, 120.0, walking(&mut rng));
        assert!(!d.in_vehicle());
        assert_eq!(d.last_window().1, Some(WindowKind::Walking));
    }

    #[test]
    fn steady_vibration_alone_is_not_enough() {
        // A phone resting on a running washing machine: vibration but no pushes.
        let mut rng = Rng::new(3);
        let mut d = VehicleDetector::new();
        run(&mut d, 120.0, |_| (rng.vec3(0.15), 0.02));
        assert!(!d.in_vehicle());
    }

    #[test]
    fn detects_a_drive_then_a_walk() {
        let mut rng = Rng::new(4);
        let mut d = VehicleDetector::new();
        run(&mut d, 45.0, driving(&mut rng));
        assert!(d.in_vehicle(), "score/conf {}", d.confidence());
        assert!(d.confidence() > 0.6);

        // A minute at a red light keeps us in the vehicle.
        run(&mut d, 60.0, still(&mut rng));
        assert!(d.in_vehicle());

        // Getting out and walking ends it.
        run(&mut d, 40.0, walking(&mut rng));
        assert!(!d.in_vehicle());
    }
}
