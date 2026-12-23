import CXuanSiCore
import Foundation

/// Safe Swift wrapper around Rust `xuansi-core` live E2EE session handle.
final class LiveSessionBridge: @unchecked Sendable {
    private var handle: OpaquePointer?
    private let onVideoFrame: @Sendable (UInt8, Bool, UInt64, Data) -> Void
    private let onControlJSON: @Sendable (String) -> Void
    private let onStateChange: @Sendable (String) -> Void

    init(
        onVideoFrame: @escaping @Sendable (UInt8, Bool, UInt64, Data) -> Void,
        onControlJSON: @escaping @Sendable (String) -> Void,
        onStateChange: @escaping @Sendable (String) -> Void
    ) {
        self.onVideoFrame = onVideoFrame
        self.onControlJSON = onControlJSON
        self.onStateChange = onStateChange
    }

    deinit {
        close()
    }

    func startHostListener(bindAddr: String = "0.0.0.0:21118") {
        close()
        let userData = Unmanaged.passUnretained(self).toOpaque()
        handle = bindAddr.withCString { cAddr in
            xuansi_host_listen_direct(
                cAddr,
                userData,
                LiveSessionBridge.videoCallback,
                LiveSessionBridge.controlCallback,
                LiveSessionBridge.stateCallback
            )
        }
    }

    func connectDirect(peerAddr: String) {
        close()
        let userData = Unmanaged.passUnretained(self).toOpaque()
        handle = peerAddr.withCString { cAddr in
            xuansi_controller_connect_direct(
                cAddr,
                userData,
                LiveSessionBridge.videoCallback,
                LiveSessionBridge.controlCallback,
                LiveSessionBridge.stateCallback
            )
        }
    }

    func sendVideoFrame(codec: UInt8, isKeyframe: Bool, timestampUs: UInt64, data: Data, enableFEC: Bool = true) {
        guard let handle else { return }
        data.withUnsafeBytes { raw in
            guard let ptr = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            _ = xuansi_session_send_video_frame(handle, codec, isKeyframe, timestampUs, ptr, data.count, enableFEC)
        }
    }

    func sendControlJSON(_ json: String) {
        guard let handle else { return }
        json.withCString { cStr in
            _ = xuansi_session_send_control_json(handle, cStr)
        }
    }

    func close() {
        if let h = handle {
            xuansi_session_close(h)
            handle = nil
        }
    }

    private static let videoCallback: XuanSiVideoFrameCallback = { userData, codec, isKeyframe, tsUs, dataPtr, len in
        guard let userData, let dataPtr, len > 0 else { return }
        let bridge = Unmanaged<LiveSessionBridge>.fromOpaque(userData).takeUnretainedValue()
        let data = Data(bytes: dataPtr, count: len)
        bridge.onVideoFrame(codec, isKeyframe, tsUs, data)
    }

    private static let controlCallback: XuanSiControlJsonCallback = { userData, cJson in
        guard let userData, let cJson else { return }
        let bridge = Unmanaged<LiveSessionBridge>.fromOpaque(userData).takeUnretainedValue()
        bridge.onControlJSON(String(cString: cJson))
    }

    private static let stateCallback: XuanSiStateCallback = { userData, cState in
        guard let userData, let cState else { return }
        let bridge = Unmanaged<LiveSessionBridge>.fromOpaque(userData).takeUnretainedValue()
        bridge.onStateChange(String(cString: cState))
    }
}
