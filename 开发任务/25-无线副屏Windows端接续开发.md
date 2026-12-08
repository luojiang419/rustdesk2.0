# 无线副屏：Windows 端接续开发

功能设计、使用方法和已知风险见 `开发任务/24-无线副屏.md`，本文只写 Windows 开发者接手需要的内容。

## 当前状态（2026-12-06）

- Windows x64 主机功能已在 Windows 工作树 `feature/wireless-display` 完成，提交为 `c0ef46673`，基于 `6f03fda9d`，版本保持 1.5.7。Mac 侧保留本次开发与编译记录。
- Windows 10 2004 或更新版本通过 MSI 安装并启动 `RUSTDESK2.0` 服务后，可从主窗口打开「无线副屏」。Windows 服务通过 Amyuni IDD 创建一台扩展屏，优先匹配手机宽高比，再选尺寸最接近的驱动模式，连接结束时释放扩展屏。
- Android 接收端沿用 `rustdesk2.0`（`com.rustdesk2.app`），支持局域网发现、邀请和一次性链接码配对，无需启用无障碍。
- Windows Rust 和 Flutter Release 均已通过。5 项无线副屏单测、2 项 MSI 预处理测试通过。MSI 管理解包和便携 ZIP 均核对了最终 DLL 和驱动载荷，驱动安全目录文件（.cat）的签名有效。MSI 解包后的程序通过版本启动和「无线副屏」页面检查。
- 下一步在可安装测试版的 Windows 与实体 Android 设备上验证发现、邀请、首帧、触控、模式切换及断开释放。本次 Windows 验证使用解包预览，实体扩展屏仍待联测。
- [CODEX_LONG_TASK_CONTINUE_V3]

## Windows 1.5.7 x64 构建产物

使用 PowerShell 7 运行 `./res/installer/windows/build-rustdesk2.ps1`。交付件位于 Windows 主仓 `F:/app/rustdesk/dist/wireless-display/`。

| 文件 | SHA256 |
| --- | --- |
| `RUSTDESK2.0-1.5.7-windows-x64.msi` | `3EC89E413A2066A3FE31A05AA6797BF8FAE1EFB278DB6F40D97FB7DA2C62FC1A` |
| `RUSTDESK2.0-1.5.7-windows-x64-portable.zip` | `D739560FE528C5C6AA2B6016BCA4BE093B1851BBC6D96B7EE482774FB60AC1AA` |

## 代码从哪里来

Mac 上的工作目录 `/Users/a001/Developer/projects/rustdesk2-macos-20261130` 由主仓 `afb287385` 导出的源码包解压而来，在那里新建了独立 git 仓库（分支 `feature/wireless-display`）：

| 提交 | 内容 |
| --- | --- |
| `7186cc4` | 基线，等于主仓 `afb287385` 的源码包 |
| `60a0b29` | feat: 无线副屏功能（Rust + Flutter） |
| `b9cd697` | 文档、Android 构建脚本、移动端编译警告 |
| 之后一个提交 | 本文档和进度快照 19 |

补丁导出在 Mac 的 `dist/wireless-display/patches/`（`git format-patch 7186cc4..HEAD`）。在 Windows 主仓合入：

```bash
git switch -c feature/wireless-display afb287385
git am --3way 00*.patch
```

之后再 rebase 到主仓当前分支。补丁里有两个中文文件名的文档，`git am` 前确认 `core.quotepath` 不影响即可。`src/platform/macos.rs` 在 Windows 主仓是 CRLF，补丁冲突时以行内容为准。

## 涉及的文件

| 文件 | 改动 |
| --- | --- |
| `src/wireless_display.rs`（新增） | 发现协议、链接码、手机端接收、局域网直连目标、服务端监听和虚拟屏生命周期、`ffi()` 入口、3 个单元测试 |
| `src/server/connection.rs` | `try_wireless_display_login`；登录后 `display_idx` 指向虚拟屏；`change_resolution` 先交给 `resize_if_ours`；`DisplayGuard` 在连接结束时移除虚拟屏 |
| `src/server.rs` | `ConnectionMeta.wireless_display` |
| `src/rendezvous_mediator.rs` | 启动 `wireless_display::server::listen`；`connection_meta()` 补字段 |
| `src/client.rs` | 抽出 `secure_handshake`；`connect_wireless_display_lan` 在按 ID 连接前先试局域网直连 |
| `src/flutter_ffi.rs` | `main_get_common` 识别 `wireless-display:` 前缀 |
| `src/platform/macos.mm`、`macos.rs` | `CGVirtualDisplay` 创建、调整、销毁 |
| `flutter/lib/desktop/pages/wireless_display_page.dart`（新增）、`desktop_tab_page.dart`、`consts.dart` | 电脑端“无线副屏”固定标签页；启动时如已开启则自动开始发现 |
| `flutter/lib/mobile/pages/wireless_display_receiver_page.dart`（新增）、`connection_page.dart` | 手机端入口和接收页 |
| `flutter/lib/mobile/pages/remote_page.dart`、`models/model.dart`、`models/input_model.dart`、`common/widgets/remote_input.dart` | 副屏模式：横屏、铺满、隐藏工具栏、强制触屏模式、双指滚动 |
| `res/installer/android/build-rustdesk2-android.sh`（新增） | 在 macOS 上编 arm64 APK |

没有改 protobuf，也没有新增 FRB 接口，不需要重新生成桥接代码。界面文字按 TCP 隧道页的做法直接写中文，没有加翻译键。

## Windows 端的初始接续方案（历史记录）

### 1. 接入虚拟显示器（必须）

在 `src/wireless_display.rs` 的 `server` 模块里给 Windows 实现 `plug_in` / `plug_out` / `resize_if_ours`，复用 `src/virtual_display_manager.rs`：

- `plug_in(conn_id, w, h)`：调用 `virtual_display_manager::plug_in_peer_request(vec![vec![MonitorMode { width: w, height: h, sync: 60 }]])`，记住返回的索引；再通过 `display_service::try_get_displays()` 找到新显示器的 `name()` 返回。`DISPLAYS` 里现在存的是 macOS 的 `display_id: u32`，Windows 要改成存“IDD 索引 + 显示器名”。
- `plug_out(conn_id)`：`virtual_display_manager::plug_out_monitor_indices(&[idx], false, true)`。
- `resize_if_ours`：用 `rustdesk_idd::change_resolution_if_is_virtual_display(name, w, h)`。
- **注意**：`virtual_display_manager.rs` 里 `IDD_IMPL` 当前是 `IDD_IMPL_AMYUNI`。Amyuni 驱动的 `plug_in_peer_request` 忽略分辨率、固定返回 `[0]`，也只能插一块；分辨率要走普通的 `crate::platform::change_resolution`。是否切换到 RustDesk IDD、两种驱动各自怎么处理，需要 Windows 端评估。
- 虚拟屏只在安装版、Windows 10 2004 及以上可用（`is_virtual_display_supported()`、`is_installed()`），界面上要给出不支持时的提示。
- Windows 上服务进程（`--server`）运行在用户会话里，`DisplayGuard` 的清理逻辑可以照用；还要确认服务重启后不会留下 Amyuni 虚拟屏（Amyuni 不能自动拔出，见 `display_service.rs` 注释）。
- `hidpi_for` 只在 macOS 用，Windows 上会出现 dead_code 警告，接入时一并处理（Windows 的缩放由系统显示设置决定）。

### 2. 防火墙与端口（必须验证）

- 新增端口：UDP 21120（发现，电脑和手机都监听）、TCP 21121（电脑端，只接受链接码登录，开关关闭时不监听）。
- MSI 的自定义动作按程序路径加防火墙放行规则（`res/msi/CustomActions/CustomActions.cpp` 的 `AddFirewallRuleCmdline`），理论上已覆盖新端口；Inno 安装包（`res/installer/windows/rustdesk2.0.iss`）要确认是否有同样的规则。首次监听时 Windows 可能弹出防火墙询问。
- 如果用户同时运行官方 RustDesk，它不占用 21120/21121，但会占用 21119。

### 3. Windows 上编 Android（可选）

Mac 上的脚本处理了三类问题，在 Windows 上编 APK 时同样会遇到：

- Flutter 3.44 删除了 Android v1 embedding，项目锁定的 `file_picker 5.5.0`、`sqflite 2.2.0`、`flutter_plugin_android_lifecycle 2.0.17` 和 git 版 `uni_links` 编译失败。脚本只在 Android 构建期间用 `pubspec_overrides.yaml` 换成 8.0.7 / 2.3.3+2 / 2.0.34，并删掉 `uni_links` 的 v1 `registerWith`，构建完恢复锁文件。要不要正式升级这几个依赖，需要在 Windows 上确认桌面端不受影响后再决定（`file_picker` 5→8 有大版本变化，`saveFile` 在移动端的行为不同）。
- Gradle 默认 1 GB 堆内存不够，需要 `-Xmx4g`。
- vcpkg 的 Android 依赖要装进单独的 install root，否则会删掉桌面三元组的包。

### 4. 已知的后续改进（非必须）

- 手机分辨率现在是登录后再调整（先建 2400×1080，再按手机实际像素改），连接瞬间会闪一下。
- 电脑端面板只显示链接码和附近手机，不显示“已连接的副屏”；目前靠连接管理窗口查看和断开。
- 局域网直连信任发现包里的公钥（首次信任），风险说明见任务 24。

## Mac + Android 联调检查项（历史记录）

1. Mac mini 上给新版重新授权屏幕录制和辅助功能（ad-hoc 签名，换装后权限可能失效）。
2. 电脑端“无线副屏”标签页打开开关，确认显示链接码、局域网地址，`lsof -nP -iTCP:21121` 有监听。
3. 手机安装 `rustdesk2.0` APK，打开“无线副屏”页面，确认电脑列表出现手机、手机列表出现电脑。
4. 电脑点“邀请”，手机输入链接码：电脑多出一块显示器；手机横屏铺满；日志里有 `wireless display: connected over LAN`（说明没走中继）。
5. 触屏：单击、双击、长按右键、单指拖动窗口、双指滚动、键盘输入。
6. 断开后电脑上的虚拟显示器消失；同一个链接码第二次使用被拒绝；输错 5 次后链接码作废。
7. 跨网络：手机连不同网络，输入电脑 ID + 链接码，经服务器连接成功。

## 构建与产物

| 产物（Mac 的 `dist/wireless-display/`） | 字节数 | SHA256 |
| --- | ---: | --- |
| `RUSTDESK2.0-1.5.5-android-arm64-wireless-display.apk` | 65320380 | `a6848de75b907d244502677e563a38e1a8af46561f895a7d2aaf36bc74d46679` |
| `RUSTDESK2.0-1.5.5-macos-x86_64-wireless-display.dmg` | 39863957 | `c77dc112c9c08ce50067c7c2d0793d045bb0fb7e06984d1f4c2ae7c4177cf2e7` |

- APK 用 Mac 上本地生成的 debug 密钥签名，只用于测试。
- macOS 打包脚本输出到 `dist/RUSTDESK2.0-1.5.5-macos-x86_64.dmg`，覆盖了任务 23 的同名 DMG（Windows 主仓 `dist/macos/` 里还有任务 23 的副本）。
- 已通过的检查：macOS Rust Release 编译、`cargo test --release --features flutter --lib wireless_display`（3 项通过）、改动 Dart 文件的 `flutter analyze`（无 error/warning）、Android arm64 Rust + APK 构建、macOS 应用打包和签名校验。
- Mac 构建时 `pod install` 会改 `flutter/macos/Podfile.lock`；本次未提交该改动，Mac 工作区已恢复为提交版本。
