//! The motion engine: sensor samples in, cue state out. Pure logic with no
//! threads or globals, so it is fully unit-testable on any machine.

use crate::comfort::SicknessModel;
use crate::cues::{CuePhysics, ScreenBasis, ScreenUp};
use crate::detector::VehicleDetector;
use crate::fusion::GravityEstimator;
use crate::math::{Vec3, is_positive};
use crate::sim;

/// Which sensors have delivered data.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct SensorStatus {
    pub accelerometer: bool,
    pub gyroscope: bool,
}

/// Everything the UI needs to draw one frame.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Snapshot {
    /// Cue displacement in screen units (+x right, +y down), about ±1.6.
    pub offset: [f32; 2],
    pub velocity: [f32; 2],
    /// Smoothed vehicle acceleration, m/s²: +lateral = right, +longitudinal = forward.
    pub lateral: f32,
    pub longitudinal: f32,
    /// 0..1 strength of the motion being shown.
    pub intensity: f32,
    /// 0..1: how nauseogenic the last few seconds of motion were.
    pub provocation: f32,
    /// 0..1: accumulated motion-sickness dose of the ride (see `comfort`).
    pub dose: f32,
    /// Radians to rotate a horizon drawn on screen so it stays level with
    /// the real one (positive = clockwise on screen). 0 when the phone lies
    /// flat and "level" has no meaning on its screen.
    pub horizon_roll: f32,
    pub vehicle_confidence: f32,
    pub in_vehicle: bool,
    pub simulating: bool,
    pub sensors: SensorStatus,
}

#[derive(Clone, Debug)]
pub struct Engine {
    sensitivity: f32,
    landscape: bool,
    screen: ScreenUp,
    gravity: GravityEstimator,
    basis: Option<ScreenBasis>,
    physics: CuePhysics,
    sickness: SicknessModel,
    /// Separate dose for the demo drive, so it never inflates the real one.
    sim_sickness: SicknessModel,
    detector: VehicleDetector,
    last_accel_ns: Option<i64>,
    gyro_rate: f32,
    sensors: SensorStatus,
    simulating: bool,
    sim_time: f32,
}

impl Default for Engine {
    fn default() -> Self {
        Self::new()
    }
}

impl Engine {
    pub fn new() -> Self {
        Self {
            sensitivity: 1.0,
            landscape: false,
            screen: ScreenUp::Top,
            gravity: GravityEstimator::new(),
            basis: None,
            physics: CuePhysics::new(),
            sickness: SicknessModel::new(),
            sim_sickness: SicknessModel::new(),
            detector: VehicleDetector::new(),
            last_accel_ns: None,
            gyro_rate: 0.0,
            sensors: SensorStatus::default(),
            simulating: false,
            sim_time: 0.0,
        }
    }

    /// 0.25 (subtle) … 4.0 (very strong). 1.0 is the default.
    pub fn set_sensitivity(&mut self, value: f32) {
        if value.is_finite() {
            self.sensitivity = value.clamp(0.0, 4.0);
        }
    }

    pub fn sensitivity(&self) -> f32 {
        self.sensitivity
    }

    /// 0 (cues trail the motion, like a plain spring) … 1 (cues run slightly
    /// ahead of it). See [`crate::cues::DEFAULT_ANTICIPATION`].
    pub fn set_anticipation(&mut self, value: f32) {
        self.physics.set_anticipation(value);
    }

    pub fn anticipation(&self) -> f32 {
        self.physics.anticipation()
    }

    /// Tell the engine whether the UI is currently laid out in landscape.
    pub fn set_landscape(&mut self, landscape: bool) {
        self.landscape = landscape;
    }

    /// Switch the scripted demo drive on or off. While it runs, real sensor
    /// data still feeds the vehicle detector but no longer moves the cues.
    pub fn set_simulating(&mut self, on: bool) {
        if on != self.simulating {
            self.simulating = on;
            self.sim_time = 0.0;
            self.physics.reset();
            self.sim_sickness.reset();
        }
    }

    pub fn simulating(&self) -> bool {
        self.simulating
    }

    pub fn note_sensors(&mut self, status: SensorStatus) {
        self.sensors.accelerometer |= status.accelerometer;
        self.sensors.gyroscope |= status.gyroscope;
    }

    pub fn push_gyro(&mut self, t_ns: i64, omega: Vec3) {
        if !omega.is_finite() {
            return;
        }
        self.sensors.gyroscope = true;
        self.gravity.on_gyro(t_ns, omega);
        self.gyro_rate = omega.length();
    }

    pub fn push_accel(&mut self, t_ns: i64, accel: Vec3) {
        if !accel.is_finite() {
            return;
        }
        self.sensors.accelerometer = true;
        let dt = match self.last_accel_ns {
            Some(prev) => ((t_ns - prev) as f32 * 1e-9).clamp(0.0, 0.1),
            None => 0.0,
        };
        self.last_accel_ns = Some(t_ns);
        self.gravity.on_accel(t_ns, accel);
        if !self.gravity.has_recent_gyro(t_ns) {
            self.gyro_rate = 0.0;
        }

        let up = self.gravity.up();
        let linear = self.gravity.linear(accel);
        self.screen = ScreenUp::choose(self.landscape, up, self.screen);
        if let Some(b) = ScreenBasis::from_gravity(up, self.screen) {
            self.basis = Some(b);
        }

        self.detector.push(dt, linear, up, self.gyro_rate);

        if let Some(basis) = self.basis {
            let (lateral, longitudinal) = basis.project(linear);
            // Real motion keeps counting towards the dose during the demo.
            let exposure = self.detector.confidence();
            self.sickness.step(dt, lateral, longitudinal, exposure);
            if !self.simulating {
                self.physics
                    .step(dt, lateral, longitudinal, self.sensitivity);
            }
        }
    }

    /// Advance the demo drive by `dt` seconds.
    pub fn step_simulation(&mut self, dt: f32) {
        if !self.simulating || !is_positive(dt) {
            return;
        }
        let mut remaining = dt.min(0.5);
        while remaining > 0.0 {
            let h = remaining.min(0.01);
            self.sim_time += h;
            let (lat, long) = sim::drive_profile(self.sim_time);
            self.physics.step(h, lat, long, self.sensitivity);
            self.sim_sickness.step(h, lat, long, 1.0);
            remaining -= h;
        }
        if self.sim_time > sim::LOOP_S * 1000.0 {
            self.sim_time -= sim::LOOP_S * 1000.0; // keep f32 precision
        }
    }

    /// Let the cues drift back to rest (used when sensor data stops).
    pub fn relax(&mut self, dt: f32) {
        self.physics.relax(dt);
    }

    pub fn snapshot(&self) -> Snapshot {
        let drive = self.physics.drive();
        let (in_vehicle, confidence, sickness) = if self.simulating {
            (true, 1.0, &self.sim_sickness)
        } else {
            (
                self.detector.in_vehicle(),
                self.detector.confidence(),
                &self.sickness,
            )
        };
        let horizon_roll = if self.sensors.accelerometer {
            horizon_roll(self.gravity.up(), self.screen)
        } else {
            0.0
        };
        Snapshot {
            offset: self.physics.offset(),
            velocity: self.physics.velocity(),
            lateral: drive[0],
            longitudinal: drive[1],
            intensity: self.physics.intensity(),
            provocation: sickness.provocation(),
            dose: sickness.dose(),
            horizon_roll,
            vehicle_confidence: confidence,
            in_vehicle,
            simulating: self.simulating,
            sensors: self.sensors,
        }
    }

    pub fn reset_motion(&mut self) {
        self.physics.reset();
        self.sickness.reset();
        self.sim_sickness.reset();
        self.detector.reset();
        self.gravity = GravityEstimator::new();
        self.basis = None;
        self.last_accel_ns = None;
    }
}

/// Angle of the real horizon on screen. Only a horizon that stays fixed to
/// the world, not one that turns with the screen, has been found to reduce
/// visually induced sickness (Hemmerich, Keshavarz & Hecht 2020).
fn horizon_roll(up: Vec3, screen: ScreenUp) -> f32 {
    let (content_up, content_right) = screen.axes();
    let (u, r) = (up.dot(content_up), up.dot(content_right));
    // Lying flat, gravity is nearly perpendicular to the screen and its
    // direction within the screen is noise: fade the tilt out.
    let weight = (((u * u + r * r).sqrt() - 0.25) / 0.3).clamp(0.0, 1.0);
    (r.atan2(u) * weight).clamp(-1.0, 1.0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::testing::Rng;

    const DT_NS: i64 = 10_000_000; // 100 Hz

    /// Drives the engine with a phone held still in `pose` (its "up" vector)
    /// and then applies a kinematic acceleration `kin` (device frame).
    struct Rig {
        engine: Engine,
        t: i64,
        rng: Rng,
    }

    impl Rig {
        fn new() -> Self {
            Rig {
                engine: Engine::new(),
                t: 0,
                rng: Rng::new(7),
            }
        }

        fn run(&mut self, seconds: f32, up: Vec3, kin: Vec3) {
            let steps = (seconds * 100.0) as usize;
            for _ in 0..steps {
                let noise = self.rng.vec3(0.03);
                self.engine.push_gyro(self.t, self.rng.vec3(0.002));
                self.engine.push_accel(self.t, up * 9.81 + kin + noise);
                self.t += DT_NS;
            }
        }
    }

    #[test]
    fn upright_phone_braking_and_left_turn() {
        let mut rig = Rig::new();
        let up = Vec3::Y;
        rig.run(2.0, up, Vec3::ZERO);
        let rest = rig.engine.snapshot().offset;
        assert!(rest[0].abs() < 0.05 && rest[1].abs() < 0.05, "{rest:?}");

        // Braking while looking into the screen: deceleration points back at
        // the viewer (+z). Cues should rise (negative y).
        rig.run(1.5, up, Vec3::Z * 2.5);
        let braking = rig.engine.snapshot();
        assert!(braking.offset[1] < -0.5, "{braking:?}");
        assert!(braking.offset[0].abs() < 0.15, "{braking:?}");

        rig.run(4.0, up, Vec3::ZERO);
        // Left turn: centripetal acceleration points left (-x). Cues go right.
        rig.run(1.5, up, -Vec3::X * 2.5);
        let turn = rig.engine.snapshot();
        assert!(turn.offset[0] > 0.5, "{turn:?}");
    }

    #[test]
    fn flat_phone_pulling_away() {
        let mut rig = Rig::new();
        let up = Vec3::Z;
        rig.run(2.0, up, Vec3::ZERO);
        // Lying flat, the top edge points ahead: pulling away is +y.
        rig.run(1.5, up, Vec3::Y * 2.5);
        let s = rig.engine.snapshot();
        assert!(s.offset[1] > 0.5, "{s:?}");
    }

    #[test]
    fn landscape_left_turn_moves_cues_right() {
        let mut rig = Rig::new();
        rig.engine.set_landscape(true);
        let up = Vec3::X; // right edge up
        rig.run(2.0, up, Vec3::ZERO);
        // In this pose the viewer's left is the device's +y.
        rig.run(1.5, up, Vec3::Y * 2.5);
        let s = rig.engine.snapshot();
        assert!(s.offset[0] > 0.5, "{s:?}");
    }

    #[test]
    fn simulation_moves_cues_and_reports_vehicle() {
        let mut e = Engine::new();
        e.set_simulating(true);
        let mut max_x: f32 = 0.0;
        let mut max_y: f32 = 0.0;
        for _ in 0..(sim::LOOP_S as usize * 60) {
            e.step_simulation(1.0 / 60.0);
            let o = e.snapshot().offset;
            max_x = max_x.max(o[0].abs());
            max_y = max_y.max(o[1].abs());
        }
        assert!(max_x > 0.6 && max_y > 0.6, "{max_x} {max_y}");
        let s = e.snapshot();
        assert!(s.in_vehicle && s.simulating);
        e.set_simulating(false);
        assert_eq!(e.snapshot().offset, [0.0, 0.0]);
    }

    #[test]
    fn relax_returns_to_rest() {
        let mut e = Engine::new();
        e.set_simulating(true);
        e.step_simulation(0.5);
        e.step_simulation(0.5);
        e.step_simulation(0.5);
        e.set_simulating(false);
        let mut rig = Rig {
            engine: e,
            t: 0,
            rng: Rng::new(9),
        };
        rig.run(1.0, Vec3::Y, Vec3::Z * 3.0);
        for _ in 0..300 {
            rig.engine.relax(0.016);
        }
        let o = rig.engine.snapshot().offset;
        assert!(o[0].abs() < 0.05 && o[1].abs() < 0.05, "{o:?}");
    }

    #[test]
    fn horizon_stays_level_with_the_world() {
        let mut rig = Rig::new();
        // Portrait, rolled 20° clockwise: the real horizon appears rotated
        // 20° counter-clockwise on screen (negative).
        let roll = 20f32.to_radians();
        let up = Vec3::new(-roll.sin(), roll.cos(), 0.0);
        rig.run(2.0, up, Vec3::ZERO);
        let s = rig.engine.snapshot();
        assert!((s.horizon_roll + roll).abs() < 0.03, "{}", s.horizon_roll);

        // Lying flat there is no level to show.
        let mut rig = Rig::new();
        rig.run(
            2.0,
            Vec3::new(0.05, 0.02, 1.0).normalized().unwrap(),
            Vec3::ZERO,
        );
        assert_eq!(rig.engine.snapshot().horizon_roll, 0.0);
        assert_eq!(Engine::new().snapshot().horizon_roll, 0.0);
    }

    #[test]
    fn demo_drive_has_its_own_dose() {
        let mut e = Engine::new();
        e.set_simulating(true);
        for _ in 0..(120 * 60) {
            e.step_simulation(1.0 / 60.0);
        }
        let demo = e.snapshot();
        assert!(demo.provocation > 0.2, "{demo:?}");
        assert!(demo.dose > 0.0 && demo.dose < 0.1, "{demo:?}");
        e.set_simulating(false);
        let real = e.snapshot();
        assert_eq!((real.dose, real.provocation), (0.0, 0.0));
    }

    #[test]
    fn anticipation_reaches_the_physics_and_survives_the_demo() {
        let mut e = Engine::new();
        e.set_anticipation(0.2);
        e.set_simulating(true);
        e.set_simulating(false);
        e.reset_motion();
        assert_eq!(e.anticipation(), 0.2);
    }

    #[test]
    fn sensor_flags_and_garbage() {
        let mut e = Engine::new();
        assert_eq!(e.snapshot().sensors, SensorStatus::default());
        e.push_accel(0, Vec3::new(f32::NAN, 0.0, 0.0));
        assert!(!e.snapshot().sensors.accelerometer);
        e.push_accel(0, Vec3::Y * 9.81);
        e.push_gyro(0, Vec3::ZERO);
        let s = e.snapshot().sensors;
        assert!(s.accelerometer && s.gyroscope);
        e.set_sensitivity(f32::NAN);
        assert_eq!(e.sensitivity(), 1.0);
        e.set_sensitivity(99.0);
        assert_eq!(e.sensitivity(), 4.0);
    }
}
