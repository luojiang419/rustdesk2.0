# macOS 构建与打包

在 Mac 仓库根目录运行：

```bash
bash res/installer/macos/build-rustdesk2.sh
```

沿用上游 `build.py` 的 Rust 和 Flutter Release 构建流程。本次验证为 Intel `x86_64`、macOS 14.8.9、Xcode 16.2、Rust 1.95.0、Flutter 3.44.2，安装包最低系统版本为 macOS 10.15。前提是 CocoaPods、Python、CMake、NASM、pkg-config、vcpkg 依赖和 Flutter Rust Bridge 1.80.1 生成文件已就绪。

Apple Silicon 尚未构建验证；脚本会额外启用 ScreenCaptureKit，对应部署目标和依赖应按上游 ARM CI 配置准备。

已有客户端构建完成且源码未变时，可传入 `--skip-client-build` 仅打包。脚本在 `build/macos-installer.随机后缀/` 中暂存应用，统一应用名、可执行文件和 Info.plist 为 `RUSTDESK2.0`，Bundle ID 为 `com.rustdesk2.app`，链接协议为 `rustdesk2.0://`。Swift 模块继续使用上游名称，服务程序沿用客户端构建产物。

默认调用现有签名脚本进行 ad-hoc 签名，适用于本机开发验证，签名标志不启用 Hardened Runtime。需要正式开发者签名时设置 `MACOS_CODESIGN_IDENTITY`，该分支保留 Hardened Runtime 和时间戳；此脚本不执行公证或上传。

`dist/` 输出当前正式版本及本机架构对应的 DMG、ZIP 和 SHA256 文件。生成的应用可以从暂存目录启动；安装包不自动覆盖 `/Applications` 中的现有软件。

在仓库根目录运行真实内核隧道专项：

```bash
bash res/installer/macos/test-native-tunnel.sh
```

该入口使用临时 HOME 和原有 Pub 缓存，测试结束后清理测试配置，覆盖本机监听、后台保留、停止和规则恢复。首次原生依赖构建中的 libsodium 自检等待问题见 `避坑指南/macOS-libsodium构建自检等待与静态库复用.md`。

验收流程和实际执行结果记录于 `开发任务/23-macOS版本构建与运行验证.md`。Windows 上的语法检查不等于 macOS 构建或运行验证。
