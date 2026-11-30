# TCP 隧道主窗口统一管理

[CODEX_LONG_TASK_CONTINUE_V3]

## 当前状态

- 状态：已实现并验证，便携验收包已生成。
- 下一步：使用验收包验证实际远端环境；如需正式发布，另行按版本发布流程处理。
- TODO：本次开发无剩余项。实际远端认证及数据转发联机验收待具备测试设备后进行。
- 最近验证：Flutter 最终全套 216 通过、3 跳过（包含默认跳过的原生专项）；原生专项单独启用执行 1 通过；专项界面与会话测试 6 通过；Windows 最终 Release 构建通过；压缩包全部 91 文件与 Release SHA256 一致。
- 分支：`feature/tcp-tunnel-main-tab`；基线 `a70e0d4ec`；提交标题 `feat: manage TCP tunnels in the main window`，仅本地提交。
- Git 同步：2026-11-30 首次检查已将原功能分支推送至 `github-publish`；本任务完成后仅本地提交。
- 阻塞：无。原 MSI 文件改动和未跟踪备份、构建日志保留。

## 目标与验收

- 主窗口顶部新增不可误关的“TCP隧道”标签，统一添加远端设备及其多条端口转发。
- 原 TCP 入口（设备菜单、连接调用和 URI）进入该页面，同一设备复用会话；RDP 保持既有流程。
- 会话独立于页面切换，切到主页、设置、其他设备或隐藏主窗口后继续监听。显式停止释放端口，保留转发配置以便重新启动。
- 保存设备及启停状态，重启恢复启用的设备，不另存明文密码；认证复用原流程。
- 专项测试覆盖去重、切换、停止/重启、恢复和认证取消的会话定位；完成实际 Windows 构建与界面检查。

## 关键发现

- `PortForwardPage` 原来在 `dispose` 关闭 FFI，独立窗口关闭会停止全部隧道。
- 原生 `io_loop` 自动加载设备的 `port_forwards`，无需改动转发协议。
- 主窗口隐藏会触发 `onActiveWindowChanged` 的退出逻辑，需要让运行中的隧道保持主进程。
- 认证取消原来关闭当前全局标签；嵌入后必须按 `sessionId` 关闭对应隧道，避免误关主页或设置。

## 实现与验证记录

- `tcp_tunnel_model.dart` 持有独立 FFI 会话；设备去重、启停、移除与启停状态持久化。保存设备、强制中继和启停标记，不另存密码或连接令牌。
- `tcp_tunnel_page.dart` 提供设备输入、横向设备选择、启停和端口规则管理。复用 `PortForwardPage`，托管模式下页面销毁不关闭 FFI。
- `desktop_tab_page.dart` 顶部显示主页、设置、TCP 隧道；TCP 标签不可关闭，设置仍遵循禁用设置的配置。
- `newPortForward` 的非 RDP 分支进入主窗口，因此设备菜单、通用连接、跨窗口调用和 URI 复用统一入口；RDP 使用原窗口。
- 认证、2FA、等待接受和重连取消通过 `sessionId` 定位对应设备；主窗口普通标签不会被连接关闭回调删除。隐藏窗口退出检查保留启用的隧道。
- 真实内核测试验证本机端口创建、后台保留、停止释放、重新启动时读取已保存规则；使用测试专属设备，已清理测试配置。未进行真实远端认证和数据转发联机验收。
- 实际打开首轮构建，确认管理页面与添加设备入口。发现 TCP 标签翻译键大小写不符后已修正为现有 `TCP tunneling` 键。验证窗口出现人工输入后停止自动操作，未继续竞争控制。
- 最终静态检查退出码 0（禁用已有 warning/info 的失败退出）；64 条既有提示，只有一项 `dart:math` 未使用警告，其余为弃用/风格提示；无错误，新模型、页面和测试无新增提示。
- FRB 测试探针等待流取消导致超时，按生产关闭事件行为修正后原生专项通过，详见 `避坑指南/Flutter原生隧道测试与FRB关闭事件.md`。

## 交付

- 便携验收目录：`dist/RUSTDESK2.0-tcp-tunnel-preview/`，启动 `RUSTDESK2.0.exe`。
- ZIP：`dist/RUSTDESK2.0-tcp-tunnel-preview.zip`，33,300,077 字节；SHA256 `800391B968083CD8BEB05E13A0B287789EA696C75DEA2AFD2CBEF68224C289D5`。
- 普通开发保持正式版本号 1.5.5，未发布更新通道、未覆盖原安装版或 MSI。
- 证据：`build_logs/tcp-tunnel-{tests,native-final,regression-final,analyze-final,build-final}.log` 与 `build_logs/tcp-tunnel-package-verification.json`，构建日志和产物不提交。
