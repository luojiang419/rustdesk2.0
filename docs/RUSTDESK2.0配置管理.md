# RUSTDESK2.0 配置管理

在“设置 → 网络 → ID/中继服务器”中，底部始终显示“添加”“导入服务器配置”“导出”“关闭”，空列表时也可以使用。

“添加”打开名称、ID 服务器、中继服务器、API 服务器和 Key 编辑窗口，保存后生成服务器卡片。点击卡片星标选择首选服务器。

“导入服务器配置”支持直接粘贴文本、点击“粘贴”读取剪贴板，或点击“打开”选择 `.json`、`.txt`、`.md` 文件。载入内容后，点击弹窗底部的“导入服务器配置”保存。

支持三种格式：

1. RustDesk 共享配置字符串，以及包含 `host`、`relay`、`api`、`key` 的原版配置 JSON。
2. 单个服务器对象或多个服务器组成的 JSON 数组，例如：

```json
[
  {
    "name": "主服务器",
    "idServer": "id.example.test",
    "relayServer": "relay.example.test",
    "apiServer": "https://api.example.test",
    "key": "YOUR_SERVER_PUBLIC_KEY",
    "enabled": true,
    "preferred": true
  }
]
```

3. 原有地址与 Key 成对排列的文本，支持半角及全角冒号：

```text
id.example.test
key：YOUR_SERVER_PUBLIC_KEY

backup.example.test
key:YOUR_BACKUP_SERVER_PUBLIC_KEY
```

导入会合并已有服务器：新地址追加为卡片；相同地址更新对应内容，保留原卡片标识和首选状态；其他服务器继续保留。解析失败时显示配置错误，不保存空列表。

“导出”展示完整服务器列表的 JSON，可点击“复制到剪贴板”，或点击“保存”选择 JSON 文件路径。导出包含名称、ID/中继/API 地址、Key、启用和首选状态，可通过“导入服务器配置”重新载入。

窗口左上角固定显示 `RUSTDESK2.0`，不附加版本号。

正式开发项目和 Windows 软件名称为 `RUSTDESK2.0`，可执行文件为 `RUSTDESK2.0.exe`，运行配置与原版 `RustDesk` 分开存储。更名前的 vntcrustdesk 配置目录仍保留，不自动读取开发者机器上的固定文档路径。


## 自定义连接码

“设置永久密码”支持任意非空数字或文本，例如 `1`、`123456`、`abc`、`连接码`。无需混合大小写、数字或符号，也没有最短长度要求和强度校验。两次输入必须完全相同，首尾空格会作为连接码的一部分保留，连接时也需原样输入。移除连接码继续使用原有“移除”按钮。
