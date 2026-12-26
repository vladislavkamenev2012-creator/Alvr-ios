use alvr_client_core::{ClientCapabilities, ClientCoreContext, ClientCoreEvent};
use alvr_common::{
    glam::{Quat, UVec2, Vec3},
    parking_lot::Mutex,
    DeviceMotion, Fov, Pose, ViewParams, HEAD_ID,
};
use alvr_packets::FaceData;
use alvr_session::CodecType;
use libc::{c_char, c_void, size_t};
use std::{
    ffi::{CStr, CString},
    net::{Ipv4Addr, SocketAddrV4, UdpSocket},
    ptr, slice,
    str::FromStr,
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, Once, OnceLock,
    },
    thread::{self, JoinHandle},
    time::Duration,
};

const CONTROL_PORT: u16 = 9943;

extern "C" {
    fn alvr_hostname(buffer: *mut c_char) -> u64;
}

pub type OnFrameCallback =
    extern "C" fn(ctx: *mut c_void, data: *const u8, len: size_t, pts_ns: u64) -> bool;

#[repr(C)]
pub struct AlvrCallbacks {
    pub ctx: *mut c_void,
    pub on_frame: Option<OnFrameCallback>,
}

#[repr(C)]
pub struct AlvrEvent {
    pub kind: i32,
    pub codec: i32,
}

struct Announcer {
    stop: Arc<AtomicBool>,
    thread: JoinHandle<()>,
}

static CLIENT: OnceLock<Mutex<Option<ClientCoreContext>>> = OnceLock::new();
static STATUS: Mutex<String> = Mutex::new(String::new());
static DECODER_CONFIG: Mutex<Vec<u8>> = Mutex::new(Vec::new());
static ANNOUNCER: Mutex<Option<Announcer>> = Mutex::new(None);
static LOGGING: Once = Once::new();

fn client() -> &'static Mutex<Option<ClientCoreContext>> {
    CLIENT.get_or_init(|| Mutex::new(None))
}

#[no_mangle]
pub extern "C" fn alvr_ios_start(
    host_ip: *const c_char,
    use_usb_tunnel: bool,
    callbacks: AlvrCallbacks,
) -> i32 {
    let Some(on_frame) = callbacks.on_frame else {
        return -1;
    };

    let host_ip = if use_usb_tunnel {
        None
    } else {
        if host_ip.is_null() {
            return -2;
        }
        let host_ip = unsafe { CStr::from_ptr(host_ip) }.to_string_lossy();
        let Ok(host_ip) = Ipv4Addr::from_str(&host_ip) else {
            return -3;
        };
        Some(host_ip)
    };

    LOGGING.call_once(alvr_client_core::init_logging);

    let mut client = client().lock();
    let context = client.get_or_insert_with(|| {
        ClientCoreContext::new(ClientCapabilities {
            default_view_resolution: UVec2::new(1280, 720),
            refresh_rates: vec![60.0],
            foveated_encoding: false,
            encoder_high_profile: true,
            encoder_10_bits: false,
            encoder_av1: false,
            prefer_10bit: false,
            prefer_full_range: false,
            preferred_encoding_gamma: 2.2,
            prefer_hdr: false,
        })
    });

    stop_announcer();
    if let Some(host_ip) = host_ip {
        let mut hostname_buffer = [0 as c_char; 64];
        let hostname_length = unsafe { alvr_hostname(ptr::null_mut()) } as usize;
        if hostname_length == 0 || hostname_length > hostname_buffer.len() {
            return -4;
        }
        unsafe {
            alvr_hostname(hostname_buffer.as_mut_ptr());
        }
        let hostname = unsafe { CStr::from_ptr(hostname_buffer.as_ptr()) }.to_bytes();
        if hostname.len() > 32 {
            return -5;
        }

        let mut packet = [0u8; 56];
        packet[..4].copy_from_slice(b"ALVR");
        packet[16..24].copy_from_slice(&alvr_common::protocol_id_u64().to_le_bytes());
        packet[24..24 + hostname.len()].copy_from_slice(hostname);

        let socket = match UdpSocket::bind("0.0.0.0:0") {
            Ok(socket) => socket,
            Err(_) => return -6,
        };
        let stop = Arc::new(AtomicBool::new(false));
        let thread_stop = Arc::clone(&stop);
        let target = SocketAddrV4::new(host_ip, CONTROL_PORT);
        let announcer_thread = match thread::Builder::new()
            .name("alvr-ios-announcer".to_owned())
            .spawn(move || {
                while !thread_stop.load(Ordering::Relaxed) {
                    if let Err(error) = socket.send_to(&packet, target) {
                        *STATUS.lock() = format!("Ошибка UDP-поиска ALVR: {error}");
                    }
                    thread::sleep(Duration::from_millis(500));
                }
            }) {
            Ok(thread) => thread,
            Err(_) => return -7,
        };
        *ANNOUNCER.lock() = Some(Announcer {
            stop,
            thread: announcer_thread,
        });
    }

    let callback_context = callbacks.ctx as usize;
    context.set_decoder_input_callback(Box::new(move |timestamp, data| {
        on_frame(
            callback_context as *mut c_void,
            data.as_ptr(),
            data.len(),
            timestamp.as_nanos() as u64,
        )
    }));
    context.resume();
    *STATUS.lock() = host_ip.map_or_else(
        || "Ожидание ALVR-сервера через USB".to_owned(),
        |host_ip| format!("Поиск ALVR-сервера: {host_ip}"),
    );
    0
}

#[no_mangle]
pub extern "C" fn alvr_ios_stop() {
    stop_announcer();
    if let Some(context) = client().lock().as_ref() {
        context.pause();
    }
}

fn stop_announcer() {
    if let Some(announcer) = ANNOUNCER.lock().take() {
        announcer.stop.store(true, Ordering::Relaxed);
        if announcer.thread.join().is_err() {
            *STATUS.lock() = "Ошибка остановки UDP-поиска ALVR".to_owned();
        }
    }
}

#[no_mangle]
pub extern "C" fn alvr_ios_send_head_pose(
    qx: f32,
    qy: f32,
    qz: f32,
    qw: f32,
    px: f32,
    py: f32,
    pz: f32,
    left_hand_positions: *const f32,
    right_hand_positions: *const f32,
    timestamp_ns: u64,
) {
    if let Some(context) = client().lock().as_ref() {
        context.send_tracking(
            Duration::from_nanos(timestamp_ns),
            vec![(
                *HEAD_ID,
                DeviceMotion {
                    pose: Pose {
                        orientation: Quat::from_xyzw(qx, qy, qz, qw),
                        position: Vec3::new(px, py, pz),
                    },
                    linear_velocity: Vec3::ZERO,
                    angular_velocity: Vec3::ZERO,
                },
            )],
            [
                hand_skeleton_from_positions(left_hand_positions),
                hand_skeleton_from_positions(right_hand_positions),
            ],
            FaceData::default(),
        );
    }
}

fn hand_skeleton_from_positions(positions: *const f32) -> Option<[Pose; 26]> {
    if positions.is_null() {
        return None;
    }

    let positions = unsafe { slice::from_raw_parts(positions, 26 * 3) };
    if !positions.iter().all(|value| value.is_finite()) {
        return None;
    }

    Some(std::array::from_fn(|joint| Pose {
        orientation: Quat::IDENTITY,
        position: Vec3::new(
            positions[joint * 3],
            positions[joint * 3 + 1],
            positions[joint * 3 + 2],
        ),
    }))
}

#[no_mangle]
pub extern "C" fn alvr_ios_send_view_params(ipd_m: f32) {
    let ipd = if ipd_m.is_finite() && (0.04..=0.08).contains(&ipd_m) {
        ipd_m
    } else {
        0.064
    };
    let fov = Fov::default();
    if let Some(context) = client().lock().as_ref() {
        context.send_view_params([
            ViewParams {
                pose: Pose {
                    orientation: Quat::IDENTITY,
                    position: Vec3::new(-ipd / 2.0, 0.0, 0.0),
                },
                fov,
            },
            ViewParams {
                pose: Pose {
                    orientation: Quat::IDENTITY,
                    position: Vec3::new(ipd / 2.0, 0.0, 0.0),
                },
                fov,
            },
        ]);
    }
}

#[no_mangle]
pub extern "C" fn alvr_ios_poll_event(event: *mut AlvrEvent) -> bool {
    if event.is_null() {
        return false;
    }

    let client = client().lock();
    let Some(context) = client.as_ref() else {
        return false;
    };

    let Some(next_event) = context.poll_event() else {
        return false;
    };

    let (kind, codec) = match next_event {
        ClientCoreEvent::UpdateHudMessage(message) => {
            *STATUS.lock() = message;
            (1, -1)
        }
        ClientCoreEvent::StreamingStarted(_) => {
            *STATUS.lock() = "Поток ALVR подключён".to_owned();
            (2, -1)
        }
        ClientCoreEvent::StreamingStopped => {
            *STATUS.lock() = "Поток ALVR остановлен".to_owned();
            (3, -1)
        }
        ClientCoreEvent::DecoderConfig { codec, config_nal } => {
            *DECODER_CONFIG.lock() = config_nal;
            let codec_id = match codec {
                CodecType::H264 => 0,
                CodecType::Hevc => 1,
                CodecType::AV1 => 2,
            };
            (4, codec_id)
        }
        ClientCoreEvent::Haptics { .. } => (5, -1),
        ClientCoreEvent::RealTimeConfig(_) => (6, -1),
    };

    unsafe {
        *event = AlvrEvent { kind, codec };
    }
    true
}

#[no_mangle]
pub extern "C" fn alvr_ios_copy_status(buffer: *mut c_char, capacity: size_t) -> size_t {
    let status = STATUS.lock();
    let Ok(status) = CString::new(status.as_str()) else {
        return 0;
    };
    let required = status.as_bytes_with_nul().len();
    if !buffer.is_null() && capacity >= required {
        unsafe {
            ptr::copy_nonoverlapping(status.as_ptr(), buffer, required);
        }
    }
    required
}

#[no_mangle]
pub extern "C" fn alvr_ios_copy_decoder_config(buffer: *mut u8, capacity: size_t) -> size_t {
    let config = DECODER_CONFIG.lock();
    if buffer.is_null() {
        return config.len();
    }
    let copied = config.len().min(capacity);
    unsafe {
        ptr::copy_nonoverlapping(config.as_ptr(), buffer, copied);
    }
    copied
}

#[no_mangle]
pub extern "C" fn alvr_ios_version_string() -> *const c_char {
    b"ALVR client core 20.14.1\0".as_ptr().cast()
}
