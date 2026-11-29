# Windows 安装包构建

在仓库根目录运行：

```powershell
./res/installer/windows/build-vntcrustdesk.ps1
```

脚本先编译 Rust 和 Flutter Windows Release，再在 `build/windows-installer/时间戳/` 中生成原生 MSI 和便携 ZIP，输出到 `dist/`。已有客户端构建通过且源码未改动时，可传入 `-SkipClientBuild` 只打包。

构建使用当前 `vntcrustdesk.exe` 的版本号，保留基于 `vntcrustdesk.exe` 生成的 UpgradeCode、上游服务管理、安装状态注册表和卸载流程。原 `res/msi/` 中的生成草稿不会被预处理器覆盖，旧 `rustdesk2.0.iss` 不用于此品牌的安装包。

前提：Rust/MSVC、Flutter、Python、Visual Studio 2022 MSBuild，以及已有的项目依赖和 Flutter Rust Bridge 1.80.1 生成文件。构建按项目依赖使用 WiX 4.0.5，并从 NuGet 恢复原生工具库；打印适配 DLL 和驱动来自上游 driver release，按上游发布的 SHA256 校验后加入安装包。首次构建需要联网。

输出：

- `vntcrustdesk-版本-windows-x64.msi`
- `vntcrustdesk-版本-windows-x64-portable.zip`
- `vntcrustdesk-版本-windows-x64-sha256.txt`

预处理回归验证：

```powershell
python -m unittest discover -s res/msi -p test_preprocess.py
```

完整版本适配、构建和安装包载荷核验结果记录在 `开发任务/19-原项目最新源码合并适配.md`。
