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

## 已勾选辅助功能仍提示“请给予辅助功能权限”（2026-12-06）

### 表现

Mac 首页一直显示“为了能够远程控制你的桌面，请给予 RUSTDESK2.0 "辅助功能" 权限”。系统设置里 RUSTDESK2.0 的开关显示为已打开，点“配置”也没用。

### 原因

ad-hoc 签名没有证书，系统隐私权限库（`/Library/Application Support/com.apple.TCC/TCC.db`）只能用 cdhash 记住应用。读权限库可见：`kTCCServiceAccessibility|com.rustdesk2.app` 的 csreq 是 11-30 旧版的 cdhash `39D6C4F6…`，而当时安装的版本是 `7A19536E…`。每次重新编译 cdhash 都会变，旧授权在设置里仍显示为打开，`AXIsProcessTrusted` 却返回 false。屏幕录制授权同理。

查看方法（当前用户可读系统权限库，无需 sudo）：

```bash
sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value,hex(csreq) from access where client='com.rustdesk2.app'"
codesign -d -r- /Applications/RUSTDESK2.0.app
```

### 解决

- Mac mini 上生成了只供本机使用的自签名代码签名证书 `RUSTDESK2.0 Local Code Signing`（SHA1 `641E411D390D76A5895C18DA22B0B6F7EABA9350`，有效期到 2036-12），放在专用钥匙串 `~/Library/Keychains/rustdesk2-codesign.keychain-db`，并加入用户钥匙串搜索列表；钥匙串密码和证书指纹在项目 `.tools/codesign/`（不进 git）。
- `res/installer/macos/build-rustdesk2.sh` 在未设置 `MACOS_CODESIGN_IDENTITY` 且 `.tools/codesign/identity` 存在时自动解锁该钥匙串并用它签名，同时设置 `MACOS_CODESIGN_RUNTIME=0`：自签名证书没有 Team ID，开启 Hardened Runtime 会因库校验拒绝加载内嵌框架（同上文 ad-hoc 的问题）。
- 签名后指定要求变为 `identifier "com.rustdesk2.app" and certificate leaf = H"641e…"`，与 cdhash 无关，之后重新编译不再丢授权。
- 切换签名后需要清掉旧记录并重新勾选一次：`tccutil reset Accessibility com.rustdesk2.app`、`tccutil reset ScreenCapture com.rustdesk2.app`，再在系统设置里给新版勾选辅助功能和屏幕录制。
- 正式发布仍用 Developer ID 身份（CI 传入 `MACOS_CODESIGN_IDENTITY`），行为不变。

其他 Mac 上没有 `.tools/codesign/` 时仍是 ad-hoc 签名，每次换装都要在系统设置里删掉 RUSTDESK2.0 再重新添加。
