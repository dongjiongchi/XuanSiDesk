pub mod file_transfer;
pub mod session;

use serde::{Deserialize, Serialize};
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use xuansi_crypto::DeviceIdentity;
use xuansi_net::{ConnectionTarget, NetError};
use xuansi_proto::display::{
    ColorSpace, DisplayCapabilityProfile, ResolvedVirtualDisplaySpec, VideoCodec,
};

pub const MAX_SUPPORTED_WIDTH: u32 = 3840;
pub const MAX_SUPPORTED_HEIGHT: u32 = 2160;
pub const MAX_SUPPORTED_REFRESH_HZ: f64 = 144.0;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct HostEncoderCapabilities {
    pub max_width: u32,
    pub max_height: u32,
    pub max_refresh_rate: f64,
    pub supports_av1: bool,
    pub supports_hevc: bool,
    pub supports_ten_bit: bool,
}

impl Default for HostEncoderCapabilities {
    fn default() -> Self {
        Self {
            max_width: MAX_SUPPORTED_WIDTH,
            max_height: MAX_SUPPORTED_HEIGHT,
            max_refresh_rate: MAX_SUPPORTED_REFRESH_HZ,
            supports_av1: false,
            supports_hevc: true,
            supports_ten_bit: true,
        }
    }
}

/// JSON-friendly DTO for FFI bridging (Swift / C# / Kotlin)
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct DisplayCapabilityInput {
    pub physical_width: u32,
    pub physical_height: u32,
    pub logical_width: u32,
    pub logical_height: u32,
    pub scale_factor: f32,
    pub max_refresh_rate: f64,
    pub ppi: u32,
    pub physical_width_mm: f64,
    pub physical_height_mm: f64,
    pub color_space: String, // "sRGB", "displayP3", "rec2020"
    pub hdr_supported: bool,
    pub is_hidpi: bool,
    pub supports_av1: bool,
    pub supports_hevc: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ResolvedVirtualDisplayOutput {
    pub active: bool,
    pub logical_width: u32,
    pub logical_height: u32,
    pub physical_width: u32,
    pub physical_height: u32,
    pub refresh_rate: f64,
    pub hi_dpi: bool,
    pub color_space: String,
    pub negotiated_codec: String,
    pub ten_bit_color: bool,
}

/// Core matching algorithm: takes the controller's probed monitor parameters and the host GPU's
/// hardware encoder limits, and resolves the optimal virtual display specification (up to 4K@144Hz).
pub fn resolve_best_virtual_display(
    controller: &DisplayCapabilityProfile,
    host: &HostEncoderCapabilities,
    fps_cap_override: Option<u32>,
) -> ResolvedVirtualDisplaySpec {
    let max_w = host.max_width.min(MAX_SUPPORTED_WIDTH);
    let max_h = host.max_height.min(MAX_SUPPORTED_HEIGHT);

    let raw_phys_w = controller.physical_width.max(640);
    let raw_phys_h = controller.physical_height.max(480);

    let scale_down = (max_w as f64 / raw_phys_w as f64)
        .min(max_h as f64 / raw_phys_h as f64)
        .min(1.0);

    // Align to even pixel dimensions required by YUV 4:2:0 / 4:4:4 hardware encoders.
    let physical_width = (((raw_phys_w as f64 * scale_down).round() as u32) & !1).max(640);
    let physical_height = (((raw_phys_h as f64 * scale_down).round() as u32) & !1).max(480);

    let hi_dpi = controller.is_hidpi && controller.scale_factor >= 1.5;
    let (logical_width, logical_height) = if hi_dpi {
        ((physical_width / 2) & !1, (physical_height / 2) & !1)
    } else {
        (physical_width, physical_height)
    };

    let mut refresh_rate = controller
        .max_refresh_rate
        .min(host.max_refresh_rate)
        .min(MAX_SUPPORTED_REFRESH_HZ)
        .clamp(24.0, MAX_SUPPORTED_REFRESH_HZ);

    if let Some(cap) = fps_cap_override.filter(|&c| c > 0) {
        refresh_rate = refresh_rate.min(cap as f64);
    }

    let negotiated_codec = negotiate_codec(&controller.supported_decoders, host);
    let ten_bit_color = controller.hdr_supported
        && host.supports_ten_bit
        && matches!(negotiated_codec, VideoCodec::Hevc | VideoCodec::Av1);

    let color_space = if controller.color_space == ColorSpace::Unspecified as i32 {
        ColorSpace::Srgb as i32
    } else {
        controller.color_space
    };

    ResolvedVirtualDisplaySpec {
        active: true,
        display_id: 0,
        logical_width,
        logical_height,
        physical_width,
        physical_height,
        refresh_rate,
        hi_dpi,
        color_space,
        negotiated_codec: negotiated_codec as i32,
        ten_bit_color,
    }
}

fn negotiate_codec(controller_decoders: &[i32], host: &HostEncoderCapabilities) -> VideoCodec {
    let has = |codec: VideoCodec| controller_decoders.contains(&(codec as i32));
    if host.supports_av1 && has(VideoCodec::Av1) {
        VideoCodec::Av1
    } else if host.supports_hevc && has(VideoCodec::Hevc) {
        VideoCodec::Hevc
    } else {
        VideoCodec::H264
    }
}

fn color_space_from_str(s: &str) -> ColorSpace {
    match s.to_ascii_lowercase().as_str() {
        "displayp3" | "display_p3" | "p3" => ColorSpace::DisplayP3,
        "adobergb" | "adobe_rgb" => ColorSpace::AdobeRgb,
        "rec709" => ColorSpace::Rec709,
        "dcip3" | "dci_p3" => ColorSpace::DciP3,
        "rec2020" => ColorSpace::Rec2020,
        _ => ColorSpace::Srgb,
    }
}

fn color_space_to_str(val: i32) -> &'static str {
    match ColorSpace::try_from(val).unwrap_or(ColorSpace::Srgb) {
        ColorSpace::DisplayP3 => "displayP3",
        ColorSpace::AdobeRgb => "adobeRGB",
        ColorSpace::Rec709 => "rec709",
        ColorSpace::DciP3 => "dciP3",
        ColorSpace::Rec2020 => "rec2020",
        _ => "sRGB",
    }
}

fn codec_to_str(val: i32) -> &'static str {
    match VideoCodec::try_from(val).unwrap_or(VideoCodec::H264) {
        VideoCodec::Av1 => "AV1",
        VideoCodec::Hevc => "HEVC",
        _ => "H.264",
    }
}

pub struct XuanSiEngine {
    identity: DeviceIdentity,
}

impl XuanSiEngine {
    pub fn new() -> Self {
        Self {
            identity: DeviceIdentity::generate(),
        }
    }

    pub fn local_device_id(&self) -> &str {
        self.identity.device_id()
    }

    pub fn parse_target(&self, input: &str) -> Result<ConnectionTarget, NetError> {
        ConnectionTarget::parse(input)
    }
}

impl Default for XuanSiEngine {
    fn default() -> Self {
        Self::new()
    }
}

// ============================================================================
// C-ABI Exports for Swift (macOS), C# (Windows), Kotlin/JNI (Android)
// ============================================================================

#[repr(C)]
pub struct XuanSiEngineHandle {
    inner: XuanSiEngine,
}

fn into_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("").unwrap())
        .into_raw()
}

#[no_mangle]
pub extern "C" fn xuansi_core_abi_version() -> u32 {
    1
}

#[no_mangle]
pub extern "C" fn xuansi_engine_new() -> *mut XuanSiEngineHandle {
    Box::into_raw(Box::new(XuanSiEngineHandle {
        inner: XuanSiEngine::new(),
    }))
}

/// # Safety
/// `handle` must be a valid pointer returned by `xuansi_engine_new` or null.
#[no_mangle]
pub unsafe extern "C" fn xuansi_engine_free(handle: *mut XuanSiEngineHandle) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// # Safety
/// `handle` must be a valid pointer returned by `xuansi_engine_new`.
#[no_mangle]
pub unsafe extern "C" fn xuansi_engine_device_id(handle: *const XuanSiEngineHandle) -> *mut c_char {
    if handle.is_null() {
        return into_c_string(String::new());
    }
    let engine = unsafe { &(*handle).inner };
    into_c_string(engine.local_device_id().to_string())
}

/// # Safety
/// `raw_input` must be a valid null-terminated UTF-8 C string.
#[no_mangle]
pub unsafe extern "C" fn xuansi_parse_target_json(raw_input: *const c_char) -> *mut c_char {
    if raw_input.is_null() {
        return into_c_string(r#"{"ok":false,"error":"null input"}"#.to_string());
    }
    let input = unsafe { CStr::from_ptr(raw_input) }.to_string_lossy();
    let json = match ConnectionTarget::parse(&input) {
        Ok(ConnectionTarget::DeviceId(id)) => serde_json::json!({
            "ok": true,
            "kind": "device_id",
            "value": id
        }),
        Ok(ConnectionTarget::DirectIp(addr)) => serde_json::json!({
            "ok": true,
            "kind": "direct_ip",
            "value": addr.to_string()
        }),
        Ok(ConnectionTarget::DirectHost { host, port }) => serde_json::json!({
            "ok": true,
            "kind": "direct_host",
            "value": format!("{host}:{port}")
        }),
        Err(err) => serde_json::json!({
            "ok": false,
            "error": err.to_string()
        }),
    };
    into_c_string(json.to_string())
}

/// # Safety
/// `profile_json` must be a valid null-terminated UTF-8 C string containing `DisplayCapabilityInput` JSON.
#[no_mangle]
pub unsafe extern "C" fn xuansi_resolve_virtual_display_json(
    profile_json: *const c_char,
) -> *mut c_char {
    if profile_json.is_null() {
        return into_c_string(r#"{"ok":false,"error":"null input"}"#.to_string());
    }
    let raw = unsafe { CStr::from_ptr(profile_json) }.to_string_lossy();
    let parsed: Result<DisplayCapabilityInput, _> = serde_json::from_str(&raw);
    match parsed {
        Ok(input) => {
            let mut decoders = vec![VideoCodec::H264 as i32];
            if input.supports_hevc {
                decoders.push(VideoCodec::Hevc as i32);
            }
            if input.supports_av1 {
                decoders.push(VideoCodec::Av1 as i32);
            }
            let proto_profile = DisplayCapabilityProfile {
                physical_width: input.physical_width,
                physical_height: input.physical_height,
                logical_width: input.logical_width,
                logical_height: input.logical_height,
                scale_factor: input.scale_factor,
                max_refresh_rate: input.max_refresh_rate,
                ppi: input.ppi,
                physical_width_mm: input.physical_width_mm,
                physical_height_mm: input.physical_height_mm,
                color_space: color_space_from_str(&input.color_space) as i32,
                hdr_supported: input.hdr_supported,
                is_hidpi: input.is_hidpi,
                supported_decoders: decoders,
            };
            let resolved = resolve_best_virtual_display(
                &proto_profile,
                &HostEncoderCapabilities::default(),
                None,
            );
            let output = ResolvedVirtualDisplayOutput {
                active: resolved.active,
                logical_width: resolved.logical_width,
                logical_height: resolved.logical_height,
                physical_width: resolved.physical_width,
                physical_height: resolved.physical_height,
                refresh_rate: resolved.refresh_rate,
                hi_dpi: resolved.hi_dpi,
                color_space: color_space_to_str(resolved.color_space).to_string(),
                negotiated_codec: codec_to_str(resolved.negotiated_codec).to_string(),
                ten_bit_color: resolved.ten_bit_color,
            };
            into_c_string(serde_json::to_string(&output).unwrap_or_default())
        }
        Err(err) => into_c_string(
            serde_json::json!({
                "ok": false,
                "error": err.to_string()
            })
            .to_string(),
        ),
    }
}

/// # Safety
/// `ptr` must be a valid pointer returned by a `xuansi_*` string function or null.
#[no_mangle]
pub unsafe extern "C" fn xuansi_string_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(unsafe { CString::from_raw(ptr) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_4k_144hz_hidpi_virtual_display() {
        let controller = DisplayCapabilityProfile {
            physical_width: 3840,
            physical_height: 2160,
            logical_width: 1920,
            logical_height: 1080,
            scale_factor: 2.0,
            max_refresh_rate: 144.0,
            ppi: 163,
            physical_width_mm: 597.0,
            physical_height_mm: 336.0,
            color_space: ColorSpace::DisplayP3 as i32,
            hdr_supported: true,
            is_hidpi: true,
            supported_decoders: vec![VideoCodec::Av1 as i32, VideoCodec::Hevc as i32],
        };
        let host = HostEncoderCapabilities {
            supports_av1: true,
            ..Default::default()
        };

        let resolved = resolve_best_virtual_display(&controller, &host, None);
        assert_eq!(resolved.physical_width, 3840);
        assert_eq!(resolved.physical_height, 2160);
        assert_eq!(resolved.logical_width, 1920);
        assert_eq!(resolved.logical_height, 1080);
        assert!(resolved.hi_dpi);
        assert_eq!(resolved.refresh_rate, 144.0);
        assert_eq!(resolved.negotiated_codec, VideoCodec::Av1 as i32);
        assert!(resolved.ten_bit_color);
        assert_eq!(resolved.color_space, ColorSpace::DisplayP3 as i32);
    }

    #[test]
    fn downscales_5k_retina_to_4k_cap_preserving_aspect() {
        let controller = DisplayCapabilityProfile {
            physical_width: 5120,
            physical_height: 2880,
            logical_width: 2560,
            logical_height: 1440,
            scale_factor: 2.0,
            max_refresh_rate: 120.0,
            ppi: 218,
            physical_width_mm: 597.0,
            physical_height_mm: 336.0,
            color_space: ColorSpace::DisplayP3 as i32,
            hdr_supported: false,
            is_hidpi: true,
            supported_decoders: vec![VideoCodec::Hevc as i32],
        };
        let resolved =
            resolve_best_virtual_display(&controller, &HostEncoderCapabilities::default(), None);
        assert_eq!(resolved.physical_width, 3840);
        assert_eq!(resolved.physical_height, 2160);
        assert_eq!(resolved.refresh_rate, 120.0);
        assert_eq!(resolved.negotiated_codec, VideoCodec::Hevc as i32);
    }

    #[test]
    fn c_abi_device_id_and_target_parse_work() {
        let handle = xuansi_engine_new();
        assert!(!handle.is_null());
        unsafe {
            let id_ptr = xuansi_engine_device_id(handle);
            let id = CStr::from_ptr(id_ptr).to_string_lossy().into_owned();
            assert_eq!(id.len(), 9);
            xuansi_string_free(id_ptr);

            let input = CString::new("192.168.1.88").unwrap();
            let parsed_ptr = xuansi_parse_target_json(input.as_ptr());
            let parsed = CStr::from_ptr(parsed_ptr).to_string_lossy().into_owned();
            assert!(parsed.contains("direct_ip"));
            assert!(parsed.contains("192.168.1.88:21118"));
            xuansi_string_free(parsed_ptr);

            xuansi_engine_free(handle);
        }
    }
}
