# macOS 版本构建与运行验证

[CODEX_LONG_TASK_CONTINUE_V3]

## 当前状态

- 状态：网络同步完成，Mac 已就绪；权限操作已推进到 macOS 账户认证，等待用户在系统对话框完成验证。
- 下一步：用户完成“修改设置”的账户验证后，继续确认屏幕录制、辅助功能及输入监听，再从 Windows 连接 Mac 验证画面。
- TODO：系统认证后的权限确认、真实连接、临时传输清理、更新联机验证记录。
- 最近验证：两端 Flutter 全套各 216 通过、3 跳过；Mac 隔离 HOME 原生隧道专项 1 通过；Mac 更新脚本 2 通过；plist 品牌回归修改前 2 失败、修改后 2 通过；libsodium Release 自检 77 通过；Rust/Flutter Release 构建通过；新程序 --version 返回 1.5.5；DMG/ZIP 209 项载荷一致且签名校验通过。
- 分支：`feature/macos-build`；从 `feature/tcp-tunnel-main-tab` 创建；功能提交 `d0f0d2896`，打包入口基线 `afb287385`；仅本地提交，未推送。
- 阻塞：macOS“系统设置”要求账户密码认证，当前显示“取消/修改设置”对话框；已请求用户在 Mac 桌面自行输入密码，不读取或代填账户密码。尚未声称真实远控联机通过。

## 目标与范围

- 将当前最新定制源码同步到用户已连接的 Mac，开发并构建 `RUSTDESK2.0` macOS 版本，保持正式版本 `1.5.5`。
- 保留多服务器配置、连接码、自动更新和 TCP 隧道功能，检查实际运行结果。
- 保护主仓五个既有 MSI 草稿修改、backup 和 build_logs；这些文件不纳入 Mac 适配提交或源码同步包。
- 不覆盖现有 Mac 工程或安装应用；先检查远端状态，再使用独立目录构建和运行。
- 本日 GitHub 同步标记已是 `2026-11-30`。本任务“推送过去”指同步到 Mac，不另行发布 GitHub 或更新通道。

## 已确认的平台问题

- Rust 内核应用名已是 `RUSTDESK2.0`，Mac Xcode 工程输出仍是 `RustDesk.app`。
- macOS 服务和安装路径由 Rust 运行时名称生成，正式打包必须统一 `.app` 名称、`CFBundleExecutable` 和实际可执行文件名称。
- 独立打包入口保留原 Swift 模块和上游工程；在独立打包目录统一正式品牌与 Bundle ID，再调用已有签名脚本。
- Mac 依赖以现有 `.github/workflows/flutter-build.yml` 和 `vcpkg.json` 为依据；Apple Silicon 和 Intel 按实际机器选择，不能把 Windows 构建视为 Mac 验证。

## 本地准备

- 新增 `res/installer/macos/build-rustdesk2.sh` 和中文说明；沿用上游客户端构建，在独立目录中重命名应用和可执行文件、更新 Info.plist，并调用已有签名脚本。
- 默认 ad-hoc 签名，可通过已有开发者身份签名；不执行公证、安装或发布。
- 源码同步包：`dist/macos-source/RUSTDESK2.0-macos-source-afb287385.tar.gz`，7,818,221 字节，SHA256 `6c9531adb36592a289287da548c9756c0c6a53cac59b99ed1ccbae7e855b3480`；这是源码包，不是已构建的 macOS 程序。
- 包从主仓 `afb287385` 和 hbb_common `3fa6958` 的已提交内容构造，带当前生成的 5 个 FRB 文件及 `MACOS-SOURCE-REVISION.json`，不携带 `.git`、凭证、缓存、备份、Windows 构建产物或未提交 MSI 草稿。核验结果保存在同目录 `verification.json`。
- Windows 导出时用 `git -c core.autocrlf=false -c core.eol=lf archive`，避免 Shell 和 AppleScript 被转换为 CRLF；过滤仓库已跟踪的历史 backup。
- 初始截图仅为 UU 会话列表；随后通过用户新打开的窗口发现官方 CLI，连接问题已解决。

## 远端环境与执行（2026-11-30）

- 用户打开命令行窗口后确认存在官方 `C:\Program Files\Netease\GameViewer\bin\uuyc-cli.exe`；通过其 `--help` 查得 `term -d DEVICE new NAME --shell zsh` 接口。此前仅检查了 OpenSSH，没有发现该官方 CLI；现已改用它继续，不再要求用户提供 SSH 参数。
- 专用终端会话：`codex-rustdesk-macos`；用户原有 session1/session2 保留。
- Mac：`a001@001s-Mac-mini`，Intel `x86_64`，macOS `14.8.9`（23J631），Xcode `16.2`（16C5032a），Rust/Cargo `1.95.0`，CocoaPods `1.16.2`，可用磁盘约 110 GiB。
- 原有 Flutter 是 `3.50.1`，另有 `3.44.2`，未修改这两份 SDK。最终选择现有 `3.44.2`；Windows 继续用 `3.38.8`。
- 独立源码目录：`/Users/a001/Developer/projects/rustdesk2-macos-20261130`；下载后的 `source.tar.gz` 已输出 `OK`。主仓和子模块来源及 FRB 文件哈希由 `MACOS-SOURCE-REVISION.json` 标识。
- 临时传输使用已有 VNT 网段：Windows `10.10.10.2:18765` 仅提供 `dist/macos-source/`，Mac `10.10.10.4:18766` 提供本任务目录以回读日志与产物；结束时关闭两端临时 HTTP 服务。
- vcpkg 固定到项目 manifest 基线 `9e593bb18ea69cc5095e012465dcd675a822ed0d`。Mac 尚未配置 CMake、NASM、pkg-config 或 Homebrew；构建工具优先安装在任务 `.tools/` 中，不修改系统设置。
- 初始化后台进程 PID 保存在远端 `build_logs/setup-{tools,vcpkg}.pid`，日志为同名 `.log`；本地回读为 `build_logs/macos-setup-*.log`。
- Mac 原生更新脚本测试：`python3 -m unittest res/update/test_macos_update_scripts.py`，2 项通过。
- Flutter 3.44.2 首轮严格锁文件预检因 SDK 固定的 5 项测试依赖不同而停止；普通解析后确认旧 `google_fonts 6.2.1` 在新 FontWeight API 下存在常量编译错误。
- 按项目已有的上游 3.44 适配方向，将 `google_fonts` 约束升级为 `^8.1.0`，Windows 锁定到兼容的 `8.2.1`（要求 Dart >=3.10、Flutter >=3.38）。Windows 全套重新验证：216 通过、3 跳过；仅此依赖和 SDK 最低要求发生锁文件变化。
- Mac 普通 `pub get` 保留相同字体版本，仅调整 SDK 自带的 5 项依赖；Mac 的 SDK 专用锁文件不反向覆盖 Windows 主仓锁文件。
- 独立 3.38.8 SDK 下载在 734,330,880 / 2,097,590,684 字节时截断，SHA256 校验正确拒绝该不完整包；确认官方实时元数据和预期哈希一致。尝试续传后为减少重复工具准备，已停止 SDK 下载及旧测试/构建包装进程，转用现有 3.44.2。未使用不完整 SDK，未更改系统 SDK。
- vcpkg 首轮 AOM 编译成功后，fixup 阶段因系统缺少 pkg-config 退出；已在任务目录从与 vcpkg 一致的 pkgconf 3.0.3 源码（SHA512 校验通过）完成 bootstrap，继续原生依赖安装。无须安装 Homebrew 或提升权限。
- vcpkg 全部 12 项依赖成功安装，后续完整安装过程约 9 分钟；CMake 4.4.0 由 vcpkg 自动获取，NASM 2.16.03、pkgconf 3.0.3、Meson 1.9.0 均在本任务目录。
- 当前构建包装：远端 `build_logs/build-client-final.sh`，PID 文件 `build-client.pid`；日志 `build-client.log`，首轮保留为 `build-client-initial.log`。Flutter 全套包装为 `flutter344-tests.sh`，对应同名 `.pid/.log`。
- Mac Flutter 全套最终结果：216 通过、3 跳过，耗时约 1m33s。新依赖已消除旧 FontWeight 常量编译错误。
- 原生隧道专项等待 Rust 构建标记，包装为 `build_logs/native-tunnel-test.sh`；安装包核验等待打包标记，包装为 `build_logs/verify-package.sh`，使用 `verify-package.py` 对比 DMG/ZIP 全部载荷并执行新程序 `--version`。
- 首轮 Cargo 停在 libsodium 的 `-O0` 构建依赖副本自检 `sodium_utils2`。线程栈为 `sodium_memzero → memset_s → _platform_bzero$VARIANT$Haswell`；独立执行也超时。另一份同版本 `-O3` Release 库的全部 77 项自检通过，架构为 x86_64。
- 已验证库来自 `target/release/build/libsodium-sys-9652026e7f7f9a64/out/installed`，复制到 `.tools/libsodium-1.0.18`，通过标准 `SODIUM_LIB_DIR` 构建选项复用。未改源码、算法、版本或内存保护选项。自检日志为远端 `build_logs/libsodium-release-self-tests.log`，详细记录见 `避坑指南/macOS-libsodium构建自检等待与静态库复用.md`。

## 本次 Mac 适配修复

- `src/platform/macos.rs` 的 `correct_app_name` 原先先替换 Bundle ID，再替换 `rustdesk` 文本，导致 `com.rustdesk2.app` 被变成 `com.rustdesk2.02.app`。改为先替换应用名称，最后写入实际 Bundle ID。
- 使用源文件中的真实函数和 agent/daemon 两份真实 plist 模板构造独立 Rust 回归；修改前 2 项失败、修改后 2 项通过，验证关联 Bundle ID 和 `/Applications/RUSTDESK2.0.app/Contents/MacOS/` 路径。
- 回归工具及结果在未提交的 `build_logs/macos-branding-*`。修复后的 `macos.rs` 已同步到远端，双方 SHA256 为 `5378d11239564d8ad81f5cace44e261cf66c1a1c2922ddf97c3b69ee1f318bd1`。
- 原生隧道测试补充 macOS 的端口占用错误码 `48`（Windows 继续为 `10048`），沿用原有动态库路径环境变量，待 Mac Release 内核生成后执行真实监听与生命周期专项。

## 最终构建、运行与交付

- Rust Release 完成，复用已验证 libsodium 后耗时 8m55s；后续打包入口增量 Rust 构建 2.88s。保留上游既有警告，未通过关闭检查处理问题。
- Flutter macOS Release 构建成功，原始应用约 72.2 MB；按 Flutter 实际迁移将 Podfile 和 Xcode 的最低版本改为 10.15，保留其 Runner.xcscheme 迁移字段。
- 首轮签名静态校验通过，但实际 --version 因 ad-hoc 与 Hardened Runtime 组合产生 Team ID 加载错误。修复签名脚本：ad-hoc 使用 --options 0，正式开发者签名继续 runtime 与 timestamp。重新执行 --skip-client-build，同版本 DMG 可覆盖重建，实际启动验证通过。详见 `避坑指南/macOS开发签名与HardenedRuntime.md`。
- 新应用路径：`/Users/a001/Developer/projects/rustdesk2-macos-20261130/build/macos-installer.ltthlu/RUSTDESK2.0.app`。当前 GUI PID `45892`，窗口标题 `RUSTDESK2.0`，尺寸 800×600；从确切构建路径启动，未覆盖 /Applications 或原有远程软件。
- 实际查看首页、TCP 隧道页、设置、网络页及 ID/中继服务器弹窗；服务器弹窗四个底部按钮可见，列表当前为空。没有创建虚构服务器、填写真实连接凭据或修改屏幕录制授权。
- 首次直接执行原生专项会留下测试用最近连接 ID；已仅清理对应 `codex-tcp-smoke-` 字段并重启本次应用。新增 `test-native-tunnel.sh` 使用临时 HOME、原有 Pub 缓存执行，实测 1 项通过，结束后删除测试配置。
- DMG 只读挂载与 ZIP 解包后，209 项文件/符号链接与应用暂存目录一致；挂载应用通过 deep/strict 签名校验。两个产物回传 Windows 后再次逐字节 SHA256 一致。
- 本机交付目录：`dist/macos/`。包为 ad-hoc 开发验证签名，未执行 Apple 公证、发布更新通道或 GitHub 上传。仅验证 Intel x86_64，未验证 Apple Silicon 原生构建。
- 证据：`build_logs/macos-{build-client,repackage-final,native-tunnel-isolated}.log`、`macos-package-verification.json`，以及 `macos-gui-{home-clean,tcp,network,servers}.png`。首轮原生专项日志为 `macos-native-tunnel-test.log`。
- 当前应用保留运行，服务器弹窗已关闭，停留在网络设置页面。两端临时 HTTP 服务已停止；专用 Codex 终端会话在交付后结束，用户原有会话保留。

## 追加联机配置授权（2026-11-30）

- 用户明确要求自动配置权限、同步本地网络配置并连接 Mac；允许本轮正常的应用安装、网络配置同步和 Mac 系统权限界面操作。
- 本机配置来源为 `%APPDATA%/rustdesk2.0/config/RUSTDESK2.02.toml`，包含两台启用服务器，首选 `81.71.49.16`，另一台 `115.231.35.105`。
- 仅同步服务器配置、公钥、首选、切换阈值和直连选项，不复制 Windows 设备 ID、密码、私钥、信任设备或解锁 PIN。
- 临时传输目录为未提交的 `build_logs/mac-connect-transfer/`；导出数据不提交。Mac 现有网络配置在其 `build_logs/mac-connect-private/` 内按文件备份。
- 使用 UU 专用会话 `codex-rustdesk-connect`；用户原有 session1/session2 保留。
- 应用已复制到 `/Applications/RUSTDESK2.0.app` 并从该路径启动；GUI PID `47375`。Mac 原设备 ID `5109635` 保留，网络同步后首页为绿色“就绪”。
- 已通过系统正常界面对 `RUSTDESK2` 的屏幕录制开关执行授权，随后系统弹出账户验证；不能仅依据界面暂时显示 checked=1 判定授权已最终生效。辅助功能与输入监听尚待此认证完成后继续。
- `sudo -n true` 返回 1，没有可复用的非交互管理员认证。未修改 TCC 数据库、SIP 或系统安全策略。
- 联机阶段临时服务：Windows `10.10.10.2:18765`，对应 exec session `81141`；Mac `10.10.10.4:18766` 仅提供 `build_logs/mac-connect-state/`，PID 位于 `build_logs/connect-http.pid`。UU exec session 为 `74923`；恢复时先核对其存活状态。

| 产物 | 字节数 | SHA256 |
| --- | ---: | --- |
| `dist/macos/RUSTDESK2.0-1.5.5-macos-x86_64.dmg` | 39818323 | `68caba22796dcf7d46fc5250c72571af1f09e104fad8a35e22a74a869463f246` |
| `dist/macos/RUSTDESK2.0-1.5.5-macos-x86_64.zip` | 34744547 | `62078a5e016b33b5da3b895c8cad8c15c30e6477d315d9205cd8daf70228d38b` |

### 本次 Mac 的复建环境

```bash
cd /Users/a001/Developer/projects/rustdesk2-macos-20261130
export PATH="$HOME/Developer/flutter-3.44.2/flutter/bin:$PWD/.tools/python/bin:$PWD/.tools/bin:$PATH"
export VCPKG_ROOT="$PWD/.tools/vcpkg"
export LIBCLANG_PATH="/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib"
export SODIUM_LIB_DIR="$PWD/.tools/libsodium-1.0.18/lib"
bash res/installer/macos/build-rustdesk2.sh
bash res/installer/macos/test-native-tunnel.sh
```

## 验收标准

1. 远端源码提交和 hbb_common 与本次提交一致，原有远端改动不被覆盖。
2. Mac Rust 与 Flutter Release 构建成功，生成 `RUSTDESK2.0.app`、DMG、ZIP 和 SHA256。
3. 应用名称、版本、架构、Bundle ID、签名校验和打包载荷检查通过。
4. 在 Mac 登录桌面实际启动新程序，检查首页、服务器配置和 TCP 隧道入口，记录进程、日志和界面证据。
5. 如屏幕录制、辅助功能授权或真实远端设备缺失，明确记录验证边界，不声称通过远程控制或真实数据转发。
