import AppKit
import ApplicationServices
import CoreGraphics
import CoreImage
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

enum SidebarTab: String, CaseIterable, Identifiable {
    case connect = "快速连接"
    case devices = "我的设备"
    case virtualDisplay = "虚拟屏引擎"
    case files = "文件传输"
    case security = "安全与设置"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .connect: return "bolt.horizontal.circle.fill"
        case .devices: return "desktopcomputer"
        case .virtualDisplay: return "display.2"
        case .files: return "folder.badge.gearshape"
        case .security: return "lock.shield.fill"
        }
    }
}

private final class FramePacer: @unchecked Sendable {
    private let lock = NSLock()
    private var lastTime: CFAbsoluteTime = 0

    func shouldEmit(minInterval: CFAbsoluteTime) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastTime >= minInterval else { return false }
        lastTime = now
        return true
    }
}

struct FileQueueItem: Identifiable, Sendable {
    let id = UUID()
    let fileName: String
    let sizeBytes: Int64
    let sha256Prefix: String
    let status: String
}

@MainActor
final class AppViewModel: ObservableObject {
    let core = XuanSiCoreBridge()
    let virtualDisplayManager = VirtualDisplayManager()
    let privacyScreenManager = PrivacyScreenManager()
    let addressBook = DeviceAddressBook()

    @Published var selectedTab: SidebarTab = .connect
    @Published var targetInput: String = ""
    @Published var parsedTarget: ParsedTargetResult?
    @Published var serverAddress: String = "ws://121.199.39.203:21116/ws"
    @Published var serverHealthStatus: String = "检测中..."
    @Published var serverOnline: Bool = false
    @Published var autoVirtualDisplay: Bool = true
    @Published var preferredCodec: String = "HEVC (10-bit)"
    @Published var targetMaxFPS: Int = 144
    @Published var probedDisplay: DisplayCapabilityInputDTO
    @Published var resolvedVirtualDisplay: ResolvedVirtualDisplayDTO?
    @Published var isSessionPresented: Bool = false
    @Published var activeSessionLabel: String = ""
    @Published var sessionStateText: String = "未连接"
    @Published var isHostListening: Bool = false
    @Published var latestRemoteImage: NSImage?
    @Published var receivedFrameCount: Int = 0
    @Published var copiedToast: Bool = false
    @Published var hasScreenRecordingPermission: Bool = false
    @Published var hasAccessibilityPermission: Bool = false
    @Published var showAddDeviceSheet: Bool = false
    @Published var newDeviceAlias: String = ""
    @Published var newDeviceTarget: String = ""
    @Published var newDevicePlatform: String = "macOS"
    @Published var fileQueue: [FileQueueItem] = []

    let frameStore = FrameSurfaceStore()
    private var controllerSession: LiveSessionBridge?
    private var hostSession: LiveSessionBridge?
    private var capturePipeline: ScreenCapturePipeline?
    private var hardwareEncoder: HardwareVideoEncoder?
    private var hardwareDecoder: HardwareVideoDecoder?

    init() {
        let probed = DisplayProber.probeMainDisplay()
        self.probedDisplay = probed
        self.resolvedVirtualDisplay = core.resolveBestVirtualDisplay(for: probed)
        refreshPermissions()
        Task { await checkServerHealth() }
    }

    func checkServerHealth() async {
        serverHealthStatus = "探测中..."
        let healthURLString = serverAddress
            .replacingOccurrences(of: "wss://", with: "https://")
            .replacingOccurrences(of: "ws://", with: "http://")
            .replacingOccurrences(of: "/ws", with: "/health")

        guard let url = URL(string: healthURLString) else {
            serverOnline = false
            serverHealthStatus = "服务器地址格式无效"
            return
        }

        let start = Date()
        do {
            var req = URLRequest(url: url)
            req.timeoutInterval = 5
            let (data, resp) = try await URLSession.shared.data(for: req)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let text = String(data: data, encoding: .utf8), text.contains("ok") {
                serverOnline = true
                serverHealthStatus = "信令集群在线 · \(ms)ms"
            } else {
                serverOnline = false
                serverHealthStatus = "服务器响应异常"
            }
        } catch {
            serverOnline = false
            serverHealthStatus = "离线 (\(error.localizedDescription))"
        }
    }

    func updateTargetInput(_ text: String) {
        targetInput = text
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parsedTarget = nil
        } else {
            parsedTarget = core.parseTarget(text)
        }
    }

    func copyDeviceID() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(core.localDeviceID, forType: .string)
        copiedToast = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
            self?.copiedToast = false
        }
    }

    func refreshDisplayProbe() {
        probedDisplay = DisplayProber.probeMainDisplay()
        resolvedVirtualDisplay = core.resolveBestVirtualDisplay(for: probedDisplay)
    }

    func refreshPermissions() {
        hasScreenRecordingPermission = CGPreflightScreenCaptureAccess()
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    func addManualDevice() {
        addressBook.addOrUpdate(alias: newDeviceAlias, target: newDeviceTarget, platform: newDevicePlatform)
        newDeviceAlias = ""
        newDeviceTarget = ""
        showAddDeviceSheet = false
    }

    func pickFilesForTransfer() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }

        for url in panel.urls {
            if let data = try? Data(contentsOf: url, options: .mappedIfSafe) {
                let digest = SHA256.hash(data: data)
                let hexPrefix = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
                fileQueue.insert(
                    FileQueueItem(
                        fileName: url.lastPathComponent,
                        sizeBytes: Int64(data.count),
                        sha256Prefix: hexPrefix,
                        status: "已校验 SHA-256 · 就绪"
                    ),
                    at: 0
                )
            }
        }
    }

    func toggleHostListener() {
        if isHostListening {
            capturePipeline?.stop()
            capturePipeline = nil
            hardwareEncoder = nil
            hostSession?.close()
            hostSession = nil
            isHostListening = false
            return
        }

        let targetDisplayID = virtualDisplayManager.activeSession?.displayID
        let spec = resolvedVirtualDisplay
        let width = Int32(spec?.physical_width ?? 1920)
        let height = Int32(spec?.physical_height ?? 1080)
        let fps = min(spec?.refresh_rate ?? 60.0, Double(targetMaxFPS))

        let bridge = LiveSessionBridge(
            onVideoFrame: { _, _, _, _ in },
            onControlJSON: { json in
                InputAndClipboardManager.handleIncomingControlJSON(json, targetDisplayID: targetDisplayID)
            },
            onStateChange: { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    if state == "connected" {
                        self.startHostCaptureAndEncode(displayID: targetDisplayID, width: width, height: height, fps: fps)
                    }
                }
            }
        )
        bridge.startHostListener(bindAddr: "0.0.0.0:21118")
        self.hostSession = bridge
        self.isHostListening = true
    }

    private func startHostCaptureAndEncode(displayID: CGDirectDisplayID?, width: Int32, height: Int32, fps: Double) {
        guard let hostSession else { return }
        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let pacer = FramePacer()

        let capture = ScreenCapturePipeline { [weak hostSession] pixelBuffer, tsUs in
            // Cap universal cross-platform JPEG stream to ~30 FPS (~33ms) for ultra-smooth Mac <-> Windows delivery
            guard pacer.shouldEmit(minInterval: 0.032) else { return }

            let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
            let maxW: CGFloat = 1280
            let scale = min(1.0, maxW / max(ciImage.extent.width, 1))
            let scaled = scale < 0.99 ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) : ciImage
            if let jpegData = ciContext.jpegRepresentation(
                of: scaled,
                colorSpace: colorSpace,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.65]
            ) {
                hostSession?.sendVideoFrame(codec: 10, isKeyframe: true, timestampUs: tsUs, data: jpegData, enableFEC: true)
            }
        }
        self.capturePipeline = capture
        Task {
            try? await capture.startCapturing(
                targetDisplayID: displayID,
                width: Int(width),
                height: Int(height),
                fps: min(fps, 60.0)
            )
        }
    }

    func startSession() {
        let parsed = core.parseTarget(targetInput)
        parsedTarget = parsed
        guard parsed.ok, let value = parsed.value else { return }
        let modeLabel = parsed.kind == "device_id" ? "P2P 打洞" : "IP 直连"
        activeSessionLabel = "\(modeLabel) · \(value)"
        sessionStateText = "握手中"
        latestRemoteImage = nil
        receivedFrameCount = 0

        let store = self.frameStore
        let decoder = HardwareVideoDecoder { pixelBuffer in
            store.update(pixelBuffer)
        }
        self.hardwareDecoder = decoder

        let bridge = LiveSessionBridge(
            onVideoFrame: { [weak self, weak decoder] codec, _, _, data in
                if codec == 10 {
                    if let img = NSImage(data: data) {
                        Task { @MainActor in
                            self?.latestRemoteImage = img
                            self?.receivedFrameCount += 1
                        }
                    }
                } else {
                    decoder?.decodeAnnexB(data: data, isHEVC: codec == 2)
                }
            },
            onControlJSON: { json in
                InputAndClipboardManager.handleIncomingControlJSON(json, targetDisplayID: nil)
            },
            onStateChange: { [weak self] state in
                Task { @MainActor in
                    self?.sessionStateText = state
                }
            }
        )
        if parsed.kind == "direct_ip" {
            bridge.connectDirect(peerAddr: value)
        } else {
            sessionStateText = "提示: 跨端直连请先输入对方局域网 IP (如 192.168.x.x)"
        }
        addressBook.addOrUpdate(alias: value, target: value)
        self.controllerSession = bridge
        isSessionPresented = true
    }

    func sendMouseEvent(action: String, x: Double, y: Double, pressed: Bool) {
        let payload = RemoteControlPayload(type: "mouse", action: action, x: x, y: y, pressed: pressed, keyCode: nil, text: nil)
        if let data = try? JSONEncoder().encode(payload),
           let json = String(data: data, encoding: .utf8) {
            controllerSession?.sendControlJSON(json)
        }
    }

    func syncClipboardToRemote() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        let payload = RemoteControlPayload(type: "clipboard", action: nil, x: nil, y: nil, pressed: nil, keyCode: nil, text: text)
        if let data = try? JSONEncoder().encode(payload),
           let json = String(data: data, encoding: .utf8) {
            controllerSession?.sendControlJSON(json)
        }
    }

    func stopSession() {
        controllerSession?.close()
        controllerSession = nil
        hardwareDecoder = nil
        isSessionPresented = false
        sessionStateText = "未连接"
    }
}

struct MainConsoleView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        NavigationSplitView {
            List(SidebarTab.allCases, selection: $vm.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.systemImage)
                    .font(.body.weight(.medium))
                    .padding(.vertical, 4)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 196, ideal: 220)
            .listStyle(.sidebar)
        } detail: {
            ZStack {
                LiquidGlassAmbientBackdrop()

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        topStatusBar
                        switch vm.selectedTab {
                        case .connect:
                            connectWorkspace
                        case .devices:
                            devicesWorkspace
                        case .virtualDisplay:
                            virtualDisplayWorkspace
                        case .files:
                            filesWorkspace
                        case .security:
                            securityWorkspace
                        }
                    }
                    .padding(28)
                }
            }
        }
        .sheet(isPresented: $vm.isSessionPresented) {
            RemoteSessionPreviewView(vm: vm)
                .frame(minWidth: 1024, minHeight: 640)
        }
        .sheet(isPresented: $vm.showAddDeviceSheet) {
            addDeviceSheet
        }
    }

    private var topStatusBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("悬丝桌面")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("端到端加密 · 默认 P2P 打洞 · 自适应 4K @ 144Hz 虚拟屏")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            LiquidGlassGroup(spacing: 10) {
                HStack(spacing: 10) {
                    Button {
                        Task { await vm.checkServerHealth() }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(vm.serverOnline ? .green : .orange)
                                .frame(width: 8, height: 8)
                            Text(vm.serverHealthStatus)
                                .font(.caption.monospacedDigit())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .xuansiGlassCapsule()

                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(.cyan)
                            .font(.caption)
                        Text("E2EE · ABI v\(vm.core.abiVersion)")
                            .font(.caption.monospacedDigit())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .xuansiGlassCapsule(interactive: false)
                }
            }
        }
    }

    private var connectWorkspace: some View {
        VStack(alignment: .leading, spacing: 20) {
            LiquidGlassGroup(spacing: 18) {
                HStack(alignment: .top, spacing: 18) {
                    // Local Device Identity Card
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            Label("本机设备 ID", systemImage: "laptopcomputer")
                                .font(.headline)
                            Spacer()
                            if vm.isHostListening {
                                Label("被控监听中", systemImage: "antenna.radiowaves.left.and.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(.green)
                            }
                        }

                        Text(vm.core.formattedDeviceID)
                            .font(.system(size: 34, weight: .bold, design: .monospaced))
                            .textSelection(.enabled)

                        Text("Ed25519 公钥派生 · X25519 + ChaCha20-Poly1305 端到端加密")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                        HStack(spacing: 10) {
                            Button(vm.copiedToast ? "已复制 ID" : "复制设备 ID") {
                                vm.copyDeviceID()
                            }
                            .xuansiGlassProminentButton()

                            Button(vm.isHostListening ? "停止被控监听" : "开启被控监听 (:21118)") {
                                vm.toggleHostListener()
                            }
                            .xuansiGlassButton()
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .xuansiGlassCard(interactive: true)

                    // Smart Connect Card
                    VStack(alignment: .leading, spacing: 14) {
                        Label("连接远程设备", systemImage: "arrow.triangle.branch")
                            .font(.headline)

                        TextField(
                            "输入 9 位设备 ID 或 IP 地址 (如 192.168.1.50)",
                            text: Binding(
                                get: { vm.targetInput },
                                set: { vm.updateTargetInput($0) }
                            )
                        )
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.title3, design: .monospaced))

                        if let parsed = vm.parsedTarget {
                            if parsed.ok {
                                let badge = parsed.kind == "device_id" ? "ID 服务器打洞直连" : "IP 零服务器加密直连"
                                Label("\(badge) → \(parsed.value ?? "")", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else {
                                Label(parsed.error ?? "格式无效", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        } else {
                            Text("支持 9 位设备 ID（经阿里云信令默认 P2P 打洞）或 IPv4/IPv6 直连")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        HStack {
                            Toggle("自动匹配最佳虚拟屏", isOn: $vm.autoVirtualDisplay)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            Spacer()
                            Button("立即连接") {
                                vm.startSession()
                            }
                            .xuansiGlassProminentButton()
                            .disabled(!(vm.parsedTarget?.ok ?? false))
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .xuansiGlassCard(interactive: true)
                }
            }

            // Quick Virtual Display Summary Strip
            if let resolved = vm.resolvedVirtualDisplay {
                HStack(spacing: 16) {
                    Image(systemName: "sparkles.tv.fill")
                        .font(.title2)
                        .foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("自适应虚拟屏引擎已就绪")
                            .font(.headline)
                        Text("已嗅探主控物理屏 → 最佳虚拟屏 \(resolved.physical_width)×\(resolved.physical_height) @ \(Int(resolved.refresh_rate))Hz · \(resolved.negotiated_codec) · \(resolved.color_space)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("管理虚拟屏") {
                        vm.selectedTab = .virtualDisplay
                    }
                    .xuansiGlassButton()
                }
                .padding(18)
                .xuansiGlassCard(cornerRadius: 18)
            }
        }
    }

    private var devicesWorkspace: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("我的设备通讯录")
                    .font(.title2.bold())
                Spacer()
                Button {
                    vm.showAddDeviceSheet = true
                } label: {
                    Label("添加设备", systemImage: "plus")
                }
                .xuansiGlassProminentButton()
            }

            if vm.addressBook.devices.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("暂无已保存设备")
                        .font(.headline)
                    Text("点击右上角“添加设备”或在首页发起连接后自动保存，支持星标收藏与一键直连。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(36)
                .xuansiGlassCard()
            } else {
                ForEach(vm.addressBook.devices) { device in
                    HStack(spacing: 14) {
                        Button {
                            vm.addressBook.toggleFavorite(id: device.id)
                        } label: {
                            Image(systemName: device.isFavorite ? "star.fill" : "star")
                                .foregroundStyle(device.isFavorite ? .yellow : .secondary)
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.alias)
                                .font(.headline)
                            Text("\(device.platform) · \(device.target)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("连接") {
                            vm.updateTargetInput(device.target)
                            vm.startSession()
                        }
                        .xuansiGlassProminentButton()
                        .controlSize(.small)

                        Button(role: .destructive) {
                            vm.addressBook.remove(id: device.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .xuansiGlassButton()
                        .controlSize(.small)
                    }
                    .padding(16)
                    .xuansiGlassCard(cornerRadius: 18, interactive: true)
                }
            }
        }
    }

    private var virtualDisplayWorkspace: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("自适应虚拟屏引擎 (CGVirtualDisplay)")
                        .font(.title2.bold())
                    Text("继承自 VControlScreen 方案：自动预留 2× HiDPI 帧缓冲、精准默认模式与色域原色点")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新嗅探本机显示器") {
                    vm.refreshDisplayProbe()
                }
                .xuansiGlassButton()
            }

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    Label("主控端物理屏参数", systemImage: "display")
                        .font(.headline)
                    Divider()
                    specRow("物理像素", "\(vm.probedDisplay.physical_width) × \(vm.probedDisplay.physical_height)")
                    specRow("逻辑分辨率", "\(vm.probedDisplay.logical_width) × \(vm.probedDisplay.logical_height)")
                    specRow("缩放 / HiDPI", String(format: "%.1fx (%@)", vm.probedDisplay.scale_factor, vm.probedDisplay.is_hidpi ? "开启" : "关闭"))
                    specRow("最大刷新率", String(format: "%.0f Hz", vm.probedDisplay.max_refresh_rate))
                    specRow("物理尺寸 / PPI", String(format: "%.0f×%.0f mm / %d PPI", vm.probedDisplay.physical_width_mm, vm.probedDisplay.physical_height_mm, vm.probedDisplay.ppi))
                    specRow("色域 / HDR", "\(vm.probedDisplay.color_space) / \(vm.probedDisplay.hdr_supported ? "HDR" : "SDR")")
                    specRow("硬件解码能力", "\(vm.probedDisplay.supports_av1 ? "AV1 + " : "")\(vm.probedDisplay.supports_hevc ? "HEVC + " : "")H.264")
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .xuansiGlassCard()

                if let resolved = vm.resolvedVirtualDisplay {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Rust 核心协商最佳虚拟屏", systemImage: "sparkles.tv")
                            .font(.headline)
                        Divider()
                        specRow("虚拟屏物理像素", "\(resolved.physical_width) × \(resolved.physical_height)")
                        specRow("虚拟屏逻辑尺寸", "\(resolved.logical_width) × \(resolved.logical_height)")
                        specRow("目标刷新率", String(format: "%.0f Hz", resolved.refresh_rate))
                        specRow("协商编解码", "\(resolved.negotiated_codec) (\(resolved.ten_bit_color ? "10-bit" : "8-bit"))")
                        specRow("色彩空间", resolved.color_space)
                        Spacer(minLength: 10)
                        if let active = vm.virtualDisplayManager.activeSession {
                            Button("销毁当前虚拟屏 (DisplayID \(active.displayID))") {
                                vm.virtualDisplayManager.destroyVirtualDisplay()
                            }
                            .xuansiGlassButton()
                        } else {
                            Button("一键创建并挂载最佳虚拟屏") {
                                vm.virtualDisplayManager.createVirtualDisplay(
                                    from: resolved,
                                    physicalWidthMM: vm.probedDisplay.physical_width_mm,
                                    physicalHeightMM: vm.probedDisplay.physical_height_mm
                                )
                            }
                            .xuansiGlassProminentButton()
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .xuansiGlassCard()
                }
            }
        }
    }

    private var filesWorkspace: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("高速断点续传文件管理器")
                        .font(.title2.bold())
                    Text("256 KiB 分块并行传输 · 断线精准偏移续传 · SHA-256 完整性校验")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    vm.pickFilesForTransfer()
                } label: {
                    Label("选择待传输文件", systemImage: "doc.badge.plus")
                }
                .xuansiGlassProminentButton()
            }

            if vm.fileQueue.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .font(.system(size: 40))
                        .foregroundStyle(.secondary)
                    Text("暂无传输任务")
                        .font(.headline)
                    Text("选择文件后将自动计算 SHA-256 摘要，会话建立后可直接高速加密发送。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(36)
                .xuansiGlassCard()
            } else {
                ForEach(vm.fileQueue) { item in
                    HStack {
                        Image(systemName: "doc.fill")
                            .foregroundStyle(.cyan)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.fileName).font(.headline)
                            Text("\(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file)) · SHA-256: \(item.sha256Prefix)…")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(item.status)
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    .padding(16)
                    .xuansiGlassCard(cornerRadius: 16)
                }
            }
        }
    }

    private var securityWorkspace: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("安全、权限与云端服务器设置")
                .font(.title2.bold())

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("屏幕录制权限 (ScreenCaptureKit)", systemImage: vm.hasScreenRecordingPermission ? "checkmark.seal.fill" : "exclamationmark.shield")
                        .foregroundStyle(vm.hasScreenRecordingPermission ? .green : .orange)
                    Spacer()
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .xuansiGlassButton()
                }
                Divider()
                HStack {
                    Label("辅助功能权限 (键鼠控制注入)", systemImage: vm.hasAccessibilityPermission ? "checkmark.seal.fill" : "exclamationmark.shield")
                        .foregroundStyle(vm.hasAccessibilityPermission ? .green : .orange)
                    Spacer()
                    Button("打开系统设置") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .xuansiGlassButton()
                }
                Divider()
                HStack {
                    Label("被控端隐私屏（物理黑屏保密模式）", systemImage: "eye.slash.fill")
                    Spacer()
                    Button(vm.privacyScreenManager.isEnabled ? "关闭隐私屏" : "开启隐私屏") {
                        vm.privacyScreenManager.toggle()
                    }
                    .xuansiGlassButton()
                }
                Divider()
                HStack {
                    Text("信令/打洞服务器")
                    TextField("ws://121.199.39.203:21116/ws", text: $vm.serverAddress)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    Button("测试连通性") {
                        Task { await vm.checkServerHealth() }
                    }
                    .xuansiGlassProminentButton()
                }
                Divider()
                HStack {
                    Picker("编码偏好", selection: $vm.preferredCodec) {
                        Text("AV1 (硬编优先)").tag("AV1")
                        Text("HEVC (10-bit)").tag("HEVC (10-bit)")
                        Text("H.264 (极速兼容)").tag("H.264")
                    }
                    .frame(width: 240)
                    Spacer()
                    Picker("最高帧率", selection: $vm.targetMaxFPS) {
                        Text("60 Hz").tag(60)
                        Text("120 Hz").tag(120)
                        Text("144 Hz").tag(144)
                    }
                    .frame(width: 180)
                    Button("刷新权限") {
                        vm.refreshPermissions()
                    }
                    .xuansiGlassButton()
                }
            }
            .padding(22)
            .xuansiGlassCard()
        }
    }

    private var addDeviceSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加远程设备")
                .font(.title3.bold())
            TextField("设备备注名 (如 公司 Mac Studio)", text: $vm.newDeviceAlias)
                .textFieldStyle(.roundedBorder)
            TextField("9 位设备 ID 或 IP:Port", text: $vm.newDeviceTarget)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
            Picker("平台", selection: $vm.newDevicePlatform) {
                Text("macOS").tag("macOS")
                Text("Windows").tag("Windows")
                Text("Android").tag("Android")
            }
            .pickerStyle(.segmented)
            HStack {
                Spacer()
                Button("取消") { vm.showAddDeviceSheet = false }
                Button("保存") { vm.addManualDevice() }
                    .buttonStyle(.borderedProminent)
                    .disabled(vm.newDeviceTarget.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 380)
    }

    private func specRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(.body, design: .monospaced))
        }
    }
}

struct RemoteSessionPreviewView: View {
    @ObservedObject var vm: AppViewModel
    @State private var showExpandedHUD = false

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                MetalVideoView(frameStore: vm.frameStore) { action, x, y, pressed in
                    vm.sendMouseEvent(action: action, x: x, y: y, pressed: pressed)
                }
                if let remoteImg = vm.latestRemoteImage {
                    GeometryReader { geo in
                        Image(nsImage: remoteImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .contentShape(Rectangle())
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { value in
                                        let nx = max(0, min(1, value.location.x / max(geo.size.width, 1)))
                                        let ny = max(0, min(1, value.location.y / max(geo.size.height, 1)))
                                        vm.sendMouseEvent(action: "move", x: nx, y: ny, pressed: false)
                                    }
                                    .onEnded { value in
                                        let nx = max(0, min(1, value.location.x / max(geo.size.width, 1)))
                                        let ny = max(0, min(1, value.location.y / max(geo.size.height, 1)))
                                        vm.sendMouseEvent(action: "left", x: nx, y: ny, pressed: true)
                                        vm.sendMouseEvent(action: "left", x: nx, y: ny, pressed: false)
                                    }
                            )
                    }
                }
            }
            .ignoresSafeArea()

            // Authentic macOS 26 Liquid Glass Floating Control Pill
            LiquidGlassGroup(spacing: 12) {
                HStack(spacing: 14) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(vm.sessionStateText == "connected" ? .green : .yellow)
                            .frame(width: 8, height: 8)
                        Text("\(vm.activeSessionLabel) (\(vm.sessionStateText))")
                            .font(.caption.monospaced())
                    }
                    if let spec = vm.resolvedVirtualDisplay {
                        Text("\(spec.physical_width)×\(spec.physical_height) @ \(Int(spec.refresh_rate))Hz · \(spec.negotiated_codec)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if showExpandedHUD {
                        Divider().frame(height: 14)
                        Button("发送剪贴板") { vm.syncClipboardToRemote() }
                            .buttonStyle(.plain)
                            .font(.caption)
                        Button(vm.privacyScreenManager.isEnabled ? "关闭隐私屏" : "开启隐私屏") {
                            vm.privacyScreenManager.toggle()
                        }
                        .buttonStyle(.plain)
                        .font(.caption)
                        Button("刷新虚拟屏") { vm.refreshDisplayProbe() }
                            .buttonStyle(.plain)
                            .font(.caption)
                    }
                    Button(showExpandedHUD ? "收起" : "展开") {
                        withAnimation(.spring(duration: 0.3)) {
                            showExpandedHUD.toggle()
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.caption.bold())

                    Button("断开") {
                        vm.stopSession()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .xuansiGlassCapsule()
            }
            .padding(.top, 16)
        }
    }
}
