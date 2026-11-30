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

未提供 DLL 路径时此项默认跳过。该测试检查本机监听与生命周期，不代表完成了远端认证及数据转发联机验收。
