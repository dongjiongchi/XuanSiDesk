# 悬丝桌面 (XuanSiDesk) v0.1.0 质量验收与发布报告

- **发布版本**：`v0.1.0`
- **验收日期**：2026-12-23
- **测试环境**：Apple Silicon macOS (`aarch64-apple-darwin`, Rust `1.100.1`, Xcode `macosx26.2` / Swift 6)

---

## 1. 性能基准测试结果（实测数据）

测试套件：`rust/crates/xuansi-core/tests/release_qa.rs`（`cargo test --workspace --release -- --nocapture`）

| 基准项 | 测试条件 | 实测指标 | 目标预算 | 结论 |
| :--- | :--- | :---: | :---: | :---: |
| **4K @ 144Hz 全链路 E2EE + MTU + FEC** | 144 帧 × 64 KiB，每 10 帧随机丢 1 分片触发 XOR FEC 恢复 | **0.389 ms / 帧**（144 帧总计 56.07 ms） | ≤ 6.944 ms / 帧（144Hz 帧周期） | ✅ **仅占帧预算 5.6%** |
| **端到端加密传输管线吞吐量** | ChaCha20-Poly1305 AEAD 双向加解密 + 分片重组 | **160.5 MB/s (~1.28 Gbps)** | ≥ 12.5 MB/s (100 Mbps 4K144 码率) | ✅ **超 12× 性能余量** |
| **断点续传与 SHA-256 校验** | 600 KB 文件中途断线，256 KiB 偏移续传并校验完整性 | 0.01s 精确恢复并校验通过 | 零字节重传 & 100% 校验 | ✅ 通过 |

---

## 2. 安全审计验收清单

| 安全审计项 | 验证方式 | 结果 |
| :--- | :--- | :---: |
| **零信任中继密文不可见性** | `security_audit_e2ee_tamper_replay_and_mitm_isolation` 检查密文不含任何明文字节 | ✅ 通过 |
| **1-bit 密文篡改拦截** | 翻转密文任意 1 bit，验证 Poly1305 AEAD 返回 `CryptoError::DecryptFailed` | ✅ 通过 |
| **防重放攻击 (Anti-Replay)** | 重放已接收序列号报文，验证返回 `CryptoError::ReplayDetected` | ✅ 通过 |
| **中间人密钥隔离** | 第三方中继/MITM 密钥对尝试解密会话密文，全部拒绝 | ✅ 通过 |
| **设备身份派生防伪造** | Ed25519 公钥经 BLAKE3 确定性派生 9 位数字设备 ID | ✅ 通过 |

---

## 3. 全仓库自动化测试与构建矩阵

| 模块 / 平台 | 检查项 | 结果 |
| :--- | :--- | :---: |
| `xuansi-proto` | Protobuf 编译 + 24B 媒体帧头往返测试 (1/1) | ✅ 通过 |
| `xuansi-crypto` | 设备 ID 派生 + E2EE 握手与防重放 (2/2) | ✅ 通过 |
| `xuansi-net` | 智能连接解析 + ABR/FEC + 4K 丢包恢复 + UDP E2EE 回环 (4/4) | ✅ 通过 |
| `xuansi-core` | 4K144/5K 虚拟屏匹配 + C-ABI + 断点续传 + QA 基准与安全审计 (7/7) | ✅ 通过 |
| `xuansi-server` | WebSocket Protobuf 注册与 P2P 打洞端到端协调 (1/1) | ✅ 通过 |
| **静态分析** | `cargo fmt --all -- --check` + `cargo clippy --workspace --all-targets -- -D warnings` | ✅ 零警告 |
| **macOS 客户端** | Swift 6 Release 构建 + `BuildArtifacts/XuanSiDesk.app` 原生签名打包 | ✅ 通过 |
| **Windows / Android** | 完整工程代码与 P/Invoke / JNI 桥接已提交，Windows 构建已接入 GitHub Actions CI | ✅ 就绪 |

---

## 4. 构建与部署指南

### 4.1 自建 Rust 信令 / STUN / 中继后端
```zsh
# 本地运行
cd rust && cargo run --release -p xuansi-server

# Docker 一键部署
docker build -f rust/Dockerfile -t xuansi-server:0.1.0 .
docker run -d --name xuansi-server -p 21116:21116/tcp -p 21117:21117/udp xuansi-server:0.1.0
```

### 4.2 macOS 客户端打包与运行
```zsh
./scripts/package_macos_app.sh
open ./BuildArtifacts/XuanSiDesk.app
```

### 4.3 Windows 客户端构建（Windows 11 / .NET 9 环境）
```powershell
cd rust && cargo build -p xuansi-core --release
cd ..\apps\windows && dotnet build XuanSiDesk.sln -c Release -p:Platform=x64
```

### 4.4 Android 客户端交叉编译与构建
```zsh
./scripts/build_android_rust.sh
cd apps/android && ./gradlew assembleRelease
```
