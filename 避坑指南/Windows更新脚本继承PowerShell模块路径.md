# Windows 更新脚本无法加载 Get-FileHash

从 PowerShell 7 启动 Windows 客户端时，独立安装脚本有时会在旧进程退出后报错，`last-result.json` 记录无法识别 `Get-FileHash`。这一步发生在替换文件之前。

客户端用系统自带的 `powershell.exe` 执行安装脚本。若它从父进程继承 PowerShell 7 的 `PSModulePath`，Windows PowerShell 5.1 可能无法加载自身的校验模块。启动安装子进程时移除该环境变量，Windows PowerShell 会自行构造对应的模块路径。

隔离验收使用旧版原生客户端和新版界面，先复现错误，再清除继承的模块路径。真实便携包随后通过 SHA-256 校验，旧客户端退出，新客户端重启，更新目录的 98 个发行文件全部匹配。损坏包回归测试同时检查错误消息包含 SHA-256，避免把缺少校验命令当成正确拒绝损坏包。
