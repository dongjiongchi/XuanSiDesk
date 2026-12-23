import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit

/// Zero-copy macOS display capture using ScreenCaptureKit, supporting up to 4K @ 144Hz
/// targeting either the GPU-created Virtual Display or the main physical display.
final class ScreenCapturePipeline: NSObject, SCStreamOutput, @unchecked Sendable {
    private var stream: SCStream?
    private let sampleQueue = DispatchQueue(label: "com.xuansidesk.capture.video", qos: .userInteractive)
    private let onPixelBuffer: @Sendable (CVPixelBuffer, UInt64) -> Void

    init(onPixelBuffer: @escaping @Sendable (CVPixelBuffer, UInt64) -> Void) {
        self.onPixelBuffer = onPixelBuffer
        super.init()
    }

    func startCapturing(
        targetDisplayID: CGDirectDisplayID?,
        width: Int,
        height: Int,
        fps: Double
    ) async throws {
        stop()

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let targetDisplay: SCDisplay
        if let requestedID = targetDisplayID,
           let matched = content.displays.first(where: { $0.displayID == requestedID }) {
            targetDisplay = matched
        } else if let first = content.displays.first {
            targetDisplay = first
        } else {
            throw NSError(domain: "XuanSiDesk.Capture", code: -1, userInfo: [NSLocalizedDescriptionKey: "No display available"])
        }

        let filter = SCContentFilter(display: targetDisplay, excludingWindows: [])
        let config = SCStreamConfiguration()
        config.width = min(max(width, 640), 3840)
        config.height = min(max(height, 480), 2160)
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(Int(fps.rounded()), 30)))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.queueDepth = 3
        config.showsCursor = true

        let newStream = SCStream(filter: filter, configuration: config, delegate: nil)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await newStream.startCapture()
        self.stream = newStream
    }

    func stop() {
        let active = stream
        stream = nil
        if let active {
            Task { try? await active.stopCapture() }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen,
              sampleBuffer.isValid,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let tsUs = UInt64(max(CMTimeGetSeconds(pts), 0) * 1_000_000.0)
        onPixelBuffer(pixelBuffer, tsUs)
    }
}
