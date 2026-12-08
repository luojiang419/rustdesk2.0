# Windows 预览中的连接码保存失败

- 表现：独立目录启动的预览能打开首页，编辑连接码时提示“远程码保存失败”。
- 根因：预览连接到了系统中已安装的 RUSTDESK2.0 被控后台。后台日志出现 `Rejected unauthorized connection on ipc channel due to executable mismatch`，对应的进程路径分别是预览目录和安装目录。
- 处理：涉及真实服务配置的验收使用安装目录的客户端。纯 Flutter 界面变更可先核对原生库和 Flutter 引擎，再替换安装目录的 `data/app.so` 并重启主界面。
- 验证：2026-12-08，安装版按原操作保存连接码后，LocalService 下的加密连接码文件更新时间增加，RUSTDESK2.0 后台服务保持运行。
