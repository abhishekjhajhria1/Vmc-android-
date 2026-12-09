//! The motion engine: sensor samples in, cue state out. Pure logic with no
//! threads or globals, so it is fully unit-testable on any machine.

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

        if !self.simulating
            && let Some(basis) = self.basis
        {
            let (lateral, longitudinal) = basis.project(linear);
            self.physics
                .step(dt, lateral, longitudinal, self.sensitivity);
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
        let (in_vehicle, confidence) = if self.simulating {
            (true, 1.0)
        } else {
            (self.detector.in_vehicle(), self.detector.confidence())
        };
        Snapshot {
            offset: self.physics.offset(),
            velocity: self.physics.velocity(),
            lateral: drive[0],
            longitudinal: drive[1],
            intensity: self.physics.intensity(),
            vehicle_confidence: confidence,
            in_vehicle,
            simulating: self.simulating,
            sensors: self.sensors,
        }
    }

    pub fn reset_motion(&mut self) {
        self.physics.reset();
        self.detector.reset();
        self.gravity = GravityEstimator::new();
        self.basis = None;
        self.last_accel_ns = None;
    }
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
