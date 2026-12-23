use serde::{Deserialize, Serialize};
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

/// Core matching algorithm: takes the controller's probed monitor parameters and the host GPU's
/// hardware encoder limits, and resolves the optimal virtual display specification (up to 4K@144Hz).
pub fn resolve_best_virtual_display(
    controller: &DisplayCapabilityProfile,
    host: &HostEncoderCapabilities,
    fps_cap_override: Option<u32>,
) -> ResolvedVirtualDisplaySpec {
    let max_w = host.max_width.min(MAX_SUPPORTED_WIDTH);
    let max_h = host.max_height.min(MAX_SUPPORTED_HEIGHT);

    // Determine target physical resolution bounded by 4K and host encoder limit, preserving aspect ratio.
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
        // Matches VControlScreen's 2x HiDPI backing strategy on macOS CoreDisplay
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

/// Minimal C-ABI probe symbol for Swift / C# / JNI smoke verification.
#[no_mangle]
pub extern "C" fn xuansi_core_abi_version() -> u32 {
    1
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
}
