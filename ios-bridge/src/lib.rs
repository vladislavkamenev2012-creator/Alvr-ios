use libc::{c_void, size_t};
use std::os::raw::c_char;

pub type OnFrameCallback =
    extern "C" fn(ctx: *mut c_void, data: *const u8, len: size_t, pts_ms: u64, is_idr: bool);

#[repr(C)]
pub struct AlvrCallbacks {
    pub ctx: *mut c_void,
    pub on_frame: Option<OnFrameCallback>,
}

#[no_mangle]
pub extern "C" fn alvr_ios_start(
    _host_ip: *const c_char,
    _control_port: u16,
    _codec_hint: *const c_char,
    _callbacks: AlvrCallbacks,
) -> i32 {
    -4
}

#[no_mangle]
pub extern "C" fn alvr_ios_send_head_pose(
    _qx: f32,
    _qy: f32,
    _qz: f32,
    _qw: f32,
    _timestamp_ns: u64,
) {
}

#[no_mangle]
pub extern "C" fn alvr_ios_stop() {}

#[no_mangle]
pub extern "C" fn alvr_ios_version_string() -> *const c_char {
    b"0.2.1-protocol-required\0".as_ptr() as *const c_char
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn start_reports_missing_protocol_without_network_activity() {
        let result = alvr_ios_start(
            std::ptr::null(),
            9943,
            std::ptr::null(),
            AlvrCallbacks {
                ctx: std::ptr::null_mut(),
                on_frame: None,
            },
        );

        assert_eq!(result, -4);
    }
}
