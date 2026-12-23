import CoreGraphics
import DisplayBridge
import Foundation

struct VirtualDisplaySessionHandle {
    let displayID: CGDirectDisplayID
    let display: CGVirtualDisplay
    let spec: ResolvedVirtualDisplayDTO
}

/// Manages macOS host-side GPU-driven virtual displays, directly evolving VControlScreen's
/// production-proven CGVirtualDisplay lifecycle (2x HiDPI backing, default mode ordering, retry).
@MainActor
final class VirtualDisplayManager: ObservableObject {
    @Published private(set) var activeSession: VirtualDisplaySessionHandle?
    @Published private(set) var lastErrorMessage: String?

    func createVirtualDisplay(
        from spec: ResolvedVirtualDisplayDTO,
        physicalWidthMM: Double = 597.0,
        physicalHeightMM: Double = 336.0
    ) {
        destroyVirtualDisplay()
        lastErrorMessage = nil

        let (whitePoint, red, green, blue) = colorPrimaries(for: spec.color_space)

        for _ in 1...3 {
            let descriptor = CGVirtualDisplayDescriptor()
            descriptor.queue = DispatchQueue.global(qos: .userInteractive)
            descriptor.name = "XuanSi Virtual Display"
            descriptor.serialNum = UInt32.random(in: 1000...999_999)
            descriptor.vendorID = 0xF0F0
            descriptor.productID = UInt32((spec.logical_width & 0xFFFF) ^ (spec.logical_height << 1))
            // Reserve 2x backing pixels when HiDPI is enabled so CoreDisplay never drops HiDPI modes.
            descriptor.maxPixelsWide = spec.hi_dpi ? spec.logical_width * 2 : spec.physical_width
            descriptor.maxPixelsHigh = spec.hi_dpi ? spec.logical_height * 2 : spec.physical_height
            descriptor.whitePoint = whitePoint
            descriptor.redPrimary = red
            descriptor.greenPrimary = green
            descriptor.bluePrimary = blue
            descriptor.sizeInMillimeters = CGSize(
                width: max(physicalWidthMM, 120),
                height: max(physicalHeightMM, 80)
            )

            let vDisplay = CGVirtualDisplay(descriptor: descriptor)
            let settings = CGVirtualDisplaySettings()
            settings.hiDPI = spec.hi_dpi ? 1 : 0

            // Keep the target optimal mode first so CoreDisplay boots directly into it.
            var modes: [CGVirtualDisplayMode] = [
                CGVirtualDisplayMode(
                    width: spec.logical_width,
                    height: spec.logical_height,
                    refreshRate: spec.refresh_rate
                )
            ]
            if spec.refresh_rate > 60 {
                modes.append(
                    CGVirtualDisplayMode(
                        width: spec.logical_width,
                        height: spec.logical_height,
                        refreshRate: 60.0
                    )
                )
            }
            settings.modes = modes

            if vDisplay.apply(settings) {
                activeSession = VirtualDisplaySessionHandle(
                    displayID: vDisplay.displayID,
                    display: vDisplay,
                    spec: spec
                )
                return
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }

        lastErrorMessage = "无法创建虚拟显示器，请确认当前系统图形环境支持 CGVirtualDisplay。"
    }

    func destroyVirtualDisplay() {
        activeSession = nil
    }

    private func colorPrimaries(for name: String) -> (CGPoint, CGPoint, CGPoint, CGPoint) {
        switch name.lowercased() {
        case "displayp3":
            return (
                CGPoint(x: 0.3127, y: 0.3290),
                CGPoint(x: 0.680, y: 0.320),
                CGPoint(x: 0.265, y: 0.690),
                CGPoint(x: 0.150, y: 0.060)
            )
        case "rec2020":
            return (
                CGPoint(x: 0.3127, y: 0.3290),
                CGPoint(x: 0.708, y: 0.292),
                CGPoint(x: 0.170, y: 0.797),
                CGPoint(x: 0.131, y: 0.046)
            )
        default:
            return (
                CGPoint(x: 0.3127, y: 0.3290),
                CGPoint(x: 0.640, y: 0.330),
                CGPoint(x: 0.300, y: 0.600),
                CGPoint(x: 0.150, y: 0.060)
            )
        }
    }
}
