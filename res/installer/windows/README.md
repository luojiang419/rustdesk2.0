# Windows 安装包构建

在仓库根目录使用 PowerShell 7 运行：

```powershell
./res/installer/windows/build-rustdesk2.ps1
```

脚本先编译 Rust 和 Flutter Windows Release，再在 `build/windows-installer/时间戳/` 中生成原生 MSI 和便携 ZIP，输出到 `dist/`。已有客户端构建通过且源码未改动时，可传入 `-SkipClientBuild` 只打包。

构建使用当前 `RUSTDESK2.0.exe` 的版本号，以正式名称生成独立的 UpgradeCode，保留上游服务管理、安装状态注册表和卸载流程。原 `res/msi/` 中的生成草稿不会被预处理器覆盖，旧 `rustdesk2.0.iss` 不用于此 MSI 安装包。

前提：Rust/MSVC、Flutter、Python、Visual Studio 2022 MSBuild，以及已有的项目依赖和 Flutter Rust Bridge 1.80.1 生成文件。构建按项目依赖使用 WiX 4.0.5，并从 NuGet 恢复原生工具库；打印适配 DLL 和驱动来自上游 driver release，按上游发布的 SHA256 校验后加入安装包。首次构建需要联网。

Windows 无线副屏使用 Amyuni Technologies Inc. 的 USB Mobile Monitor 虚拟显示驱动。构建下载并校验驱动包，随包保留原始 `usbmmidd_v2/License.txt`。无线副屏主机需要 Windows 10 2004 或更新版本，使用 MSI 安装后由 `RUSTDESK2.0` 服务加载驱动。[上游驱动发布页](https://github.com/rustdesk-org/rdev/releases/tag/usbmmidd_v2)

输出：

- `RUSTDESK2.0-版本-windows-x64.msi`
- `RUSTDESK2.0-版本-windows-x64-portable.zip`
- `RUSTDESK2.0-版本-windows-x64-sha256.txt`

预处理回归验证：

```powershell
python -m unittest discover -s res/msi -p test_preprocess.py
```

完整版本适配、构建和安装包载荷核验结果记录在 `开发任务/19-原项目最新源码合并适配.md`。


## 魔塔更新发布

构建同时生成 `dist/latest.json`，包含安装版 MSI、便携 ZIP 的固定版本 URL、大小、SHA-256 和 `release-notes.md` 中的说明。

```powershell
python scripts/modelscope_update.py publish --dist dist
```

发布前需安装 ModelScope Python SDK 并完成 CLI 登录。首次建仓可加 `--create-repo`。使用本机已登录的魔塔账号 `jiangjiang419`，凭证不写入源码或安装包。发布入口会核对本地包，上传固定版本资产并完整匿名回下载校验，最后更新 `updates/latest.json`；同版本资产内容不同则不覆盖，须发布新版本。

独立仓库：`jiangjiang419/rustdesk2-updates`。客户端在“设置 → 软件更新”中提供版本检查、说明、下载进度和安装确认；启动及每六小时按“启动时检查更新”开关查询。安装版通过 MSI 更新，便携版替换当前目录，完成后自动启动。Windows 不再读取原版 RustDesk 的更新通道。

更新实现参考 minimax 工作台的 `updater.rs`、`updater_session.rs` 和 `publish_modelscope_update.ps1`，保留完整安装包大小/SHA-256 校验、固定已选版本及先验包后发布 latest 的顺序。
