import AppKit
import CoreGraphics
import Foundation
import VideoToolbox

/// Probes the local controller Mac's active physical monitor parameters so the host GPU can
/// automatically generate a 1:1 best-fit virtual display.
enum DisplayProber {
    @MainActor
    static func probeMainDisplay() -> DisplayCapabilityInputDTO {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let displayID: CGDirectDisplayID = {
            if let num = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                return num.uint32Value
            }
            return CGMainDisplayID()
        }()

        let mode = CGDisplayCopyDisplayMode(displayID)
        let scaleFactor = Float(screen?.backingScaleFactor ?? 2.0)
        let logicalWidth = UInt32(mode?.width ?? Int(screen?.frame.width ?? 1920))
        let logicalHeight = UInt32(mode?.height ?? Int(screen?.frame.height ?? 1080))
        let physicalWidth = UInt32(mode?.pixelWidth ?? Int(Float(logicalWidth) * scaleFactor))
        let physicalHeight = UInt32(mode?.pixelHeight ?? Int(Float(logicalHeight) * scaleFactor))

        let rawRefresh = mode?.refreshRate ?? 0
        let maxRefresh = rawRefresh > 1 ? rawRefresh : Double(screen?.maximumFramesPerSecond ?? 60)

        let physSizeMM = CGDisplayScreenSize(displayID)
        let widthMM = physSizeMM.width > 10 ? Double(physSizeMM.width) : 344.0
        let heightMM = physSizeMM.height > 10 ? Double(physSizeMM.height) : 222.0
        let ppi = UInt32((Double(physicalWidth) / (widthMM / 25.4)).rounded())

        let colorSpaceName: String = {
            if let cs = screen?.colorSpace, cs == .displayP3 || cs.localizedName?.localizedCaseInsensitiveContains("P3") == true {
                return "displayP3"
            }
            return "sRGB"
        }()

        let hdrSupported = (screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0) > 1.0
        let supportsHEVC = VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)
        let supportsAV1 = VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)

        return DisplayCapabilityInputDTO(
            physical_width: physicalWidth,
            physical_height: physicalHeight,
            logical_width: logicalWidth,
            logical_height: logicalHeight,
            scale_factor: scaleFactor,
            max_refresh_rate: min(maxRefresh, 144.0),
            ppi: max(ppi, 72),
            physical_width_mm: widthMM,
            physical_height_mm: heightMM,
            color_space: colorSpaceName,
            hdr_supported: hdrSupported,
            is_hidpi: scaleFactor >= 1.5,
            supports_av1: supportsAV1,
            supports_hevc: supportsHEVC
        )
    }
}
