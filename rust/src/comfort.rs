//! Motion-sickness dose: how provocative the ride is right now, and how much
//! of it you have had.
//!
//! Two findings from motion-sickness research shape this module:
//!
//! * **Frequency matters more than strength.** Horizontal sway with a period
//!   of a few seconds (around 0.2 Hz: stop-and-go traffic, winding roads) is
//!   by far the most nauseogenic. Sensitivity to fore-aft and lateral
//!   acceleration is roughly flat from 0.0315 Hz to 0.25 Hz and falls off
//!   outside that band, so road buzz and hand tremor hardly count.
//! * **Sickness accumulates slowly.** It builds over tens of minutes and fades
//!   just as slowly. The subjective vertical conflict model of Bos & Bles
//!   (1998) captures this with a saturating Hill function of the sensory
//!   conflict followed by a second-order lag with a 12-minute time constant.
//!
//! We use that accumulation stage with its published parameters, and stand
//! in for the full model's vestibular conflict with the band-weighted
//! horizontal acceleration. The result paces the app's comfort prompts; it is
//! an estimate, not a medical measurement.

use crate::math::{is_positive, smoothing_factor};

use core::f32::consts::TAU;

/// Edges of the band of most nauseogenic horizontal motion, Hz. The
/// weighting is flat inside and falls at 6 dB per octave outside.
const BAND_LOW_HZ: f32 = 0.0315;
const BAND_HIGH_HZ: f32 = 0.25;
/// Hill function `r² / (1 + r²)` with `r = conflict / HILL_B`: half of its
/// full effect at 0.5 m/s² (Bos & Bles 1998).
const HILL_B: f32 = 0.5;
/// Time constant of the second-order accumulation, seconds (Bos & Bles 1998).
const ACCUMULATION_TAU: f64 = 720.0;
/// In the original model a full dose corresponds to 85% of people becoming
/// sick. We report the dose relative to that ceiling, from 0 to 1.
pub const INCIDENCE_AT_FULL_DOSE: f32 = 0.85;
/// How quickly [`SicknessModel::provocation`] follows the motion, seconds.
const PROVOCATION_TAU: f32 = 8.0;

/// Accumulates the motion-sickness dose of a ride.
#[derive(Clone, Debug, Default)]
pub struct SicknessModel {
    /// Very slow average of the input, subtracted to form the high-pass.
    baseline: [f32; 2],
    /// Band-weighted (lateral, longitudinal) acceleration, m/s².
    weighted: [f32; 2],
    provocation: f32,
    /// The two stages of the accumulation lag. Kept in f64: each step adds
    /// only a millionth or so, which f32 would round away.
    stage1: f64,
    dose: f64,
}

/// Saturating response to the conflict, 0..1.
fn hill(conflict: f32) -> f32 {
    let r = conflict / HILL_B;
    let r2 = r * r;
    r2 / (1.0 + r2)
}

impl SicknessModel {
    pub fn new() -> Self {
        Self::default()
    }

    /// Advance by `dt` seconds with the vehicle's (lateral, longitudinal)
    /// acceleration in m/s². `exposure` (0..1) says how much of it counts:
    /// motion that is not a vehicle ride (walking, handling the phone)
    /// should not add to the dose, and while it does not, the dose recovers.
    pub fn step(&mut self, dt: f32, lateral: f32, longitudinal: f32, exposure: f32) {
        if !is_positive(dt) || !lateral.is_finite() || !longitudinal.is_finite() {
            return;
        }
        let dt = dt.min(1.0);
        let exposure = if exposure.is_finite() {
            exposure.clamp(0.0, 1.0)
        } else {
            0.0
        };
        let k_low = smoothing_factor(dt, 1.0 / (TAU * BAND_LOW_HZ));
        let k_high = smoothing_factor(dt, 1.0 / (TAU * BAND_HIGH_HZ));
        for (axis, raw) in [lateral, longitudinal].into_iter().enumerate() {
            self.baseline[axis] += (raw - self.baseline[axis]) * k_low;
            let high_passed = raw - self.baseline[axis];
            self.weighted[axis] += (high_passed - self.weighted[axis]) * k_high;
        }

        let response = hill(self.weighted_accel()) * exposure;
        self.provocation += (response - self.provocation) * smoothing_factor(dt, PROVOCATION_TAU);

        let k = 1.0 - (-f64::from(dt) / ACCUMULATION_TAU).exp();
        self.stage1 += (f64::from(response) - self.stage1) * k;
        self.dose += (self.stage1 - self.dose) * k;
    }

    /// Magnitude of the band-weighted horizontal acceleration, m/s².
    pub fn weighted_accel(&self) -> f32 {
        self.weighted[0].hypot(self.weighted[1])
    }

    /// 0..1: how nauseogenic the last few seconds of motion were.
    pub fn provocation(&self) -> f32 {
        self.provocation
    }

    /// 0..1: accumulated motion-sickness dose of the ride so far.
    pub fn dose(&self) -> f32 {
        self.dose as f32
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const DT: f32 = 0.02;

    /// Feed `seconds` of lateral acceleration `signal(t)`.
    fn ride(m: &mut SicknessModel, seconds: f32, exposure: f32, signal: impl Fn(f32) -> f32) {
        for i in 0..(seconds / DT) as usize {
            let t = i as f32 * DT;
            m.step(DT, signal(t), 0.0, exposure);
        }
    }

    fn sway(freq: f32, amplitude: f32) -> impl Fn(f32) -> f32 {
        move |t| amplitude * (TAU * freq * t).sin()
    }

    /// Steady-state provocation for a sinusoidal sway.
    fn provocation_at(freq: f32) -> f32 {
        let mut m = SicknessModel::new();
        ride(&mut m, 240.0, 1.0, sway(freq, 1.0));
        m.provocation()
    }

    #[test]
    fn sway_near_a_fifth_of_a_hertz_is_most_provocative() {
        let slow = provocation_at(0.01);
        let worst = provocation_at(0.15);
        let buzz = provocation_at(2.0);
        assert!(worst > 0.5, "0.15 Hz: {worst}");
        assert!(worst > 2.0 * slow, "0.15 Hz {worst} vs 0.01 Hz {slow}");
        assert!(worst > 5.0 * buzz, "0.15 Hz {worst} vs 2 Hz {buzz}");
    }

    #[test]
    fn dose_builds_over_minutes_not_seconds() {
        // A winding road: ±2 m/s² of sideways push every ~7 seconds.
        let mut m = SicknessModel::new();
        ride(&mut m, 60.0, 1.0, sway(0.15, 2.0));
        assert!(m.dose() < 0.02, "after a minute: {}", m.dose());
        ride(&mut m, 19.0 * 60.0, 1.0, sway(0.15, 2.0));
        let twenty_minutes = m.dose();
        assert!(
            (0.15..0.6).contains(&twenty_minutes),
            "after 20 minutes: {twenty_minutes}"
        );
    }

    #[test]
    fn dose_recovers_after_the_ride() {
        let mut m = SicknessModel::new();
        ride(&mut m, 20.0 * 60.0, 1.0, sway(0.15, 2.0));
        let peak = m.dose();
        ride(&mut m, 40.0 * 60.0, 1.0, |_| 0.0);
        assert!(m.dose() < peak * 0.5, "{} vs {peak}", m.dose());
        assert!(m.provocation() < 0.01);
    }

    #[test]
    fn smooth_highway_is_harmless() {
        let mut m = SicknessModel::new();
        let road = |t: f32| 0.15 * (TAU * 3.0 * t).sin() + 0.1 * (TAU * 7.0 * t).sin();
        ride(&mut m, 600.0, 1.0, road);
        assert!(m.provocation() < 0.02, "{}", m.provocation());
        assert!(m.dose() < 0.01, "{}", m.dose());
    }

    #[test]
    fn motion_outside_a_vehicle_does_not_count() {
        let mut m = SicknessModel::new();
        ride(&mut m, 600.0, 0.0, sway(0.15, 2.0));
        assert_eq!(m.dose(), 0.0);
        assert_eq!(m.provocation(), 0.0);
        assert!(m.weighted_accel() > 0.5, "the filter still tracks motion");
    }

    #[test]
    fn ignores_garbage() {
        let mut m = SicknessModel::new();
        m.step(f32::NAN, 1.0, 1.0, 1.0);
        m.step(DT, f32::INFINITY, 0.0, 1.0);
        m.step(DT, 1.0, 0.0, f32::NAN);
        assert_eq!(m.dose(), 0.0);
        assert!(m.weighted_accel().is_finite());
        m.reset();
        assert_eq!(m.weighted_accel(), 0.0);
    }
}
