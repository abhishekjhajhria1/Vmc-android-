//! A scripted, repeating drive used by the in-app "Demo drive" preview,
//! by the Android emulator (which has no real motion) and by tests.

/// One manoeuvre: (start s, end s, lateral m/s², longitudinal m/s²).
/// Lateral < 0 is a left turn, longitudinal > 0 is speeding up.
const SCRIPT: &[(f32, f32, f32, f32)] = &[
    (0.0, 3.0, 0.0, 2.2),    // pull away
    (6.0, 10.0, -2.6, 0.0),  // left curve
    (12.0, 14.5, 0.0, -3.0), // brake
    (16.0, 18.5, 0.0, 1.8),  // pull away again
    (18.5, 22.0, 2.2, 0.3),  // right curve while still gaining speed
    (22.0, 24.0, 0.0, -1.2), // ease off
];
/// Length of one loop of the script, in seconds.
pub const LOOP_S: f32 = 26.0;
const RAMP_S: f32 = 0.6;

fn envelope(t: f32, start: f32, end: f32) -> f32 {
    if t <= start || t >= end {
        return 0.0;
    }
    let ramp = RAMP_S.min((end - start) / 2.0);
    let edge = (t - start).min(end - t);
    if edge >= ramp {
        1.0
    } else {
        0.5 - 0.5 * (core::f32::consts::PI * edge / ramp).cos()
    }
}

/// Vehicle (lateral, longitudinal) acceleration in m/s² at time `t` seconds.
pub fn drive_profile(t: f32) -> (f32, f32) {
    let t_loop = t.rem_euclid(LOOP_S);
    let mut lat = 0.0;
    let mut long = 0.0;
    for &(start, end, a_lat, a_long) in SCRIPT {
        let e = envelope(t_loop, start, end);
        lat += a_lat * e;
        long += a_long * e;
    }
    // Gentle road texture so the demo never looks frozen.
    use core::f32::consts::TAU;
    lat += 0.12 * (TAU * 0.31 * t).sin() + 0.05 * (TAU * 1.7 * t).sin();
    long += 0.08 * (TAU * 0.23 * t).sin() + 0.04 * (TAU * 2.3 * t).sin();
    (lat, long)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profile_is_smooth_and_periodic() {
        let mut prev = drive_profile(0.0);
        let mut t = 0.0;
        while t < LOOP_S * 2.0 {
            t += 0.01;
            let cur = drive_profile(t);
            // No jumps larger than a jerk of ~60 m/s³.
            assert!((cur.0 - prev.0).abs() < 0.6 && (cur.1 - prev.1).abs() < 0.6);
            prev = cur;
        }
        let a = drive_profile(7.0);
        assert!(a.0 < -2.0, "left curve at 7 s: {a:?}");
        let b = drive_profile(13.0);
        assert!(b.1 < -2.5, "braking at 13 s: {b:?}");
    }
}
