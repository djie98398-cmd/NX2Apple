<div align="center">

# NX2Apple Wireless Phone Gamepad

**基于 [LNPANDY/NX2Apple](https://github.com/LNPANDY/NX2Apple) 的 iPad 局域网免安装多人手机无线手柄扩展**

[![Branch](https://img.shields.io/badge/Branch-feat%2Fios--phone--gamepad-2ea44f?style=flat-square)](https://github.com/djie98398-cmd/NX2Apple/tree/feat/ios-phone-gamepad)
[![Players](https://img.shields.io/badge/Multiplayer-P1%E2%80%93P8-1556e8?style=flat-square)](#二核心特性)
[![Offline H5](https://img.shields.io/badge/Client-Zero--Install_Offline_H5-f59f00?style=flat-square)](#1-零依赖离线-h5-手柄端手机即扫即玩)
[![CI](https://img.shields.io/badge/CI-GitHub_Actions_xcode--27-6f42c1?style=flat-square)](https://github.com/djie98398-cmd/NX2Apple/actions)

</div>

---

## 一、项目简介

**NX2Apple Wireless Phone Gamepad** 是一套为 iPad 端 NX2Apple 打造的高性能**免安装、纯局域网多人无线手柄系统**。  
无需实体蓝牙手柄、无需在手机端安装任何 App 或额外证书——玩家只需用安卓/iOS 手机浏览器扫描 iPad 屏幕二维码，即可在局域网内秒连 iPad，支持 **P1–P8 最多 8 人同屏联机**，既可操控 iPad 主界面游戏库，也可无缝进入游戏本体游玩。

---

## 二、界面预览（21:9 横屏实测）

| Pro 默认横屏人体工学布局 | 拖动自定义按键位置（编辑模式） |
| :---: | :---: |
| ![Pro 默认布局](frontend/screenshots/phone-gamepad/pro_layout.png) | ![拖动编辑模式](frontend/screenshots/phone-gamepad/edit_mode.png) |

| 设置面板（含左摇杆跟随 / 键位互换 / 缩放） | 横握 Joy-Con 精简布局 |
| :---: | :---: |
| ![设置面板](frontend/screenshots/phone-gamepad/settings_drawer.png) | ![Joy-Con 布局](frontend/screenshots/phone-gamepad/joycon_layout.png) |

---

## 三、核心特性

### 1. 零依赖离线 H5 手柄端（手机即扫即玩）
- **纯单文件离线直出**：由 iPad 端原生服务直接托管，零外部 CDN、字体与图片请求，局域网毫秒级秒开。
- **双模式人体工学布局**：
  - **Switch Pro 完整布局**：针对 19.5:9–21:9 全面屏横握优化，左摇杆与 ABXY 下移至拇指自然落点，十字键与右摇杆内收并留出安全底距，零遮挡、零重叠。
  - **横握 Joy-Con 精简布局**：大尺寸摇杆与按键，适配聚会/派对类游戏。
- **动态摇杆跟随（可自由切换）**：
  - 支持类似《王者荣耀》的**左摇杆动态跟随**（左侧大片热区落指即中心、推超半径底座实时跟随、松手平滑归位），并在设置中提供「左摇杆跟随（开 = 跟随 / 关 = 固定）」独立开关。
- **可视化自定义按键位置**：
  - 设置面板内置「调整按键位置」编辑模式，支持对左摇杆、十字键、右摇杆、ABXY、`−/+` 及左右肩键区自由拖动微调；偏移量按**视口百分比**持久化存储（`nx2apple.pad.pos`，`Pro` / `Joy-Con` 独立保存，横屏全屏切换不跑偏），支持一键恢复默认。
- **专业级触控与键值细节**：
  - 基于 Pointer Events 实现多指独立追踪与指针捕获（`setPointerCapture`），支持一键全屏、横屏锁定、常亮防休眠与触觉震动。
  - 完整对齐 Switch 16 键位定义，内置 `互换 A/B`、`互换 X/Y`、按键透明度/缩放及字母/方位印字切换。

### 2. 低延迟原生通信与 P1–P8 多人房间管理
- **iPad 端原生双端口服务**：基于 Apple `Network.framework` 构建，HTTP（`8765`）托管手柄页面，WebSocket（`8766`）承载实时输入流。
- **低延迟与防卡键保护**：按键事件 `0 ms` 即时上报，摇杆 `60 Hz` 节流合并；内置 `1 s` 心跳 RTT 测速、指数退避自动重连、`2.5 s` 超时自动释放槽位与归零防卡键。
- **房间安全与顺排槽位**：支持 4 位数字 PIN 码保护、房间锁定、一键踢人，并与实体手柄共享槽位表，自动按 P1–P8 顺排补位。

### 3. 双轨输入注入与旧框架全兼容
- **标准直写轨（`.ready`）**：通过引擎导出补丁（`patches/0091-ios-export-dm-pad-set-player-and-dm-pad-players.patch`）直接写入 `dm_pad_set_player` / `dm_pad_players`。
- **兼容代理轨（`.proxy`）**：针对未导出直写符号的既有 `loader=FH` 游戏框架，采用纯 `NSObject` 运行时伪装代理 `VirtualGCControllerProxy` 注入系统 `GCController` 生态，配合实体手柄防回环过滤与 `DM_PAD_MAP` 预逆补偿，彻底消除 `Swap A/B` 二次翻转问题。
- **真机实时诊断面板**：iPad 端提供二维码展示、在线玩家/RTT 监控、注入轨道状态与最近事件日志，便于联机排障。

### 4. Windows 无 Mac 自动化编译与一键合包
- **云端 CI 自动验证与出包**：通过 GitHub Actions（`.github/workflows/build-ios-shell-ipa.yml`，`xcode-27`）自动执行全套 `swift test` 单元测试，产出未签名 `DmShell.app` 与 `NX2Apple-Shell-Unsigned.ipa`。
- **一键注入合包**：可将任意 `loader=FH` 原版游戏 `.ipa` 与最新去签名 `DmShell.app` 自动合包并补齐 `0755` 可执行权限，输出可直接自签覆盖安装的手机手柄版 `.ipa`。

---

## 四、系统架构概览

| 模块 | 职责 | 源码路径 |
|---|---|---|
| **离线 H5 手柄前端** | 横屏布局、动态摇杆跟随、拖动编辑、多指触控、WS 客户端 | `frontend-ios/Sources/ShellControllers/VirtualPadWebAssets.swift` |
| **线协议与位定义** | 16 键位掩码、摇杆浮点轴归一化、JSON 消息编解码 | `frontend-ios/Sources/ShellControllers/VirtualPadProtocol.swift` |
| **原生双端口服务** | `Network.framework` HTTP 静态页 + WebSocket 实时通道 | `frontend-ios/Sources/ShellControllers/VirtualPadServer.swift` |
| **房间与双轨调度** | P1–P8 槽位管理、心跳超时清零、直写/代理双轨分发 | `frontend-ios/Sources/ShellControllers/VirtualPadManager.swift` |
| **键位预逆补偿** | 抵消壳层 `DM_PAD_MAP` 在代理轨下的二次映射 | `frontend-ios/Sources/ShellControllers/VirtualPadPadMap.swift` |
| **兼容代理与防回环** | 旧游戏框架 `GCController` 代理注入与实体手柄过滤 | `frontend-ios/Shell/App/VirtualGCControllerProxy.h/.m`、`GamepadAdapter.swift` |
| **iPad 控制台与诊断** | 二维码房间面板、游戏库导航桥接、真机诊断日志 | `VirtualPadPanelView.swift`、`VirtualPadShellInput.swift`、`VirtualPadDiagnostics.swift` |
| **单元测试** | 协议解析、槽位算法、补偿矩阵、诊断与 H5 页面完整性断言 | `frontend-ios/Tests/ShellControllersTests/VirtualPadTests.swift` |

---

## 五、快速使用流程

1. **安装带手机手柄底壳的 IPA**：使用个人 `.p12` 证书签名安装集成最新版 `DmShell.app` 的 `.ipa` 到 iPad。
2. **开启房间**：在 iPad 端打开 NX2Apple 手机手柄面板，确保 iPad 与手机处于同一局域网（无公共 Wi-Fi 时可由任意手机开个人热点，0 流量直连）。
3. **扫码即玩**：手机浏览器扫描二维码（可选自动携带 PIN 码），横屏后即可直接操控游戏库与游戏本体；点击顶部「设置」可按个人习惯切换左摇杆跟随/固定或拖动微调按键位置。

---

*上游项目致谢：本项目基于 [LNPANDY/NX2Apple](https://github.com/LNPANDY/NX2Apple) 开发，完整上游说明请见 [README.md](README.md) / [README.zh-CN.md](README.zh-CN.md)。*
