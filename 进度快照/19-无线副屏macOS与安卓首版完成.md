# 19-无线副屏macOS与安卓首版完成

## 已完成

- 在 Mac mini 的源码目录建立 git 仓库（分支 `feature/wireless-display`），基线 `7186cc4` = 主仓 `afb287385`。
- `60a0b29`：无线副屏功能。macOS 用 `CGVirtualDisplay` 建虚拟屏；局域网发现走 UDP 21120；链接码登录；局域网 TCP 21121 加密直连，失败回退按 ID 连接；电脑端“无线副屏”标签页；手机端接收页和触屏副屏模式。
- `b9cd697`：任务文档、避坑记录、`res/installer/android/build-rustdesk2-android.sh`、移动端编译警告。
- 在 Mac mini 的 `.tools/` 装好 Android 工具链（JDK 17、SDK 36、NDK r28c/27、cargo-ndk 3.1.2、单独的 `vcpkg-android` install root）。
- 产出 APK 和 DMG（见 `开发任务/25`），补丁导出到 Mac 的 `dist/wireless-display/patches/`。
- 新版已装到 Mac mini 的 `/Applications/RUSTDESK2.0.app` 并重启 `--server`；旧版备份在 `build_logs/app-backup-20261205/`。

## 改动的文件

见 `开发任务/25-无线副屏Windows端接续开发.md` 的“涉及的文件”。

## 已验证

- macOS Rust Release 编译、Android arm64 Rust 与 APK 构建、macOS 应用打包与签名校验。
- `cargo test --release --features flutter --lib wireless_display`：3 项通过。
- 改动的 Dart 文件 `flutter analyze`：无 error/warning。
- 早期实验：`CGVirtualDisplay` 从 SSH 进程即可创建，出现在主屏右侧；HiDPI 模式下 1200×540 点、2400×1080 像素；释放后消失。

## 未验证 / 待办

1. Mac mini 上重新授权屏幕录制、辅助功能，并在“无线副屏”标签页打开开关（`--option` 命令需要 root，只能在界面上开）。
2. 手机安装 APK 实测发现、邀请、链接码、虚拟屏、触屏、断开清理、跨网络连接（清单见任务 25“待验证”）。
3. Windows 端接入虚拟显示器、防火墙验证（任务 25）。
4. 把补丁合入 Windows 主仓。

## 下一步

用户在 Mac mini 上授权并打开开关后，先用发现协议模拟脚本和 `lsof` 自测电脑端，再用真实 Android 手机联调。
