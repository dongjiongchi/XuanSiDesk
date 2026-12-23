# 悬丝桌面 (XuanSiDesk)

超低延迟、端到端加密、原生自适应虚拟屏驱动的跨平台远程桌面控制软件。

- **核心特性**：IP 直连 & 服务器 ID 连接、默认 P2P 打洞直连 + 零信任加密中继兜底、最高 **4K @ 144Hz** 硬件零拷贝串流、主控端显示器参数自动识别并由被控端显卡驱动最佳虚拟显示器。
- **技术栈**：
  - **共享核心引擎 (`rust/crates/xuansi-core`)**：Rust + QUIC + Noise E2EE + FEC + UniFFI
  - **后端服务 (`rust/crates/xuansi-server`)**：Rust (Tokio + Axum + STUN/Hole-Punching + Relay)
  - **macOS 客户端 (`apps/macos`)**：SwiftUI (macOS 26 Liquid Glass) + `CGVirtualDisplay` + ScreenCaptureKit + VideoToolbox + Metal
  - **Windows 客户端 (`apps/windows`)**：C# WinUI 3 (Fluent Design 2) + IddCx + DXGI DD + NVENC/AMF/QSV
  - **Android 客户端 (`apps/android`)**：Kotlin + Jetpack Compose (Material 3 Expressive) + MediaCodec

## 工程文档

- [产品需求规格说明书 (PRD)](docs/01-PRD.md)
- [系统架构与协议设计](docs/02-ARCHITECTURE.md)
- [跨端 UI/UX 设计规范](docs/03-UI-UX-SPEC.md)
- [研发路线图与质量体系](docs/04-ROADMAP-AND-SDLC.md)

## 快速验证 (Rust Workspace)

```zsh
cd rust
cargo test --workspace
cargo run -p xuansi-server
```
