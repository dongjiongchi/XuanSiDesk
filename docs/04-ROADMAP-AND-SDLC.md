# 悬丝桌面 (XuanSiDesk) 研发路线图与工程质量体系

- **版本**：v1.0.0-draft
- **开发模式**：敏捷分里程碑迭代（Milestone-Driven Agile SDLC）

---

## 1. 分阶段里程碑计划 (Roadmap)

### Milestone 0：工程基建与开发环境就绪（当前下一阶段）
- 初始化 Git 仓库与 Monorepo 目录骨架（`proto/`, `rust/`, `apps/macos`, `apps/windows`, `apps/android`, `scripts/`）。
- 定义核心 Protobuf 协议（`signaling.proto`, `control.proto`, `display.proto`, `media.proto`, `file.proto`）。
- 搭建 Rust Workspace（`xuansi-proto`, `xuansi-crypto`, `xuansi-net`, `xuansi-core`, `xuansi-server`）及自动化 CI 脚手架。
- 准备本地编译环境（安装 Rustup/Cargo；Windows 端编译验证需 .NET 9 SDK + Windows App SDK；Android 端需 Android SDK + NDK + Gradle）。

### Milestone 1：核心链路 MVP（Rust 后端 + 共享引擎 + macOS 端到端闭环）
- **`xuansi-server`**：实现设备 ID 注册、在线路由、内置 STUN、双向 UDP 打洞协调与加密中继兜底。
- **`xuansi-core`**：实现 IP 直连 + ID P2P 打洞状态机、QUIC 多通道传输、Noise_IK 端到端加密与 UniFFI Swift 绑定。
- **`apps/macos` (SwiftUI Liquid Glass)**：
  - 完成主控制台、统一连接输入框、菜单栏常驻与权限引导页；
  - 打通 `ScreenCaptureKit` + `VideoToolbox` (HEVC/H.264) + `Metal` 零拷贝串流；
  - 打通键鼠输入透传与双向文本剪贴板同步。
- **验收标准**：两台 Mac（或本机回环）可通过 IP 直连和自建 Rust 服务器 ID 打洞成功建立加密远控会话。

### Milestone 2：自适应虚拟屏引擎与 4K @ 144Hz 性能冲刺
- **macOS 虚拟屏引擎**：移植并升级 `VControlScreen` 的 `DisplayBridge` + `VirtualDisplayService`，接入主控端 `DisplayCapabilityProfile` 自动嗅探与最佳匹配算法，实现会话启动自动创建、结束自动销毁。
- **高刷与弱网优化**：开启 QUIC Datagram 视频分片 + 自适应 Reed-Solomon FEC + 动态码率控制器（ABR），在局域网压测 **4K @ 144Hz** 零拷贝管线，在模拟 5% 丢包 / 80ms RTT 弱网下验证流畅度。
- **验收标准**：主控端连接无头 Mac 时，自动创建与主控端参数一致的 HiDPI / 高刷虚拟屏；局域网延迟 ≤ 16ms。

### Milestone 3：Windows (C# WinUI 3) 与 Android (Kotlin Compose) 客户端
- **Windows 客户端 (`apps/windows`)**：
  - 通过 UniFFI C# 绑定接入 `xuansi-core`；
  - 实现 WinUI 3 Fluent Design 2 界面；
  - 实现 DXGI Desktop Duplication + NVENC/AMF/QSV 硬编 + D3D11 硬解渲染；
  - 集成 Windows **IddCx** 虚拟显示器驱动，支持跨平台（macOS ↔ Windows）双向自适应虚拟屏。
- **Android 客户端 (`apps/android`)**：
  - 通过 UniFFI Kotlin / JNI 接入 `xuansi-core`；
  - 实现 Jetpack Compose Material 3 Expressive 界面、虚拟触控板/直触双模式、悬浮快捷键盘栏；
  - 实现 `MediaCodec` 低延迟硬解 + `SurfaceView` 高刷渲染。

### Milestone 4：商业级全功能完善与安全加固
- 独立双栏高速文件管理器（拖拽、分块并发、断点续传、SHA-256 校验）。
- 低延迟 Opus 双向音频同步（系统音频捕获 + 麦克风透传）。
- 多显示器切换与主控多屏独立虚拟屏映射。
- 隐私屏（黑屏模式）、远程锁屏/重启/WOL 唤醒、无人值守密码与设备通讯录同步。
- 会话内文字聊天、屏幕画笔标注、本地截图与 MP4 录屏。

### Milestone 5：全链路测试、压测与发布打包
- 跨平台互操作矩阵测试（macOS ↔ macOS、macOS ↔ Windows、Windows ↔ Windows、Android → macOS/Windows）。
- 安全审计（加密握手验证、防重放测试、中继零信任抓包验证）。
- 发布产物构建：macOS 签名公证 `.dmg`/`.pkg`、Windows MSIX/安装包（含驱动签名）、Android `.apk`/`.aab`、Rust 后端 Docker 镜像。

---

## 2. 本机开发环境检测与准备清单

经检测，当前开发机（macOS）环境状态如下：

| 工具链 | 当前状态 | 用途 | 下一步建议 |
| :--- | :---: | :--- | :--- |
| **Xcode / Swift (`macosx26.2` SDK)** | ✅ 已安装 | macOS SwiftUI (Liquid Glass) 与 `DisplayBridge` 编译 | 可直接投入开发 |
| **Java (`sdkman`)** | ✅ 已安装 | Android Gradle 构建基础 | 需配合 Android SDK / NDK |
| **Rust (`rustc` / `cargo`)** | ❌ 未安装 | `xuansi-server` 与 `xuansi-core` 编译 | M0 阶段通过 `rustup` 一键安装 |
| **`.NET 9 SDK` / Windows 环境** | ❌ 未安装 | Windows C# WinUI 3 代码可在 Mac 编写，最终原生编译与 IddCx 驱动构建需在 Windows 11 环境/CI 完成 | 通过 GitHub Actions Windows Runner 或本机 Windows 虚拟机联调 |
| **Android SDK / NDK / Gradle** | ❌ 未安装 | Android 原生构建与 Rust `aarch64-linux-android` 交叉编译 | M3 阶段安装配置 |

---

## 3. 软件工程质量保障体系

1. **代码规范与静态检查**：
   - Rust：`cargo fmt`, `cargo clippy -D warnings`, `cargo test`
   - Swift：SwiftLint / Xcode Strict Concurrency Checking (`Swift 6` 并发安全)
   - C#：`.editorconfig`, nullable reference types enabled, `dotnet format`
   - Kotlin：`ktlint` / `detekt`
2. **分层测试策略**：
   - **单元测试**：加密握手、协议编解码、虚拟屏模式匹配算法、FEC 编解码、ICE 候选优先级排序。
   - **集成测试**：使用本地回环与模拟 NAT（Full Cone / Restricted / Symmetric）自动化验证打洞成功率与 Relay 降级切换。
   - **性能基准 (Benchmarks)**：端到端帧延迟直方图（P50 / P95 / P99）、4K@144Hz 编码耗时与丢帧率监控。
3. **版本控制与提交规范**：采用 Conventional Commits (`feat:`, `fix:`, `arch:`, `perf:`, `docs:`) 与分支保护策略。
