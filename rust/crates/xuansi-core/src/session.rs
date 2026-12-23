use std::ffi::{c_void, CStr, CString};
use std::net::SocketAddr;
use std::os::raw::c_char;
use std::sync::Arc;
use tokio::net::UdpSocket;
use tokio::runtime::Runtime;
use tokio::sync::mpsc;
use xuansi_crypto::DeviceIdentity;
use xuansi_net::media::{MediaFragmenter, MediaReassembler};
use xuansi_net::transport::EncryptedUdpSession;

const CHANNEL_VIDEO: u8 = 1;
const CHANNEL_CONTROL: u8 = 2;
const DEFAULT_SALT: &[u8] = b"xuansi-desk-e2ee-v1";

pub type VideoFrameCallback = extern "C" fn(
    user_data: *mut c_void,
    codec: u8,
    is_keyframe: bool,
    timestamp_us: u64,
    data: *const u8,
    len: usize,
);

pub type ControlJsonCallback = extern "C" fn(user_data: *mut c_void, json_utf8: *const c_char);

pub type StateCallback = extern "C" fn(user_data: *mut c_void, state_utf8: *const c_char);

struct CallbackContext {
    user_data: usize, // Send-safe opaque pointer representation
    on_video: Option<VideoFrameCallback>,
    on_control: Option<ControlJsonCallback>,
    on_state: Option<StateCallback>,
}

impl CallbackContext {
    fn emit_state(&self, state: &str) {
        if let Some(cb) = self.on_state {
            if let Ok(c) = CString::new(state) {
                cb(self.user_data as *mut c_void, c.as_ptr());
            }
        }
    }

    fn emit_control(&self, json: &str) {
        if let Some(cb) = self.on_control {
            if let Ok(c) = CString::new(json) {
                cb(self.user_data as *mut c_void, c.as_ptr());
            }
        }
    }

    fn emit_video(&self, codec: u8, is_keyframe: bool, timestamp_us: u64, payload: &[u8]) {
        if let Some(cb) = self.on_video {
            cb(
                self.user_data as *mut c_void,
                codec,
                is_keyframe,
                timestamp_us,
                payload.as_ptr(),
                payload.len(),
            );
        }
    }
}

enum OutboundCommand {
    VideoFrame {
        codec: u8,
        is_keyframe: bool,
        timestamp_us: u64,
        data: Vec<u8>,
        enable_fec: bool,
    },
    ControlJson(String),
    Shutdown,
}

#[repr(C)]
pub struct XuanSiSessionHandle {
    runtime: Runtime,
    tx: mpsc::UnboundedSender<OutboundCommand>,
}

fn spawn_session_loop(
    runtime: &Runtime,
    is_host: bool,
    addr: SocketAddr,
    ctx: Arc<CallbackContext>,
) -> mpsc::UnboundedSender<OutboundCommand> {
    let (tx, mut rx) = mpsc::unbounded_channel::<OutboundCommand>();
    let identity = DeviceIdentity::generate();

    runtime.spawn(async move {
        ctx.emit_state(if is_host { "listening" } else { "connecting" });

        let session_result = if is_host {
            match UdpSocket::bind(addr).await {
                Ok(sock) => EncryptedUdpSession::accept(sock, &identity, DEFAULT_SALT).await,
                Err(e) => Err(e.into()),
            }
        } else {
            EncryptedUdpSession::connect(addr, &identity, DEFAULT_SALT).await
        };

        let mut session = match session_result {
            Ok(s) => {
                ctx.emit_state("connected");
                s
            }
            Err(err) => {
                ctx.emit_state(&format!("error:{err}"));
                return;
            }
        };

        let mut fragmenter = MediaFragmenter::new();
        let mut reassembler = MediaReassembler::new();

        // Keepalive/re-handshake resilience: allow host to accept a new handshake or data cleanly
        loop {
            tokio::select! {
                maybe_cmd = rx.recv() => {
                    match maybe_cmd {
                        Some(OutboundCommand::VideoFrame { codec, is_keyframe, timestamp_us, data, enable_fec }) => {
                            let shards = fragmenter.fragment_frame(codec, is_keyframe, timestamp_us, &data, enable_fec);
                            for shard in shards {
                                let mut framed = Vec::with_capacity(1 + shard.len());
                                framed.push(CHANNEL_VIDEO);
                                framed.extend_from_slice(&shard);
                                if session.send_encrypted(&framed).await.is_err() {
                                    break;
                                }
                            }
                        }
                        Some(OutboundCommand::ControlJson(json)) => {
                            let mut framed = Vec::with_capacity(1 + json.len());
                            framed.push(CHANNEL_CONTROL);
                            framed.extend_from_slice(json.as_bytes());
                            let _ = session.send_encrypted(&framed).await;
                        }
                        Some(OutboundCommand::Shutdown) | None => {
                            ctx.emit_state("closed");
                            break;
                        }
                    }
                }
                recv_res = session.recv_encrypted() => {
                    match recv_res {
                        Ok(packet) if !packet.is_empty() => {
                            match packet[0] {
                                CHANNEL_VIDEO => {
                                    if let Some(frame) = reassembler.push_datagram(&packet[1..]) {
                                        ctx.emit_video(frame.codec, frame.is_keyframe, frame.timestamp_us, &frame.payload);
                                    }
                                }
                                CHANNEL_CONTROL => {
                                    if let Ok(json) = std::str::from_utf8(&packet[1..]) {
                                        ctx.emit_control(json);
                                    }
                                }
                                _ => {}
                            }
                        }
                        Ok(_) => {}
                        Err(_) => {
                            // Ignore transient malformed/replayed datagrams in UDP mode
                        }
                    }
                }
            }
        }
    });

    tx
}

/// Starts a real E2EE direct UDP host listener on `bind_addr` (e.g. "0.0.0.0:21118").
///
/// # Safety
/// `bind_addr` must be a valid null-terminated UTF-8 C string.
#[no_mangle]
pub unsafe extern "C" fn xuansi_host_listen_direct(
    bind_addr: *const c_char,
    user_data: *mut c_void,
    on_video: Option<VideoFrameCallback>,
    on_control: Option<ControlJsonCallback>,
    on_state: Option<StateCallback>,
) -> *mut XuanSiSessionHandle {
    if bind_addr.is_null() {
        return std::ptr::null_mut();
    }
    let addr_str = unsafe { CStr::from_ptr(bind_addr) }.to_string_lossy();
    let Ok(addr) = addr_str.parse::<SocketAddr>() else {
        return std::ptr::null_mut();
    };
    let Ok(runtime) = Runtime::new() else {
        return std::ptr::null_mut();
    };
    let ctx = Arc::new(CallbackContext {
        user_data: user_data as usize,
        on_video,
        on_control,
        on_state,
    });
    let tx = spawn_session_loop(&runtime, true, addr, ctx);
    Box::into_raw(Box::new(XuanSiSessionHandle { runtime, tx }))
}

/// Connects to a remote host directly via E2EE UDP (e.g. "127.0.0.1:21118").
///
/// # Safety
/// `peer_addr` must be a valid null-terminated UTF-8 C string.
#[no_mangle]
pub unsafe extern "C" fn xuansi_controller_connect_direct(
    peer_addr: *const c_char,
    user_data: *mut c_void,
    on_video: Option<VideoFrameCallback>,
    on_control: Option<ControlJsonCallback>,
    on_state: Option<StateCallback>,
) -> *mut XuanSiSessionHandle {
    if peer_addr.is_null() {
        return std::ptr::null_mut();
    }
    let addr_str = unsafe { CStr::from_ptr(peer_addr) }.to_string_lossy();
    let Ok(addr) = addr_str.parse::<SocketAddr>() else {
        return std::ptr::null_mut();
    };
    let Ok(runtime) = Runtime::new() else {
        return std::ptr::null_mut();
    };
    let ctx = Arc::new(CallbackContext {
        user_data: user_data as usize,
        on_video,
        on_control,
        on_state,
    });
    let tx = spawn_session_loop(&runtime, false, addr, ctx);
    Box::into_raw(Box::new(XuanSiSessionHandle { runtime, tx }))
}

/// Sends an encoded video frame (fragmented + FEC + E2EE encrypted) over the active session.
///
/// # Safety
/// `session` must be valid; `data` must point to `len` readable bytes.
#[no_mangle]
pub unsafe extern "C" fn xuansi_session_send_video_frame(
    session: *const XuanSiSessionHandle,
    codec: u8,
    is_keyframe: bool,
    timestamp_us: u64,
    data: *const u8,
    len: usize,
    enable_fec: bool,
) -> bool {
    if session.is_null() || data.is_null() || len == 0 {
        return false;
    }
    let handle = unsafe { &*session };
    let slice = unsafe { std::slice::from_raw_parts(data, len) };
    handle
        .tx
        .send(OutboundCommand::VideoFrame {
            codec,
            is_keyframe,
            timestamp_us,
            data: slice.to_vec(),
            enable_fec,
        })
        .is_ok()
}

/// Sends an E2EE encrypted control JSON message (mouse, keyboard, clipboard, virtual display).
///
/// # Safety
/// `session` and `json_utf8` must be valid pointers.
#[no_mangle]
pub unsafe extern "C" fn xuansi_session_send_control_json(
    session: *const XuanSiSessionHandle,
    json_utf8: *const c_char,
) -> bool {
    if session.is_null() || json_utf8.is_null() {
        return false;
    }
    let handle = unsafe { &*session };
    let json = unsafe { CStr::from_ptr(json_utf8) }
        .to_string_lossy()
        .into_owned();
    handle.tx.send(OutboundCommand::ControlJson(json)).is_ok()
}

/// Gracefully closes and frees an active session handle.
///
/// # Safety
/// `session` must be a valid pointer returned by `xuansi_host_listen_direct` or `xuansi_controller_connect_direct`, or null.
#[no_mangle]
pub unsafe extern "C" fn xuansi_session_close(session: *mut XuanSiSessionHandle) {
    if !session.is_null() {
        let handle = unsafe { Box::from_raw(session) };
        let _ = handle.tx.send(OutboundCommand::Shutdown);
        handle.runtime.shutdown_background();
    }
}
