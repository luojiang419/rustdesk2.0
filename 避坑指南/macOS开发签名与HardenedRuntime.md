# macOS 开发签名与 Hardened Runtime

## 表现与原因

在 Intel macOS 14.8.9 上，应用和 Flutter 框架均采用 ad-hoc 签名且标志包含 `runtime`。`codesign --verify --deep --strict` 可以通过，但实际启动报错：`mapping process and mapped file (non-platform) have different Team IDs`。

检查主程序与 `FlutterMacOS.framework`，两者的 `TeamIdentifier` 都是 `not set`。这是本次本机开发签名配置与 Hardened Runtime 的库加载要求不匹配；签名静态校验通过不能代替实际启动检查。

## 修复与验证

调整 `.github/scripts/sign-macos-app.sh`：

- ad-hoc 身份 `-` 使用 `--options 0`；
- 正式开发者身份继续使用 `--options runtime --timestamp`；
- 继续对内嵌 Mach-O、框架、服务和主应用逐层签名，保留 deep/strict 校验及麦克风 entitlement 校验。

修复后，实际执行新应用 `--version` 返回 `1.5.5`，Mac 图形首页和 TCP 隧道页面已显示。DMG 只读挂载及 ZIP 解包后，全部 209 项文件/符号链接与暂存应用一致，挂载后的应用通过签名校验。

本次包用于开发验证，未执行 Apple 公证。未修改系统签名策略、Gatekeeper 或隐私权限。

## 增量构建失败并指向内嵌 service

Xcode 报 `code object is not signed at all`，并指出 `RustDesk.app/Contents/MacOS/service`。上次构建在 Xcode 签名完成后把 Rust 服务复制进构建目录，打包脚本只给暂存应用签名，所以下次 Xcode 重新签名时会读到残留的未签名服务。

`build_flutter_dmg` 在调用 Flutter 前移除构建目录中的旧服务，构建完成后再复制本次的服务。Intel macOS 14.8.9 增量构建成功，暂存应用通过 `codesign --verify --deep --strict`，应用启动输出 `1.5.5`，DMG 校验通过。
