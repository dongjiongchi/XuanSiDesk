import CoreVideo
import Metal
import MetalKit
import SwiftUI

/// Thread-safe holder for the latest decoded IOSurface-backed CVPixelBuffer.
final class FrameSurfaceStore: @unchecked Sendable {
    private let lock = NSLock()
    private var latestBuffer: CVPixelBuffer?

    func update(_ buffer: CVPixelBuffer) {
        lock.lock()
        latestBuffer = buffer
        lock.unlock()
    }

    func snapshot() -> CVPixelBuffer? {
        lock.lock()
        let copy = latestBuffer
        lock.unlock()
        return copy
    }
}

/// Zero-copy Metal renderer using CVMetalTextureCache, supporting up to 144Hz display output.
@MainActor
final class MetalVideoRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var textureCache: CVMetalTextureCache?
    private let frameStore: FrameSurfaceStore

    init?(frameStore: FrameSurfaceStore) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            return nil
        }
        self.device = device
        self.commandQueue = queue
        self.frameStore = frameStore
        super.init()
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            return
        }

        if let pixelBuffer = frameStore.snapshot(),
           let cache = textureCache {
            let width = CVPixelBufferGetWidth(pixelBuffer)
            let height = CVPixelBufferGetHeight(pixelBuffer)
            var cvTex: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault,
                cache,
                pixelBuffer,
                nil,
                .bgra8Unorm,
                width,
                height,
                0,
                &cvTex
            )
            if status == kCVReturnSuccess,
               let cvTex,
               let srcTexture = CVMetalTextureGetTexture(cvTex) {
                let dstTexture = drawable.texture
                let blitWidth = min(srcTexture.width, dstTexture.width)
                let blitHeight = min(srcTexture.height, dstTexture.height)
                if let blit = commandBuffer.makeBlitCommandEncoder() {
                    blit.copy(
                        from: srcTexture,
                        sourceSlice: 0,
                        sourceLevel: 0,
                        sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                        sourceSize: MTLSize(width: blitWidth, height: blitHeight, depth: 1),
                        to: dstTexture,
                        destinationSlice: 0,
                        destinationLevel: 0,
                        destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                    )
                    blit.endEncoding()
                }
            }
        }

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

struct MetalVideoView: NSViewRepresentable {
    let frameStore: FrameSurfaceStore
    let onMouseEvent: (String, Double, Double, Bool) -> Void

    func makeCoordinator() -> MetalVideoRenderer? {
        MetalVideoRenderer(frameStore: frameStore)
    }

    func makeNSView(context: Context) -> InteractiveMTKView {
        let view = InteractiveMTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.framebufferOnly = false
        view.preferredFramesPerSecond = 144
        view.clearColor = MTLClearColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 1.0)
        view.delegate = context.coordinator
        view.onMouseEvent = onMouseEvent
        return view
    }

    func updateNSView(_ nsView: InteractiveMTKView, context: Context) {
        nsView.onMouseEvent = onMouseEvent
    }
}

final class InteractiveMTKView: MTKView {
    var onMouseEvent: ((String, Double, Double, Bool) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    private func normalizedPoint(for event: NSEvent) -> (Double, Double) {
        let loc = convert(event.locationInWindow, from: nil)
        let nx = max(0, min(1, Double(loc.x / max(bounds.width, 1))))
        // Flip Y for top-left desktop coordinate space
        let ny = max(0, min(1, 1.0 - Double(loc.y / max(bounds.height, 1))))
        return (nx, ny)
    }

    override func mouseMoved(with event: NSEvent) {
        let (x, y) = normalizedPoint(for: event)
        onMouseEvent?("move", x, y, false)
    }

    override func mouseDown(with event: NSEvent) {
        let (x, y) = normalizedPoint(for: event)
        onMouseEvent?("left", x, y, true)
    }

    override func mouseUp(with event: NSEvent) {
        let (x, y) = normalizedPoint(for: event)
        onMouseEvent?("left", x, y, false)
    }

    override func rightMouseDown(with event: NSEvent) {
        let (x, y) = normalizedPoint(for: event)
        onMouseEvent?("right", x, y, true)
    }

    override func rightMouseUp(with event: NSEvent) {
        let (x, y) = normalizedPoint(for: event)
        onMouseEvent?("right", x, y, false)
    }
}
