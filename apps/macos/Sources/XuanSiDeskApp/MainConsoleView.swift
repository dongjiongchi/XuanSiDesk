import AppKit
import ApplicationServices
import CoreGraphics
import SwiftUI

enum SidebarTab: String, CaseIterable, Identifiable {
    case connect = "快速连接"
    case virtualDisplay = "虚拟屏引擎"
    case security = "权限与安全"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .connect: return "bolt.horizontal.circle"
        case .virtualDisplay: return "display.2"
        case .security: return "lock.shield"
        }
    }
}

@MainActor
final class AppViewModel: ObservableObject {
    let core = XuanSiCoreBridge()
    let virtualDisplayManager = VirtualDisplayManager()

    @Published var selectedTab: SidebarTab = .connect
    @Published var targetInput: String = ""
    @Published var parsedTarget: ParsedTargetResult?
    @Published var serverAddress: String = "ws://127.0.0.1:21116/ws"
    @Published var autoVirtualDisplay: Bool = true
    @Published var probedDisplay: DisplayCapabilityInputDTO
    @Published var resolvedVirtualDisplay: ResolvedVirtualDisplayDTO?
    @Published var isSessionPresented: Bool = false
    @Published var activeSessionLabel: String = ""
    @Published var copiedToast: Bool = false
    @Published var hasScreenRecordingPermission: Bool = false
    @Published var hasAccessibilityPermission: Bool = false

    init() {
        let probed = DisplayProber.probeMainDisplay()
        self.probedDisplay = probed
        self.resolvedVirtualDisplay = core.resolveBestVirtualDisplay(for: probed)
        refreshPermissions()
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

    func startSession() {
        let parsed = core.parseTarget(targetInput)
        parsedTarget = parsed
        guard parsed.ok, let value = parsed.value else { return }
        let modeLabel = parsed.kind == "device_id" ? "P2P 打洞" : "IP 直连"
        activeSessionLabel = "\(modeLabel) · \(value)"
        isSessionPresented = true
    }
}

struct MainConsoleView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        NavigationSplitView {
            List(SidebarTab.allCases, selection: $vm.selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.systemImage)
                    .tag(tab)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210)
            .listStyle(.sidebar)
        } detail: {
            ZStack {
                LinearGradient(
                    colors: [
                        Color.accentColor.opacity(0.14),
                        Color.cyan.opacity(0.06),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        switch vm.selectedTab {
                        case .connect:
                            connectWorkspace
                        case .virtualDisplay:
                            virtualDisplayWorkspace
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
                .frame(minWidth: 960, minHeight: 600)
        }
    }

    private var connectWorkspace: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("悬丝桌面")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("端到端加密 · 默认 P2P 打洞 · 最高 4K @ 144Hz")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle()
                        .fill(.green)
                        .frame(width: 8, height: 8)
                    Text("Rust 核心 ABI v\(vm.core.abiVersion) 就绪")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .xuansiGlassCapsule()
            }

            // Local Device Card + Smart Connect Card
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    Label("本机设备 ID", systemImage: "laptopcomputer")
                        .font(.headline)
                    Text(vm.core.formattedDeviceID)
                        .font(.system(size: 32, weight: .semibold, design: .monospaced))
                        .textSelection(.enabled)
                    HStack {
                        Button(vm.copiedToast ? "已复制" : "复制 ID") {
                            vm.copyDeviceID()
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Ed25519 派生 · E2EE 已启用")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .xuansiGlassCard()

                VStack(alignment: .leading, spacing: 12) {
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
                    .font(.system(.body, design: .monospaced))

                    HStack {
                        if let parsed = vm.parsedTarget {
                            if parsed.ok {
                                let badge = parsed.kind == "device_id" ? "ID 服务器打洞直连" : "IP 零服务器直连"
                                Label("\(badge): \(parsed.value ?? "")", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            } else {
                                Label(parsed.error ?? "格式无效", systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                        } else {
                            Toggle("自动匹配最佳虚拟屏", isOn: $vm.autoVirtualDisplay)
                                .font(.caption)
                        }
                        Spacer()
                        Button("立即连接") {
                            vm.startSession()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!(vm.parsedTarget?.ok ?? false))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .xuansiGlassCard()
            }
        }
    }

    private var virtualDisplayWorkspace: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("自适应虚拟屏引擎")
                        .font(.title2.bold())
                    Text("自动识别本机主控显示器参数，经由 Rust 核心协商最佳虚拟显示器（集成 VControlScreen CoreGraphics 方案）")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新嗅探显示器") {
                    vm.refreshDisplayProbe()
                }
            }

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("主控端物理屏参数", systemImage: "display")
                        .font(.headline)
                    Divider()
                    specRow("物理像素", "\(vm.probedDisplay.physical_width) × \(vm.probedDisplay.physical_height)")
                    specRow("逻辑分辨率", "\(vm.probedDisplay.logical_width) × \(vm.probedDisplay.logical_height)")
                    specRow("缩放 / HiDPI", String(format: "%.1fx (%@)", vm.probedDisplay.scale_factor, vm.probedDisplay.is_hidpi ? "开启" : "关闭"))
                    specRow("最大刷新率", String(format: "%.0f Hz", vm.probedDisplay.max_refresh_rate))
                    specRow("色域 / HDR", "\(vm.probedDisplay.color_space) / \(vm.probedDisplay.hdr_supported ? "HDR" : "SDR")")
                    specRow("硬解能力", "\(vm.probedDisplay.supports_av1 ? "AV1 + " : "")\(vm.probedDisplay.supports_hevc ? "HEVC + " : "")H.264")
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .xuansiGlassCard()

                if let resolved = vm.resolvedVirtualDisplay {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("协商最佳虚拟屏规格", systemImage: "sparkles.tv")
                            .font(.headline)
                        Divider()
                        specRow("虚拟屏物理像素", "\(resolved.physical_width) × \(resolved.physical_height)")
                        specRow("虚拟屏逻辑尺寸", "\(resolved.logical_width) × \(resolved.logical_height)")
                        specRow("目标刷新率", String(format: "%.0f Hz", resolved.refresh_rate))
                        specRow("协商编解码", "\(resolved.negotiated_codec) (\(resolved.ten_bit_color ? "10-bit" : "8-bit"))")
                        specRow("色彩空间", resolved.color_space)
                        Spacer(minLength: 8)
                        HStack {
                            if let active = vm.virtualDisplayManager.activeSession {
                                Button("销毁虚拟屏 (ID \(active.displayID))") {
                                    vm.virtualDisplayManager.destroyVirtualDisplay()
                                }
                                .buttonStyle(.bordered)
                            } else {
                                Button("本机创建测试虚拟屏") {
                                    vm.virtualDisplayManager.createVirtualDisplay(
                                        from: resolved,
                                        physicalWidthMM: vm.probedDisplay.physical_width_mm,
                                        physicalHeightMM: vm.probedDisplay.physical_height_mm
                                    )
                                }
                                .buttonStyle(.borderedProminent)
                            }
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .xuansiGlassCard()
                }
            }
        }
    }

    private var securityWorkspace: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("系统权限与服务器设置")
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
                }
                Divider()
                HStack {
                    Text("信令/打洞服务器")
                    TextField("ws://127.0.0.1:21116/ws", text: $vm.serverAddress)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                    Button("刷新权限状态") {
                        vm.refreshPermissions()
                    }
                }
            }
            .padding(20)
            .xuansiGlassCard()
        }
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
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                Image(systemName: "display")
                    .font(.system(size: 54))
                    .foregroundStyle(.white.opacity(0.35))
                Text("沉浸式远控画布 (Metal 零拷贝视口)")
                    .font(.headline)
                    .foregroundStyle(.white.opacity(0.85))
                Text(vm.activeSessionLabel)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Liquid Glass Floating Control Pill
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    Circle().fill(.green).frame(width: 8, height: 8)
                    Text(vm.activeSessionLabel)
                        .font(.caption.monospaced())
                }
                if let spec = vm.resolvedVirtualDisplay {
                    Text("\(spec.physical_width)×\(spec.physical_height) @ \(Int(spec.refresh_rate))Hz · \(spec.negotiated_codec)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if showExpandedHUD {
                    Divider().frame(height: 14)
                    Button("虚拟屏") { vm.refreshDisplayProbe() }
                        .buttonStyle(.plain)
                        .font(.caption)
                    Button("隐私屏") {}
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
                    vm.isSessionPresented = false
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .xuansiGlassCapsule()
            .padding(.top, 16)
        }
    }
}
