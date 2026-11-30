# macOS 版本构建与运行验证

[CODEX_LONG_TASK_CONTINUE_V3]

## 当前状态

- 状态：已完成独立 Mac 打包入口和本地语法检查；等待可执行命令的 SSH 连接参数，远端构建和运行尚未开始。
- 下一步：通过直接 SSH 检查 Mac 架构、Xcode、Rust、Flutter、CocoaPods 和 vcpkg；同步源码后完成 Release 构建、打包和实际启动。
- TODO：连接 Mac；同步主仓和 hbb_common；补齐实际构建暴露的平台适配；执行测试；启动检查窗口；回传安装包和哈希。
- 最近验证：`bash -n res/installer/macos/build-rustdesk2.sh` 和本任务差异空白检查通过；本地源码基线 `630d4ce41`，hbb_common 为 `3fa6958` 且无修改。尚未在 Mac 执行任何命令。
- 分支：`feature/macos-build`；从 `feature/tcp-tunnel-main-tab` 创建。
- 阻塞：UU“终端远控”显示已连接到“001’s Mac mini”，但没有本机 OpenSSH 可复用的地址、端口和认证参数；已向用户请求直接 SSH 命令。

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
- 源码同步包计划保存到忽略的 `dist/macos-source/`，从 Git 已提交内容构造，带 hbb_common 和当前生成的 FRB 文件，不携带 `.git`、凭证、缓存、Windows 产物或未提交 MSI 草稿。

## 验收标准

1. 远端源码提交和 hbb_common 与本次提交一致，原有远端改动不被覆盖。
2. Mac Rust 与 Flutter Release 构建成功，生成 `RUSTDESK2.0.app`、DMG、ZIP 和 SHA256。
3. 应用名称、版本、架构、Bundle ID、签名校验和打包载荷检查通过。
4. 在 Mac 登录桌面实际启动新程序，检查首页、服务器配置和 TCP 隧道入口，记录进程、日志和界面证据。
5. 如屏幕录制、辅助功能授权或真实远端设备缺失，明确记录验证边界，不声称通过远程控制或真实数据转发。
