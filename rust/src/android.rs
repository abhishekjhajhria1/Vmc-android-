//! Reads the accelerometer and gyroscope straight from the Android NDK
//! (`libandroid.so`), on a dedicated thread. Samples go to the engine without
//! passing through Java/Kotlin or Dart.

use core::ffi::{c_int, c_void};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread::JoinHandle;

use crate::engine::SensorStatus;
use crate::math::Vec3;

#[repr(C)]
struct ASensorManager {
    _private: [u8; 0],
}
#[repr(C)]
struct ASensor {
    _private: [u8; 0],
}
#[repr(C)]
struct ASensorEventQueue {
    _private: [u8; 0],
}
#[repr(C)]
struct ALooper {
    _private: [u8; 0],
}

/// Mirror of `ASensorEvent` from `<android/sensor.h>`.
#[repr(C)]
#[derive(Clone, Copy)]
struct ASensorEvent {
    version: i32,
    sensor: i32,
    kind: i32,
    reserved0: i32,
    timestamp: i64,
    data: [f32; 16],
    flags: u32,
    reserved1: [i32; 3],
}

const _: () = assert!(core::mem::size_of::<ASensorEvent>() == 104);
const _: () = assert!(core::mem::offset_of!(ASensorEvent, timestamp) == 16);
const _: () = assert!(core::mem::offset_of!(ASensorEvent, data) == 24);
const _: () = assert!(core::mem::offset_of!(ASensorEvent, flags) == 88);

impl ASensorEvent {
    const ZEROED: ASensorEvent = ASensorEvent {
        version: 0,
        sensor: 0,
        kind: 0,
        reserved0: 0,
        timestamp: 0,
        data: [0.0; 16],
        flags: 0,
        reserved1: [0; 3],
    };
}

type ALooperCallback = Option<unsafe extern "C" fn(c_int, c_int, *mut c_void) -> c_int>;

#[link(name = "android")]
unsafe extern "C" {
    // Deprecated in API 26 in favour of a per-package variant, but available
    // on every Android version, so the library loads on old phones too.
    fn ASensorManager_getInstance() -> *mut ASensorManager;
    fn ASensorManager_getDefaultSensor(manager: *mut ASensorManager, kind: c_int)
    -> *const ASensor;
    fn ASensorManager_createEventQueue(
        manager: *mut ASensorManager,
        looper: *mut ALooper,
        ident: c_int,
        callback: ALooperCallback,
        data: *mut c_void,
    ) -> *mut ASensorEventQueue;
    fn ASensorManager_destroyEventQueue(
        manager: *mut ASensorManager,
        queue: *mut ASensorEventQueue,
    ) -> c_int;
    fn ASensorEventQueue_enableSensor(
        queue: *mut ASensorEventQueue,
        sensor: *const ASensor,
    ) -> c_int;
    fn ASensorEventQueue_disableSensor(
        queue: *mut ASensorEventQueue,
        sensor: *const ASensor,
    ) -> c_int;
    fn ASensorEventQueue_setEventRate(
        queue: *mut ASensorEventQueue,
        sensor: *const ASensor,
        usec: i32,
    ) -> c_int;
    fn ASensorEventQueue_getEvents(
        queue: *mut ASensorEventQueue,
        events: *mut ASensorEvent,
        count: usize,
    ) -> isize;
    fn ALooper_prepare(opts: c_int) -> *mut ALooper;
    fn ALooper_pollOnce(
        timeout_ms: c_int,
        out_fd: *mut c_int,
        out_events: *mut c_int,
        out_data: *mut *mut c_void,
    ) -> c_int;
}

const ASENSOR_TYPE_ACCELEROMETER: c_int = 1;
const ASENSOR_TYPE_GYROSCOPE: c_int = 4;
const ALOOPER_PREPARE_ALLOW_NON_CALLBACKS: c_int = 1;
const LOOPER_IDENT: c_int = 3;
/// 50 Hz ("game" rate): smooth cues, modest battery use.
const SAMPLE_PERIOD_US: i32 = 20_000;
/// How often the thread checks whether it should stop.
const POLL_TIMEOUT_MS: c_int = 100;

#[derive(Clone, Copy, Debug)]
pub enum Sample {
    Accel(i64, Vec3),
    Gyro(i64, Vec3),
}

/// Receives sensor data on the sensor thread.
pub trait SensorSink: Send + 'static {
    fn status(&mut self, status: SensorStatus);
    fn samples(&mut self, batch: &[Sample]);
}

/// A running sensor thread. Dropping it asks the thread to stop; the thread
/// notices within [`POLL_TIMEOUT_MS`] and releases the sensors.
pub struct SensorThread {
    running: Arc<AtomicBool>,
    _handle: Option<JoinHandle<()>>,
}

impl Drop for SensorThread {
    fn drop(&mut self) {
        self.running.store(false, Ordering::Release);
    }
}

pub fn spawn(sink: impl SensorSink) -> SensorThread {
    let running = Arc::new(AtomicBool::new(true));
    let flag = Arc::clone(&running);
    let handle = std::thread::Builder::new()
        .name("vmc-sensors".into())
        .spawn(move || run(flag, sink))
        .ok();
    SensorThread {
        running,
        _handle: handle,
    }
}

fn run(running: Arc<AtomicBool>, mut sink: impl SensorSink) {
    // SAFETY: plain NDK calls on this thread's own looper and queue. Every
    // pointer is null-checked, and the queue is destroyed before returning.
    unsafe {
        let looper = ALooper_prepare(ALOOPER_PREPARE_ALLOW_NON_CALLBACKS);
        let manager = ASensorManager_getInstance();
        if looper.is_null() || manager.is_null() {
            sink.status(SensorStatus::default());
            return;
        }
        let accel = ASensorManager_getDefaultSensor(manager, ASENSOR_TYPE_ACCELEROMETER);
        let gyro = ASensorManager_getDefaultSensor(manager, ASENSOR_TYPE_GYROSCOPE);
        let queue = ASensorManager_createEventQueue(
            manager,
            looper,
            LOOPER_IDENT,
            None,
            core::ptr::null_mut(),
        );
        if queue.is_null() {
            sink.status(SensorStatus::default());
            return;
        }

        let enable = |sensor: *const ASensor| -> bool {
            if sensor.is_null() || ASensorEventQueue_enableSensor(queue, sensor) < 0 {
                return false;
            }
            ASensorEventQueue_setEventRate(queue, sensor, SAMPLE_PERIOD_US);
            true
        };
        let status = SensorStatus {
            accelerometer: enable(accel),
            gyroscope: enable(gyro),
        };
        sink.status(status);

        if status.accelerometer {
            let mut events = [ASensorEvent::ZEROED; 32];
            let mut batch = [Sample::Accel(0, Vec3::ZERO); 32];
            while running.load(Ordering::Acquire) {
                ALooper_pollOnce(
                    POLL_TIMEOUT_MS,
                    core::ptr::null_mut(),
                    core::ptr::null_mut(),
                    core::ptr::null_mut(),
                );
                loop {
                    let n = ASensorEventQueue_getEvents(queue, events.as_mut_ptr(), events.len());
                    if n <= 0 {
                        break;
                    }
                    let mut count = 0;
                    for e in &events[..n as usize] {
                        let v = Vec3::new(e.data[0], e.data[1], e.data[2]);
                        let sample = match e.kind {
                            ASENSOR_TYPE_ACCELEROMETER => Sample::Accel(e.timestamp, v),
                            ASENSOR_TYPE_GYROSCOPE => Sample::Gyro(e.timestamp, v),
                            _ => continue,
                        };
                        batch[count] = sample;
                        count += 1;
                    }
                    sink.samples(&batch[..count]);
                }
            }
        }

        if status.accelerometer {
            ASensorEventQueue_disableSensor(queue, accel);
        }
        if status.gyroscope {
            ASensorEventQueue_disableSensor(queue, gyro);
        }
        ASensorManager_destroyEventQueue(manager, queue);
    }
}
