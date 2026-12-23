import SwiftUI

@main
struct XuanSiDeskApp: App {
    @StateObject private var viewModel = AppViewModel()

    var body: some Scene {
        WindowGroup("悬丝桌面") {
            MainConsoleView(vm: viewModel)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1120, height: 720)
        .windowToolbarStyle(.unified)

        MenuBarExtra("悬丝桌面", systemImage: "display.2") {
            VStack(alignment: .leading, spacing: 8) {
                Text("本机 ID: \(viewModel.core.formattedDeviceID)")
                    .font(.system(.body, design: .monospaced))
                Text(viewModel.serverHealthStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("复制设备 ID") {
                    viewModel.copyDeviceID()
                }
                Divider()
                if let active = viewModel.virtualDisplayManager.activeSession {
                    Text("活跃虚拟屏 ID: \(active.displayID)")
                        .font(.caption)
                    Button("销毁虚拟屏") {
                        viewModel.virtualDisplayManager.destroyVirtualDisplay()
                    }
                } else {
                    Text("当前无活跃虚拟屏")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                Button("退出悬丝桌面") {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding(8)
        }
    }
}
