# 悬丝桌面 Windows 客户端 (C# · WinUI 3 · Fluent Design 2)

- **目标系统**：Windows 11 / Windows 10 (1809+), .NET 9 + Windows App SDK
- **核心模块**：
  - `XuanSiDesk.App/`：WinUI 3 + Mica Alt / Acrylic 现代原生界面
  - `XuanSiDesk.Media/`：DXGI Desktop Duplication + NVENC / AMF / QSV 硬件编解码 + D3D11/12 渲染
  - `XuanSiDesk.Driver/`：Windows UMDF 2 **IddCx** 虚拟显示器驱动
  - `XuanSiDesk.CoreBridge/`：`xuansi-core` Rust 核心引擎 P/Invoke / UniFFI 绑定

将在 **Milestone 3** 中推进开发与 Windows CI 构建验证。
