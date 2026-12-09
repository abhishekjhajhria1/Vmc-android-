//! Tiny 3-vector type and filter helpers. Kept dependency-free on purpose.

use core::ops::{Add, AddAssign, Mul, Neg, Sub};

/// Standard gravity in m/s².
pub const STANDARD_GRAVITY: f32 = 9.806_65;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Vec3 {
    pub x: f32,
    pub y: f32,
    pub z: f32,
}

impl Vec3 {
    pub const ZERO: Vec3 = Vec3::new(0.0, 0.0, 0.0);
    pub const X: Vec3 = Vec3::new(1.0, 0.0, 0.0);
    pub const Y: Vec3 = Vec3::new(0.0, 1.0, 0.0);
    pub const Z: Vec3 = Vec3::new(0.0, 0.0, 1.0);

    pub const fn new(x: f32, y: f32, z: f32) -> Self {
        Self { x, y, z }
    }

    pub fn dot(self, o: Vec3) -> f32 {
        self.x * o.x + self.y * o.y + self.z * o.z
    }

    pub fn cross(self, o: Vec3) -> Vec3 {
        Vec3::new(
            self.y * o.z - self.z * o.y,
            self.z * o.x - self.x * o.z,
            self.x * o.y - self.y * o.x,
        )
    }

    pub fn length_squared(self) -> f32 {
        self.dot(self)
    }

    pub fn length(self) -> f32 {
        self.length_squared().sqrt()
    }

    /// Unit vector in the same direction, or `None` when the vector is
    /// too short to have a meaningful direction.
    pub fn normalized(self) -> Option<Vec3> {
        let len = self.length();
        if len > 1e-6 && len.is_finite() {
            Some(self * (1.0 / len))
        } else {
            None
        }
    }

    /// Component of `self` perpendicular to the unit vector `axis`.
    pub fn reject(self, axis: Vec3) -> Vec3 {
        self - axis * self.dot(axis)
    }

    pub fn is_finite(self) -> bool {
        self.x.is_finite() && self.y.is_finite() && self.z.is_finite()
    }
}

impl Add for Vec3 {
    type Output = Vec3;
    fn add(self, o: Vec3) -> Vec3 {
        Vec3::new(self.x + o.x, self.y + o.y, self.z + o.z)
    }
}

impl AddAssign for Vec3 {
    fn add_assign(&mut self, o: Vec3) {
        *self = *self + o;
    }
}

impl Sub for Vec3 {
    type Output = Vec3;
    fn sub(self, o: Vec3) -> Vec3 {
        Vec3::new(self.x - o.x, self.y - o.y, self.z - o.z)
    }
}

impl Mul<f32> for Vec3 {
    type Output = Vec3;
    fn mul(self, s: f32) -> Vec3 {
        Vec3::new(self.x * s, self.y * s, self.z * s)
    }
}

impl Neg for Vec3 {
    type Output = Vec3;
    fn neg(self) -> Vec3 {
        Vec3::new(-self.x, -self.y, -self.z)
    }
}

/// Blend factor for a first-order low-pass filter with time constant `tau`
/// advanced by `dt` seconds. Exact for any step size, so irregular sensor
/// timing does not change the filter's behaviour.
pub fn smoothing_factor(dt: f32, tau: f32) -> f32 {
    if dt <= 0.0 {
        0.0
    } else if tau <= 0.0 {
        1.0
    } else {
        1.0 - (-dt / tau).exp()
    }
}

/// `true` for a finite or infinite value above zero; `false` for zero,
/// negatives and NaN. Used to reject bad time steps.
pub fn is_positive(value: f32) -> bool {
    value > 0.0
}

/// Smooth saturation: linear near zero, approaches `±limit` asymptotically.
pub fn soft_clamp(value: f32, limit: f32) -> f32 {
    limit * (value / limit).tanh()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cross_follows_right_hand_rule() {
        assert_eq!(Vec3::X.cross(Vec3::Y), Vec3::Z);
        assert_eq!(Vec3::Y.cross(Vec3::Z), Vec3::X);
        assert_eq!(Vec3::Z.cross(Vec3::X), Vec3::Y);
    }

    #[test]
    fn normalized_rejects_zero() {
        assert!(Vec3::ZERO.normalized().is_none());
        let n = Vec3::new(3.0, 0.0, 4.0).normalized().unwrap();
        assert!((n.length() - 1.0).abs() < 1e-6);
    }

    #[test]
    fn smoothing_factor_is_step_size_independent() {
        // Two half steps must equal one full step.
        let full = smoothing_factor(0.2, 0.5);
        let half = smoothing_factor(0.1, 0.5);
        let two_halves = 1.0 - (1.0 - half) * (1.0 - half);
        assert!((full - two_halves).abs() < 1e-6);
    }

    #[test]
    fn soft_clamp_saturates() {
        assert!((soft_clamp(0.01, 1.0) - 0.01).abs() < 1e-4);
        assert!(soft_clamp(100.0, 1.5) <= 1.5);
        assert!(soft_clamp(-100.0, 1.5) >= -1.5);
    }
}
