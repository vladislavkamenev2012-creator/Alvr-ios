use libc::{c_void, size_t};
use std::ffi::CStr;
use std::net::{SocketAddr, UdpSocket};
use std::os::raw::c_char;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

pub type OnFrameCallback = extern "C" fn(
    ctx: *mut c_void,
    data: *const u8,
    len: size_t,
    pts_ms: u64,
    is_idr: bool,
);

#[repr(C)]
pub struct AlvrCallbacks {
    pub ctx: *mut c_void,
    pub on_frame: Option<OnFrameCallback>,
}

struct SessionState {
    target: Option<SocketAddr>,
    socket: Option<UdpSocket>,
    callbacks: Option<AlvrCallbacks>,
}

static RUNNING: AtomicBool = AtomicBool::new(false);
static STATE: Mutex<SessionState> = Mutex::new(SessionState {
    target: None,
    socket: None,
    callbacks: None,
});

#[no_mangle]
pub extern "C" fn alvr_ios_start(
    host_ip: *const c_char,
    control_port: u16,
    _codec_hint: *const c_char,
    callbacks: AlvrCallbacks,
) -> i32 {
    if host_ip.is_null() {
        return -1;
    }
    let ip_str = unsafe { CStr::from_ptr(host_ip) }.to_string_lossy();
    let addr_str = format!("{}:{}", ip_str, control_port);
    let Ok(addr) = addr_str.parse::<SocketAddr>() else {
        return -2;
    };

    let Ok(socket) = UdpSocket::bind("0.0.0.0:0") else {
        return -3;
    };
    let _ = socket.set_nonblocking(true);

    if let Ok(mut guard) = STATE.lock() {
        let _ = socket.send_to(b"ALVR_IOS_HELLO", addr);
        guard.target = Some(addr);
        guard.socket = Some(socket);
        guard.callbacks = Some(callbacks);
    }

    RUNNING.store(true, Ordering::SeqCst);
    0
}

#[no_mangle]
pub extern "C" fn alvr_ios_send_head_pose(
    qx: f32,
    qy: f32,
    qz: f32,
    qw: f32,
    timestamp_ns: u64,
) {
    if !RUNNING.load(Ordering::SeqCst) {
        return;
    }
    if let Ok(guard) = STATE.lock() {
        if let (Some(sock), Some(addr)) = (&guard.socket, guard.target) {
            let mut buf = [0u8; 24];
            buf[0..4].copy_from_slice(&qx.to_le_bytes());
            buf[4..8].copy_from_slice(&qy.to_le_bytes());
            buf[8..12].copy_from_slice(&qz.to_le_bytes());
            buf[12..16].copy_from_slice(&qw.to_le_bytes());
            buf[16..24].copy_from_slice(&timestamp_ns.to_le_bytes());
            let _ = sock.send_to(&buf, addr);
        }
    }
}

#[no_mangle]
pub extern "C" fn alvr_ios_stop() {
    RUNNING.store(false, Ordering::SeqCst);
    if let Ok(mut guard) = STATE.lock() {
        guard.socket = None;
        guard.target = None;
        guard.callbacks = None;
    }
}

#[no_mangle]
pub extern "C" fn alvr_ios_version_string() -> *const c_char {
    b"0.2.0-udp-bridge\0".as_ptr() as *const c_char
}
