# Flutter 原生隧道测试与 FRB 关闭事件

## 表现与根因

原生监听测试已经收到 `sessionClose` 返回，但额外等待 `StreamSubscription.cancel()` 会超时。当前 FRB 1.x 桥接中的 `sessionStart` 流发送 `EventToUI::Event("close")`，并没有关闭整个流；生产 FFI 也是收到此事件后设置 `closed`，不等待流取消。

## 处理与验证

- 原生测试复用生产关闭流程，等待 `sessionClose` 后以端口释放作为结束依据。
- `flutter/test/native/tcp_tunnel_listener_test.dart` 通过真实 Release 内核验证监听、后台保留、停止释放和规则恢复。
- 测试使用唯一设备名，结束后删除该测试设备配置；管理页偏好由内存替身保存，不修改用户的设备列表。
- 首轮测试探针错误地等待流取消，修正探针后通过；未修改生产桥接或原生转发实现。

在仓库 `flutter` 目录执行（先构建客户端内核）：

```powershell
$env:RUSTDESK_TUNNEL_NATIVE_DLL = 'F:\app\rustdesk\flutter\build\windows\x64\runner\Release\librustdesk.dll'
$env:PATH = 'F:\app\rustdesk\flutter\build\windows\x64\runner\Release;' + $env:PATH
& D:\flutter\bin\flutter.bat test --no-pub test/native/tcp_tunnel_listener_test.dart
```

macOS 在仓库根目录使用本机 Release 动态库执行，环境变量沿用原名。使用隔离入口，避免原生内核把测试设备写为用户最近连接 ID：

```bash
bash res/installer/macos/test-native-tunnel.sh
```

macOS 的端口占用错误码是 `48`，Windows 为 `10048`，探针按系统判断。入口给测试进程单独设置临时 HOME，保留原 Pub 缓存路径；结束后清理临时目录。2026-11-30 已在 macOS 14.8.9 / Flutter 3.44.2 实测通过。

直接运行 Dart 测试且未提供动态库路径时默认跳过。该测试检查本机监听与生命周期，不代表完成了远端认证及数据转发联机验收。
