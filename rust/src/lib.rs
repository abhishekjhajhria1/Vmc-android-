//! # vmc_core — the motion engine behind Vehicle Motion Cues
//!
//! Reading a phone in a moving car makes many people queasy: the eyes say
//! "still", the inner ear says "moving". Motion cues are small on-screen
//! shapes that move with the vehicle's acceleration so the two agree again.
//!
//! This crate does all the motion work for the Flutter app:
//!
//! * [`android`]: reads the accelerometer and gyroscope through the NDK;
//! * [`fusion`]: removes gravity to get the vehicle's own acceleration;
//! * [`cues`]: maps that onto the screen and animates the cues with an
//!   anticipatory spring model that keeps pace with the motion;
//! * [`comfort`]: estimates the motion-sickness dose of the ride;
//! * [`detector`]: decides when you are in a moving vehicle (for Automatic mode);
//! * [`sim`]: a scripted demo drive for previews and emulators;
//! * [`ffi`]: the small C ABI that Dart calls through `dart:ffi`.

pub mod comfort;
pub mod cues;
pub mod detector;
pub mod engine;
pub mod ffi;
pub mod fusion;
pub mod math;
pub mod sim;

#[cfg(target_os = "android")]
pub mod android;

#[cfg(test)]
mod testing;

pub use engine::{Engine, SensorStatus, Snapshot};
pub use ffi::VmcFrame;
