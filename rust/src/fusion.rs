//! Gravity estimation: separates "which way is up" from the vehicle's motion.
//!
//! An accelerometer measures gravity plus every acceleration of the device.
//! To show motion cues we need the second part alone, so we keep a running
//! estimate of the "up" direction in the device's own coordinate frame:
//!
//! * the gyroscope (when present) rotates the estimate as the phone turns,
//!   which keeps it correct while the phone is tilted or picked up;
//! * the accelerometer slowly pulls the estimate back towards the measured
//!   direction, which removes gyroscope drift.
//!
//! This is a classic complementary filter. The time constants are long enough
//! that a braking car or a curve is treated as motion, not as a tilt.

use crate::math::{STANDARD_GRAVITY, Vec3, smoothing_factor};

/// How quickly the accelerometer corrects the estimate when a gyroscope keeps
/// it aligned between corrections.
const TAU_WITH_GYRO: f32 = 4.0;
/// Without a gyroscope only the accelerometer is available, so the estimate
/// must follow it faster to keep up with the phone being tilted.
const TAU_WITHOUT_GYRO: f32 = 0.8;
/// Time constant for tracking the sensor's gravity magnitude. Cheap sensors
/// are often a few percent off 9.81 m/s².
const TAU_MAGNITUDE: f32 = 10.0;
/// A gyroscope reading older than this is treated as missing.
const GYRO_STALE_NS: i64 = 200_000_000;
/// Largest step we integrate in one go; longer gaps mean the stream paused.
const MAX_STEP_S: f32 = 0.1;

#[derive(Clone, Debug)]
pub struct GravityEstimator {
    up: Vec3,
    magnitude: f32,
    initialized: bool,
    last_accel_ns: Option<i64>,
    last_gyro_ns: Option<i64>,
}

impl Default for GravityEstimator {
    fn default() -> Self {
        Self::new()
    }
}

impl GravityEstimator {
    pub fn new() -> Self {
        Self {
            up: Vec3::Y,
            magnitude: STANDARD_GRAVITY,
            initialized: false,
            last_accel_ns: None,
            last_gyro_ns: None,
        }
    }

    /// Unit vector pointing away from the Earth, in device coordinates.
    pub fn up(&self) -> Vec3 {
        self.up
    }

    pub fn is_initialized(&self) -> bool {
        self.initialized
    }

    /// True when a gyroscope sample arrived shortly before `t_ns`.
    pub fn has_recent_gyro(&self, t_ns: i64) -> bool {
        matches!(self.last_gyro_ns, Some(g) if (t_ns - g).abs() < GYRO_STALE_NS)
    }

    /// Feed one gyroscope sample (rad/s, device frame, Android sign convention:
    /// positive = counter-clockwise when looking down the axis).
    pub fn on_gyro(&mut self, t_ns: i64, omega: Vec3) {
        if !omega.is_finite() {
            return;
        }
        let dt = match self.last_gyro_ns {
            Some(prev) => ((t_ns - prev) as f32 * 1e-9).clamp(0.0, MAX_STEP_S),
            None => 0.0,
        };
        self.last_gyro_ns = Some(t_ns);
        if !self.initialized || dt == 0.0 {
            return;
        }
        // A world-fixed vector seen from a rotating device turns the other way:
        // d(up)/dt = -omega × up = up × omega.
        if let Some(rotated) = (self.up + self.up.cross(omega) * dt).normalized() {
            self.up = rotated;
        }
    }

    /// Feed one accelerometer sample (m/s², device frame, including gravity).
    pub fn on_accel(&mut self, t_ns: i64, accel: Vec3) {
        if !accel.is_finite() {
            return;
        }
        let dt = match self.last_accel_ns {
            Some(prev) => ((t_ns - prev) as f32 * 1e-9).clamp(0.0, MAX_STEP_S),
            None => 0.0,
        };
        self.last_accel_ns = Some(t_ns);

        let len = accel.length();
        let Some(dir) = accel.normalized() else {
            return; // free fall or a broken sample: nothing to learn from
        };
        if !self.initialized {
            self.up = dir;
            self.magnitude = len;
            self.initialized = true;
            return;
        }

        let tau = if self.has_recent_gyro(t_ns) {
            TAU_WITH_GYRO
        } else {
            TAU_WITHOUT_GYRO
        };
        let k = smoothing_factor(dt, tau);
        if let Some(blended) = (self.up + (dir - self.up) * k).normalized() {
            self.up = blended;
        }
        self.magnitude += (len - self.magnitude) * smoothing_factor(dt, TAU_MAGNITUDE);
    }

    /// The device's own acceleration (gravity removed), m/s², device frame.
    pub fn linear(&self, accel: Vec3) -> Vec3 {
        accel - self.up * self.magnitude
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const STEP_NS: i64 = 20_000_000; // 50 Hz

    #[test]
    fn converges_to_measured_gravity() {
        let mut g = GravityEstimator::new();
        for i in 0..500 {
            g.on_accel(i * STEP_NS, Vec3::new(0.0, 0.0, 9.81));
        }
        assert!((g.up() - Vec3::Z).length() < 1e-3);
        assert!(g.linear(Vec3::new(0.0, 0.0, 9.81)).length() < 0.05);
    }

    #[test]
    fn gyroscope_tracks_rotation() {
        // Phone upright in portrait, then rotated a quarter turn
        // counter-clockwise about the screen normal within one second.
        let mut g = GravityEstimator::new();
        g.on_accel(0, Vec3::new(0.0, 9.81, 0.0));
        let rate = core::f32::consts::FRAC_PI_2; // rad/s for 1 s
        for i in 0..=50 {
            g.on_gyro(i * STEP_NS, Vec3::new(0.0, 0.0, rate));
        }
        // The right edge of the phone (+x) now points up.
        assert!((g.up() - Vec3::X).length() < 0.05, "up = {:?}", g.up());
    }

    #[test]
    fn sustained_braking_is_not_mistaken_for_tilt() {
        // With a gyroscope present, 3 s of firm braking should still show up
        // as mostly linear acceleration, not as the phone tilting.
        let mut g = GravityEstimator::new();
        let mut t = 0;
        for _ in 0..200 {
            g.on_gyro(t, Vec3::ZERO);
            g.on_accel(t, Vec3::new(0.0, 9.81, 0.0));
            t += STEP_NS;
        }
        let braking = Vec3::new(0.0, 9.81, 3.0); // decelerating towards +z
        let mut after_1s = Vec3::ZERO;
        let mut after_3s = Vec3::ZERO;
        for i in 1..=150 {
            g.on_gyro(t, Vec3::ZERO);
            g.on_accel(t, braking);
            if i == 50 {
                after_1s = g.linear(braking);
            }
            after_3s = g.linear(braking);
            t += STEP_NS;
        }
        assert!(after_1s.z > 2.2, "linear z after 1 s = {}", after_1s.z);
        assert!(after_3s.z > 1.2, "linear z after 3 s = {}", after_3s.z);
    }
}
