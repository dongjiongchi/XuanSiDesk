# 悬丝桌面 macOS 客户端 (SwiftUI · Liquid Glass)

- **目标系统**：macOS 26+ (深度适配 Liquid Glass 液态玻璃规范)
- **核心模块**：
  - `VirtualDisplay/`：演进自 `VControlScreen` 的 `CGVirtualDisplay` + `DisplayBridge` (Obj-C) 虚拟屏引擎
  - `Media/`：`ScreenCaptureKit` + `VideoToolbox` (HEVC/AV1/H.264) + `Metal` 4K@144Hz 零拷贝渲染
  - `Bridge/`：`xuansi-core` Rust 核心引擎 FFI 桥接

将在 **Milestone 1** 中正式搭建完整 Xcode/SwiftUI 工程并打通首个端到端闭环。
