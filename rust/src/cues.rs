//! Turning device-frame acceleration into on-screen cue motion.
//!
//! Two steps:
//!
//! 1. [`ScreenBasis`] works out which horizontal directions are "ahead" and
//!    "to the right" of the person looking at the screen, from the gravity
//!    direction and the current screen orientation.
//! 2. [`CuePhysics`] moves the cues like small masses on springs, pushed by
//!    the inertial force you feel. When the car brakes you are thrown
//!    forward, so the cues drift up (towards "ahead"); when it turns left you
//!    are pushed right, so the cues drift right. Matching what your inner ear
//!    feels with what your eyes see is what eases motion sickness.

use crate::math::{Vec3, is_positive, smoothing_factor, soft_clamp};

/// Which device edge is at the top of what the user sees.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScreenUp {
    /// Natural portrait: the device's top edge (+y) is up.
    Top,
    /// Landscape, with the device's right edge (+x) up.
    Right,
    /// Landscape, with the device's left edge (-x) up.
    Left,
}

impl ScreenUp {
    /// Device-frame vectors pointing to the top and to the right of the
    /// on-screen content.
    pub fn axes(self) -> (Vec3, Vec3) {
        match self {
            ScreenUp::Top => (Vec3::Y, Vec3::X),
            ScreenUp::Right => (Vec3::X, -Vec3::Y),
            ScreenUp::Left => (-Vec3::X, Vec3::Y),
        }
    }

    /// Pick the orientation that matches the UI, using gravity to tell the
    /// two landscape orientations apart. `previous` provides hysteresis so a
    /// phone lying flat does not flip between them.
    pub fn choose(landscape: bool, up: Vec3, previous: ScreenUp) -> ScreenUp {
        if !landscape {
            return ScreenUp::Top;
        }
        const SWITCH: f32 = 0.3; // ~17° of tilt before we change our mind
        match previous {
            ScreenUp::Right if up.x > -SWITCH => ScreenUp::Right,
            ScreenUp::Left if up.x < SWITCH => ScreenUp::Left,
            _ => {
                if up.x >= 0.0 {
                    ScreenUp::Right
                } else {
                    ScreenUp::Left
                }
            }
        }
    }
}

/// Horizontal (gravity-perpendicular) directions relative to the viewer.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ScreenBasis {
    /// Horizontal unit vector pointing where the viewer is looking.
    pub forward: Vec3,
    /// Horizontal unit vector pointing to the viewer's right.
    pub right: Vec3,
}

impl ScreenBasis {
    /// `up` is the unit "away from Earth" vector in device coordinates.
    ///
    /// A phone held in front of you, anywhere between flat on your lap and
    /// upright, has both its top edge and the into-the-screen direction (-z)
    /// leaning the way you face. Adding their horizontal parts gives a stable
    /// "ahead" direction across that whole range.
    pub fn from_gravity(up: Vec3, screen: ScreenUp) -> Option<ScreenBasis> {
        let (content_up, _) = screen.axes();
        let ahead = content_up.reject(up) + (-Vec3::Z).reject(up);
        let forward = ahead
            .normalized()
            .or_else(|| content_up.reject(up).normalized())?;
        let right = forward.cross(up).normalized()?;
        Some(ScreenBasis { forward, right })
    }

    /// Split a linear acceleration into (lateral, longitudinal) components:
    /// positive lateral = accelerating to the right, positive longitudinal =
    /// accelerating forward.
    pub fn project(&self, linear: Vec3) -> (f32, f32) {
        (linear.dot(self.right), linear.dot(self.forward))
    }
}

/// Input smoothing: two cascaded stages remove road buzz and hand tremor
/// (above ~1.5 Hz) with less delay than one slower stage would add.
const INPUT_TAU: f32 = 0.07;
/// Smoothing of the jerk (rate of change of acceleration) used for lead.
const JERK_TAU: f32 = 0.25;
/// Look-ahead, in seconds, added at full anticipation.
const MAX_LEAD: f32 = 0.2;
/// Spring natural frequency (rad/s) and damping ratio of the cue motion.
const OMEGA: f32 = 2.0 * core::f32::consts::PI * 0.45;
const ZETA: f32 = 0.9;
/// Acceleration that moves the cues by one unit at sensitivity 1.0.
/// 2.5 m/s² is a normal, unhurried stop or a gentle curve.
const REFERENCE_ACCEL: f32 = 2.5;
/// Cues never travel further than this many units from their rest position.
const MAX_OFFSET: f32 = 1.6;
/// Fastest the spring's target may move, in units per second. Guards the
/// feed-forward against jumps (a changed setting, a sensor glitch).
const MAX_TARGET_RATE: f32 = 8.0;
/// Integration sub-step, keeps the spring stable for any frame timing.
const MAX_SUBSTEP: f32 = 1.0 / 120.0;

/// How far ahead of the motion the cues run: 0 = a plain spring that trails
/// the motion (~0.75 s behind a 0.2 Hz sway), 1 = slightly ahead of it.
pub const DEFAULT_ANTICIPATION: f32 = 0.6;

/// Spring–damper model of the cue displacement, in screen units
/// (+x = right, +y = down, 1 unit ≈ the travel the UI allows per cue).
///
/// A plain spring always trails its input, and lag is exactly what research
/// on motion cues says to avoid: cues help most when they match, or even
/// precede, what the body feels (see README, "Research"). Two terms remove
/// the lag, both scaled by the anticipation setting:
///
/// * velocity feed-forward: the damper resists motion *relative to the
///   target* instead of all motion, so the cues keep pace with a changing
///   acceleration rather than being dragged behind it;
/// * jerk lead: the target is extrapolated along the current trend of the
///   acceleration, so the cues start moving as a manoeuvre builds up.
#[derive(Clone, Debug)]
pub struct CuePhysics {
    offset: [f32; 2],
    velocity: [f32; 2],
    stage1: [f32; 2],
    filtered: [f32; 2],
    jerk: [f32; 2],
    target: [f32; 2],
    anticipation: f32,
}

impl Default for CuePhysics {
    fn default() -> Self {
        Self {
            offset: [0.0; 2],
            velocity: [0.0; 2],
            stage1: [0.0; 2],
            filtered: [0.0; 2],
            jerk: [0.0; 2],
            target: [0.0; 2],
            anticipation: DEFAULT_ANTICIPATION,
        }
    }
}

impl CuePhysics {
    pub fn new() -> Self {
        Self::default()
    }

    /// 0..1, see [`DEFAULT_ANTICIPATION`].
    pub fn set_anticipation(&mut self, value: f32) {
        if value.is_finite() {
            self.anticipation = value.clamp(0.0, 1.0);
        }
    }

    pub fn anticipation(&self) -> f32 {
        self.anticipation
    }

    /// (feed-forward gain 0..1, lead time in seconds) for the current setting.
    fn lead_terms(&self) -> (f32, f32) {
        let a = self.anticipation;
        ((2.0 * a).min(1.0), (2.0 * a - 1.0).max(0.0) * MAX_LEAD)
    }

    /// Advance by `dt` seconds with the vehicle's (lateral, longitudinal)
    /// acceleration in m/s².
    pub fn step(&mut self, dt: f32, lateral: f32, longitudinal: f32, sensitivity: f32) {
        if !is_positive(dt) || !lateral.is_finite() || !longitudinal.is_finite() {
            return;
        }
        let dt = dt.min(0.25);
        let raw = [lateral, longitudinal];
        let k_in = smoothing_factor(dt, INPUT_TAU);
        let k_jerk = smoothing_factor(dt, JERK_TAU);
        let (feed_forward, lead) = self.lead_terms();
        let gain = sensitivity.max(0.0) / REFERENCE_ACCEL;

        let mut target_rate = [0.0; 2];
        for axis in 0..2 {
            self.stage1[axis] += (raw[axis] - self.stage1[axis]) * k_in;
            let before = self.filtered[axis];
            self.filtered[axis] += (self.stage1[axis] - self.filtered[axis]) * k_in;
            let jerk = (self.filtered[axis] - before) / dt;
            self.jerk[axis] += (jerk - self.jerk[axis]) * k_jerk;

            // Inertia: cues move opposite to the acceleration. Turning left
            // (lateral < 0) pushes them right; speeding up (longitudinal > 0)
            // pushes them towards the bottom of the screen.
            let sign = if axis == 0 { -1.0 } else { 1.0 };
            let predicted = self.filtered[axis] + lead * self.jerk[axis];
            let target = soft_clamp(sign * predicted * gain, MAX_OFFSET);
            target_rate[axis] =
                ((target - self.target[axis]) / dt).clamp(-MAX_TARGET_RATE, MAX_TARGET_RATE);
            self.target[axis] = target;
        }

        let steps = (dt / MAX_SUBSTEP).ceil().max(1.0) as u32;
        let h = dt / steps as f32;
        for _ in 0..steps {
            for (axis, rate) in target_rate.iter().enumerate() {
                let error = self.target[axis] - self.offset[axis];
                let slip = self.velocity[axis] - feed_forward * rate;
                let accel = OMEGA * OMEGA * error - 2.0 * ZETA * OMEGA * slip;
                self.velocity[axis] += accel * h; // semi-implicit Euler
                self.offset[axis] += self.velocity[axis] * h;
            }
        }
    }

    /// Let the cues glide back to rest, e.g. when sensor data stops.
    pub fn relax(&mut self, dt: f32) {
        self.stage1 = [0.0; 2];
        self.filtered = [0.0; 2];
        self.jerk = [0.0; 2];
        self.target = [0.0; 2];
        self.step(dt, 0.0, 0.0, 0.0);
    }

    /// Back to rest, keeping the anticipation setting.
    pub fn reset(&mut self) {
        *self = Self {
            anticipation: self.anticipation,
            ..Self::default()
        };
    }

    pub fn offset(&self) -> [f32; 2] {
        self.offset
    }

    pub fn velocity(&self) -> [f32; 2] {
        self.velocity
    }

    /// Smoothed (lateral, longitudinal) acceleration in m/s².
    pub fn drive(&self) -> [f32; 2] {
        self.filtered
    }

    /// 0..1 strength of the motion currently being shown.
    pub fn intensity(&self) -> f32 {
        let d = self.drive();
        ((d[0] * d[0] + d[1] * d[1]).sqrt() / (2.0 * REFERENCE_ACCEL)).min(1.0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: Vec3, b: Vec3) -> bool {
        (a - b).length() < 1e-4
    }

    #[test]
    fn basis_for_phone_held_upright() {
        // Upright portrait, screen facing the viewer: ahead is into the screen.
        let b = ScreenBasis::from_gravity(Vec3::Y, ScreenUp::Top).unwrap();
        assert!(close(b.forward, -Vec3::Z));
        assert!(close(b.right, Vec3::X));
    }

    #[test]
    fn basis_for_phone_lying_flat() {
        // Flat on a lap, screen up: ahead is the device's top edge.
        let b = ScreenBasis::from_gravity(Vec3::Z, ScreenUp::Top).unwrap();
        assert!(close(b.forward, Vec3::Y));
        assert!(close(b.right, Vec3::X));
    }

    #[test]
    fn basis_for_tilted_phone_is_horizontal() {
        let up = Vec3::new(0.0, 0.7, 0.7).normalized().unwrap();
        let b = ScreenBasis::from_gravity(up, ScreenUp::Top).unwrap();
        assert!(b.forward.dot(up).abs() < 1e-5);
        assert!(b.right.dot(up).abs() < 1e-5);
        assert!(b.forward.y > 0.0 && b.forward.z < 0.0);
    }

    #[test]
    fn basis_in_landscape() {
        // Rotated a quarter turn counter-clockwise: the right edge is up and
        // the content's right is the device's bottom edge.
        let b = ScreenBasis::from_gravity(Vec3::X, ScreenUp::Right).unwrap();
        assert!(close(b.forward, -Vec3::Z));
        assert!(close(b.right, -Vec3::Y));
        let b = ScreenBasis::from_gravity(-Vec3::X, ScreenUp::Left).unwrap();
        assert!(close(b.right, Vec3::Y));
    }

    #[test]
    fn landscape_choice_has_hysteresis() {
        let flat = Vec3::Z;
        assert_eq!(ScreenUp::choose(true, flat, ScreenUp::Left), ScreenUp::Left);
        assert_eq!(
            ScreenUp::choose(true, flat, ScreenUp::Right),
            ScreenUp::Right
        );
        assert_eq!(
            ScreenUp::choose(true, -Vec3::X, ScreenUp::Right),
            ScreenUp::Left
        );
        assert_eq!(
            ScreenUp::choose(false, -Vec3::X, ScreenUp::Left),
            ScreenUp::Top
        );
    }

    fn settle(p: &mut CuePhysics, seconds: f32, lat: f32, long: f32) {
        let steps = (seconds * 50.0) as usize;
        for _ in 0..steps {
            p.step(0.02, lat, long, 1.0);
        }
    }

    #[test]
    fn braking_moves_cues_up_and_accelerating_moves_them_down() {
        let mut p = CuePhysics::new();
        settle(&mut p, 1.5, 0.0, -2.5);
        assert!(p.offset()[1] < -0.6, "braking offset {:?}", p.offset());
        p.reset();
        settle(&mut p, 1.5, 0.0, 2.5);
        assert!(p.offset()[1] > 0.6, "accelerating offset {:?}", p.offset());
        assert!(p.offset()[0].abs() < 1e-3);
    }

    #[test]
    fn left_turn_moves_cues_right() {
        let mut p = CuePhysics::new();
        settle(&mut p, 1.5, -2.5, 0.0);
        assert!(p.offset()[0] > 0.6, "{:?}", p.offset());
    }

    #[test]
    fn cues_return_to_rest() {
        let mut p = CuePhysics::new();
        settle(&mut p, 2.0, 2.0, 2.0);
        settle(&mut p, 4.0, 0.0, 0.0);
        let o = p.offset();
        assert!(o[0].abs() < 0.1 && o[1].abs() < 0.1, "{o:?}");
    }

    #[test]
    fn offset_is_bounded() {
        let mut p = CuePhysics::new();
        settle(&mut p, 5.0, 50.0, -50.0);
        let o = p.offset();
        assert!(
            o[0].abs() <= MAX_OFFSET * 1.2 && o[1].abs() <= MAX_OFFSET * 1.2,
            "{o:?}"
        );
    }

    #[test]
    fn sensitivity_scales_motion() {
        let mut low = CuePhysics::new();
        let mut high = CuePhysics::new();
        for _ in 0..50 {
            low.step(0.02, 0.0, 1.0, 0.5);
            high.step(0.02, 0.0, 1.0, 2.0);
        }
        assert!(high.offset()[1] > 3.0 * low.offset()[1]);
    }

    /// Seconds by which the cue trails a sinusoidal fore-aft acceleration
    /// of `freq` Hz (negative: it runs ahead), and its gain relative to the
    /// steady-state response.
    fn phase_lag(anticipation: f32, freq: f32) -> (f32, f32) {
        use core::f32::consts::TAU;
        let mut p = CuePhysics::new();
        p.set_anticipation(anticipation);
        let (dt, total, amplitude) = (0.01, 40.0, 0.5);
        let steps = (total / dt) as usize;
        let skip = ((total - 2.0 / freq) / dt) as usize;
        let (mut s, mut c, mut n) = (0.0f64, 0.0f64, 0usize);
        for i in 0..steps {
            let w = TAU * freq * i as f32 * dt;
            p.step(dt, 0.0, amplitude * w.sin(), 1.0);
            if i >= skip {
                let y = f64::from(p.offset()[1]);
                s += y * f64::from(w.sin());
                c += y * f64::from(w.cos());
                n += 1;
            }
        }
        let lag = -c.atan2(s) / (f64::from(TAU) * f64::from(freq));
        let gain = 2.0 * s.hypot(c) / n as f64 / f64::from(amplitude / REFERENCE_ACCEL);
        (lag as f32, gain as f32)
    }

    #[test]
    fn anticipation_removes_the_spring_lag() {
        // 0.2 Hz is the most nauseogenic frequency of fore-aft motion.
        let (plain, _) = phase_lag(0.0, 0.2);
        let (default, gain) = phase_lag(DEFAULT_ANTICIPATION, 0.2);
        let (full, _) = phase_lag(1.0, 0.2);
        assert!(plain > 0.6, "plain spring lag {plain}");
        assert!(default > 0.0 && default < 0.25, "default lag {default}");
        assert!(full < 0.06, "full anticipation lag {full}");
        assert!(gain > 0.9 && gain < 1.3, "gain {gain}");
    }

    #[test]
    fn anticipation_keeps_road_buzz_small() {
        for a in [0.0, DEFAULT_ANTICIPATION, 1.0] {
            let (_, gain) = phase_lag(a, 5.0);
            assert!(gain < 0.08, "5 Hz gain {gain} at anticipation {a}");
        }
    }

    #[test]
    fn braking_onset_shows_early_without_much_overshoot() {
        // A braking manoeuvre that builds up over 0.6 s, then holds.
        let time_to_half = |anticipation: f32| {
            let mut p = CuePhysics::new();
            p.set_anticipation(anticipation);
            let mut reached = None;
            let mut peak: f32 = 0.0;
            for i in 0..400 {
                let t = i as f32 * 0.01;
                let ramp = (t / 0.6).min(1.0);
                let accel = -2.5 * (0.5 - 0.5 * (core::f32::consts::PI * ramp).cos());
                p.step(0.01, 0.0, accel, 1.0);
                let rise = -p.offset()[1];
                peak = peak.max(rise);
                if reached.is_none() && rise >= 0.5 {
                    reached = Some(t);
                }
            }
            (reached.unwrap(), peak)
        };
        let (plain, plain_peak) = time_to_half(0.0);
        let (default, default_peak) = time_to_half(DEFAULT_ANTICIPATION);
        assert!(
            default < plain - 0.3,
            "default {default} s vs plain {plain} s"
        );
        assert!(plain_peak < 1.02, "{plain_peak}");
        assert!(default_peak < 1.25, "overshoot {default_peak}");
    }

    #[test]
    fn anticipation_setting_is_clamped_and_survives_reset() {
        let mut p = CuePhysics::new();
        assert_eq!(p.anticipation(), DEFAULT_ANTICIPATION);
        p.set_anticipation(3.0);
        assert_eq!(p.anticipation(), 1.0);
        p.set_anticipation(f32::NAN);
        assert_eq!(p.anticipation(), 1.0);
        p.reset();
        assert_eq!(p.anticipation(), 1.0);
    }

    #[test]
    fn ignores_garbage() {
        let mut p = CuePhysics::new();
        p.step(f32::NAN, 1.0, 1.0, 1.0);
        p.step(0.02, f32::INFINITY, 1.0, 1.0);
        p.step(-1.0, 1.0, 1.0, 1.0);
        assert_eq!(p.offset(), [0.0, 0.0]);
    }
}
