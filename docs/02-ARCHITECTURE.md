# 悬丝桌面 (XuanSiDesk) 系统架构与协议设计文档

- **版本**：v1.0.0-draft
- **核心技术栈**：Rust (`xuansi-server` + `xuansi-core`) + SwiftUI (macOS 26) + C# WinUI 3 (Windows) + Kotlin Jetpack Compose (Android)

---

## 1. 总体系统架构

悬丝桌面采用 **「统一 Rust 核心引擎 + 全原生平台壳 + 分布式 Rust 信令/打洞后端」** 的分层架构：

- **公共核心层 (`xuansi-core`, Rust)**：封装网络传输（QUIC / UDP 打洞 / Relay）、端到端加密（Noise_IK + TLS 1.3）、拥塞控制与 FEC、二进制协议编解码、文件传输状态机、剪贴板/输入协议。通过 **UniFFI**（及必要的高频零拷贝 C-ABI 指针通道）向 Swift / C# / Kotlin 暴露统一接口。
- **原生平台层 (Platform Shell)**：各端采用最新原生 UI 框架与系统底层图形/采集/虚拟屏 API，保证零拷贝媒体管线与最佳交互体验。
- **Rust 后端服务 (`xuansi-server`)**：轻量、高并发、内存安全，支持单机私有化部署与多区域集群扩展。

```mermaid
flowchart TB
    subgraph Controller["主控端 (macOS / Windows / Android)"]
        C_UI["原生 UI 层<br/>SwiftUI Liquid Glass / WinUI 3 / Compose M3"]
        C_Media["原生硬解与渲染<br/>VideoToolbox+Metal / D3D11+DXVA / MediaCodec+Vulkan"]
        C_Disp["本机显示器参数嗅探<br/>分辨率 / HiDPI / 刷新率 / 色域 / PPI"]
        C_Core["xuansi-core (Rust 共享引擎)<br/>P2P ICE / QUIC / E2EE / FEC / ABR"]
    end

    subgraph Backend["Rust 后端集群 (xuansi-server)"]
        S_Sig["信令与设备注册服务<br/>Axum + WebSocket/QUIC"]
        S_Stun["STUN / 打洞协调器<br/>UDP Hole Punching"]
        S_Relay["零信任加密中继<br/>Relay Fallback"]
        S_DB[("PostgreSQL / SQLite + Redis")]
    end

    subgraph Host["被控端 (macOS / Windows)"]
        H_UI["原生托盘 / 主界面<br/>SwiftUI / WinUI 3"]
        H_VDisp["显卡虚拟屏引擎<br/>macOS CGVirtualDisplay / Windows IddCx"]
        H_Cap["零拷贝采集与硬编<br/>ScreenCaptureKit+VT / DXGI DD+NVENC/AMF/QSV"]
        H_Core["xuansi-core (Rust 共享引擎)<br/>P2P ICE / QUIC / E2EE / FEC / ABR"]
    end

    C_UI <--> C_Core
    C_Disp --> C_Core
    C_Media <--> C_Core

    H_UI <--> H_Core
    H_VDisp --> H_Cap
    H_Cap <--> H_Core

    C_Core -. "1. 信令注册与候选地址交换" .-> S_Sig
    H_Core -. "1. 信令注册与候选地址交换" .-> S_Sig
    S_Sig <--> S_DB
    C_Core -. "2. 公网映射探测" .-> S_Stun
    H_Core -. "2. 公网映射探测" .-> S_Stun

    C_Core <== "3A. 默认: P2P QUIC/UDP 加密直连 (或 IP 直连)" ==> H_Core
    C_Core <-. "3B. 兜底: 端到端加密中继转发" .-> S_Relay
    S_Relay <-. "3B. 密文透传" .-> H_Core
```

---

## 2. Monorepo 代码仓库结构规划

```text
XuanSiDesk/
├── docs/                          # 软件工程文档 (PRD / 架构 / UI规范 / 路线图)
├── proto/                         # Protobuf 协议定义 (信令、控制、虚拟屏、文件传输)
├── rust/                          # Rust Workspace
│   ├── Cargo.toml
│   ├── crates/
│   │   ├── xuansi-proto/          # 生成的协议模型与零拷贝帧头定义
│   │   ├── xuansi-crypto/         # Noise_IK / X25519 / ChaCha20-Poly1305 / 身份证书
│   │   ├── xuansi-net/            # STUN / ICE 打洞引擎 / QUIC (quinn) / FEC / ABR
│   │   ├── xuansi-core/           # 跨端统一会话引擎与 UniFFI / C-ABI 导出层
│   │   └── xuansi-server/         # Rust 后端服务 (信令、ID 分配、打洞协调、Relay)
├── apps/
│   ├── macos/                     # SwiftUI (macOS 26 Liquid Glass) + DisplayBridge (Obj-C)
│   │   ├── XuanSiDesk.xcodeproj
│   │   └── Sources/
│   │       ├── App/               # 应用入口、菜单栏常驻、权限管理
│   │       ├── UI/                # Liquid Glass 视图与组件库
│   │       ├── VirtualDisplay/    # 演进自 VControlScreen 的 CGVirtualDisplay 引擎
│   │       ├── Media/             # ScreenCaptureKit + VideoToolbox + Metal 渲染器
│   │       ├── Input/             # CGEvent 键鼠注入与采集
│   │       └── Bridge/            # xuansi-core UniFFI/C-ABI 桥接
│   ├── windows/                   # C# WinUI 3 (.NET 9 / Fluent Design 2)
│   │   ├── XuanSiDesk.sln
│   │   ├── XuanSiDesk.App/        # WinUI 3 界面与交互
│   │   ├── XuanSiDesk.Media/      # DXGI Desktop Duplication + MediaFoundation/NVENC/D3D11
│   │   ├── XuanSiDesk.Driver/     # Windows IddCx 虚拟显示器驱动 (C++ UMDF 2)
│   │   └── XuanSiDesk.CoreBridge/ # P/Invoke + UniFFI C# 绑定
│   └── android/                   # 原生 Android (Kotlin + Jetpack Compose + M3 Expressive)
│       ├── settings.gradle.kts
│       └── app/src/main/
│           ├── ui/                # Compose Material 3 界面与触控手势层
│           ├── media/             # MediaCodec 低延迟硬解 + Surface/Vulkan 渲染
│           └── bridge/            # UniFFI Kotlin / JNI 桥接
└── scripts/                       # 跨平台 FFI 构建、打包签名与压测脚本
```

---

## 3. 网络传输与 P2P 打洞架构

为实现「**IP 直连 + ID 服务器连接 + 默认 P2P 打洞直连 + 当前网络效率最大化**」，网络层设计如下：

### 3.1 连接建立状态机

```mermaid
sequenceDiagram
    participant C as 主控端 (Controller)
    participant S as Rust 信令/STUN 服务
    participant H as 被控端 (Host)

    alt 模式 A: IP 直连
        C->>H: QUIC + Noise_IK 握手 (直连目标 IP:Port)
        H-->>C: 身份校验 & 会话建立
    else 模式 B: 服务器 ID 连接 (默认 P2P 打洞)
        H->>S: 长连接注册 DeviceID + 本地/公网候选地址
        C->>S: 请求连接 TargetDeviceID + 候选地址 (Host/Srflx)
        S-->>H: 转发连接请求 + 主控端候选地址
        S-->>C: 返回被控端候选地址 + 同步打洞时间戳
        par 双向同时 UDP 打洞 (Hole Punching)
            C->>H: STUN Binding / QUIC Initial 探测包
            H->>C: STUN Binding / QUIC Initial 探测包
        end
        alt P2P 打洞成功 (优先级最高)
            C<==>H: 建立端到端加密 QUIC P2P 直连通道
        else 对称 NAT/防火墙阻断 (自动无缝兜底)
            C->>S: 请求分配 Relay 会话令牌
            C<==>S: 经 Relay 转发端到端加密 QUIC 隧道
            S<==>H: 经 Relay 转发端到端加密 QUIC 隧道
            Note over C,H: 后台周期性尝试 P2P 重探测，成功后无感切换回直连
        end
    end
```

### 3.2 传输效率最大化设计（多通道复用）

在单一加密 QUIC 连接（基于 Rust `quinn`）之上，按业务实时性划分 4 类独立传输通道，彻底消除队头阻塞（Head-of-Line Blocking）：

| 通道类型 | QUIC 载体 | 可靠性策略 | 承载数据 | 优化机制 |
| :--- | :--- | :--- | :--- | :--- |
| **控制与输入通道** | 可靠双向流 (High Priority) | 严格有序可靠 | 键鼠事件、心跳、虚拟屏协商、权限指令 | 禁用 Nagle、鼠标移动高频合并采样、独立拥塞优先权 |
| **实时视频通道** | **QUIC Datagram (RFC 9221)** | 不可靠、低延迟 | 视频编码分片 (NALU / OBU) | **Reed-Solomon 自适应 FEC**（根据实时丢包率动态调整冗余度 0%~30%）；丢包超过阈值即时触发 PLI/RPSI 或局部帧内刷新，绝不卡死等重传 |
| **实时音频通道** | **QUIC Datagram (RFC 9221)** | 不可靠、超低延迟 | Opus 10ms/20ms 音频帧 | 开启 Opus 内置 In-Band FEC 与 DTX 静音抑制 |
| **文件与剪贴板通道** | 可靠双向流 (Low Priority) | 严格可靠、限流让路 | 剪贴板数据、大文件分块传输 | 基于 BBRv2 / 带宽预测自动为音视频流让出带宽，避免传文件导致画面卡顿 |

---

## 4. 端到端加密与安全体系

1. **设备身份体系**：每台设备首次安装时在本地生成 **Ed25519 签名密钥对** 与 **X25519 静态密钥对**，公钥哈希派生唯一 9 位数字设备 ID（防伪造）。
2. **会话握手协议**：采用 **Noise Protocol (`Noise_IK` / `Noise_XX`)** 或基于双向验证的 **TLS 1.3 + E2EE 密钥派生**，提供前向保密（PFS, Perfect Forward Secrecy）。
3. **数据加密算法**：
   - 支持硬件 AES-NI / ARMv8 Crypto 的设备优先使用 **AES-256-GCM**；
   - 无硬件加速的移动端/旧设备使用 **ChaCha20-Poly1305**；
   - 每个数据包携带单调递增 Nonce，防御重放攻击。
4. **零信任中继原则**：即使流量经过 Rust Relay 节点，中继服务器仅能看到加密后的外层路由头（SessionID），无法解密任何画面、按键、剪贴板或文件。

---

## 5. 虚拟显示器子系统设计（核心创新）

### 5.1 主控端自动参数嗅探与最佳匹配算法

连接前，主控端自动采集当前活动显示器的 `DisplayCapabilityProfile`：

```protobuf
message DisplayCapabilityProfile {
  uint32 physical_width = 1;       // 物理像素宽 (如 3840)
  uint32 physical_height = 2;      // 物理像素高 (如 2160)
  uint32 logical_width = 3;        // 逻辑分辨率宽 (如 1920)
  uint32 logical_height = 4;       // 逻辑分辨率高 (如 1080)
  float scale_factor = 5;          // 缩放因子 (如 2.0)
  double max_refresh_rate = 6;     // 最大刷新率 (最高 144.0)
  uint32 ppi = 7;                  // 物理像素密度
  double physical_width_mm = 8;    // 物理宽度 (mm)
  double physical_height_mm = 9;   // 物理高度 (mm)
  ColorSpace color_space = 10;     // sRGB / DisplayP3 / Rec2020
  bool hdr_supported = 11;         // 是否支持 HDR
  bool is_hidpi = 12;              // 是否开启 HiDPI
}
```

**自适应匹配策略**：
- 被控端收到 `DisplayCapabilityProfile` 后，结合本机 GPU 硬编码能力上限（如 4K@144Hz 或 4K@60Hz）以及主控端解码能力上限，计算交集得到 `ResolvedVirtualDisplaySpec`：
  - **分辨率**：优先 1:1 匹配主控端逻辑/物理分辨率；若主控端为 HiDPI（如 macOS Retina 2x），在 macOS 被控端自动开启 `hiDPI = 1` 并预留 2× 物理帧缓冲（直接复用 `VControlScreen` 验证过的关键策略）。
  - **刷新率**：取 `min(主控端刷新率, 被控端编码上限, 144Hz)`，并注册 `[30, 60, 目标刷新率]` 供动态降级切换。
  - **色域与物理尺寸**：直接注入主控端 `sizeInMillimeters` 与 CIE 色域原色点（`redPrimary/greenPrimary/bluePrimary/whitePoint`），让操作系统自动匹配最舒适的字体渲染与色彩管理。

### 5.2 各平台虚拟屏实现路径

- **macOS 被控端（演进自 `VControlScreen`）**：
  - 复用 `VControlScreen` 中经生产验证的 `DisplayBridge`（Objective-C 桥接 `CGVirtualDisplayDescriptor`、`CGVirtualDisplaySettings`、`CGVirtualDisplayMode`、`CGVirtualDisplay` 及 `CGSDisplayMode`）。
  - 保留核心稳定性设计：
    1. HiDPI 开启时 `maxPixelsWide/High` 预留 2× 像素空间，防止 CoreDisplay 静默丢弃高分模式；
    2. 将目标默认模式排在 `modes` 数组首位，确保创建瞬间即进入精准分辨率；
    3. 创建失败时提供 3 次带退避的重试机制，规避 CoreDisplay 异步释放竞态；
    4. 会话结束或进程异常退出时（配合独立守护心跳）自动释放虚拟屏，不污染用户物理屏排列；
    5. 隐私屏功能直接借鉴 `VControlScreen` 的 Apple Silicon 硬件亮度/无点击覆盖层方案。
- **Windows 被控端**：
  - 采用 **IddCx (Indirect Display Driver, UMDF 2)** 虚拟显示器驱动，直接挂接在物理 GPU（NVIDIA/AMD/Intel）渲染适配器上，支持热插拔创建/销毁、任意分辨率、最高 144Hz 及 10-bit/HDR EDID 注入。
- **主控端显卡驱动呈现**：
  - 主控端收到远端虚拟屏视频流后，直接交由主控端 GPU 硬解码并绑定至对应物理显示器的原生图形表面（macOS `CAMetalLayer` + ProMotion 自适应刷新率、Windows `DXGI SwapChain` + DirectComposition、Android `SurfaceView` + FrameRate API），实现真正的端到端硬件直通。

---

## 6. 4K @ 144Hz 零拷贝音视频管线

为了在 4K@144Hz 下将编解码延迟压至毫秒级，全链路禁止 CPU 内存拷贝（Zero-Copy GPU Pipeline）：

| 阶段 | macOS | Windows | Android (主控端) |
| :--- | :--- | :--- | :--- |
| **画面采集 (被控)** | `ScreenCaptureKit` (`SCStream`) 直接输出 `IOSurface` (`CVPixelBuffer`) | `DXGI Desktop Duplication API` 直接输出 `ID3D11Texture2D` | N/A（首期仅主控，二期可扩展 MediaProjection） |
| **色彩转换与缩放** | GPU `Metal` Compute Shader / `VTPixelTransferSession` | GPU `D3D11 VideoProcessor` / HLSL Compute Shader | N/A |
| **硬件编码 (被控)** | `VideoToolbox` (`VTCompressionSession`, 低延迟 RealTime 模式, HEVC / H.264 / AV1) | `NVENC` (NVIDIA) / `AMF` (AMD) / `QSV` (Intel) 零拷贝直入纹理，Media Foundation 兜底 | N/A |
| **硬件解码 (主控)** | `VideoToolbox` (`VTDecompressionSession`) 输出 `IOSurface` | `D3D11VA` / `NVDEC` / `Media Foundation` 输出 `ID3D11Texture2D` | `MediaCodec` (`KEY_LOW_LATENCY = 1`) 直出 `Surface` |
| **画面渲染 (主控)** | `Metal` (`CAMetalLayer`, `CVMetalTextureCache`, 支持 EDR/Display P3 & 120/144Hz) | `Direct3D 11/12` + `DXGI Flip Model` (`ALLOW_TEARING` / VRR) | `SurfaceView` + `setFrameRate(144f)` / Vulkan |
| **编码格式协商优先级** | **AV1 (硬编硬解双方均支持时)** > **HEVC (H.265 10-bit/8-bit)** > **H.264 (兜底)** | 同左 | 同左 |

---

## 7. Rust 后端服务架构 (`xuansi-server`)

后端采用模块化单体起步、可按需拆分为微服务的 Rust 架构：
- **网络框架**：`tokio` + `axum` (HTTP/3 & WebSocket) + `quinn` (QUIC)
- **核心模块**：
  1. `auth-service`：用户账号、设备绑定、JWT/PASETO 令牌签发、防爆破限流。
  2. `rendezvous-service`：维护在线设备内存路由表（DashMap / Redis），分发连接邀请与 ICE 候选地址，协调精确的双向打洞触发时机。
  3. `stun-service`：内置轻量 RFC 5389 STUN 服务，低成本返回客户端反射公网 IP:Port 并检测 NAT 类型。
  4. `relay-service`：零拷贝异步 UDP/QUIC 密文转发，按会话令牌鉴权与带宽计量，支持多地域节点就近接入。
- **部署友好**：编译为单一静态二进制文件，支持 Docker 一键部署私有服务器（满足极客与企业自建需求）。
