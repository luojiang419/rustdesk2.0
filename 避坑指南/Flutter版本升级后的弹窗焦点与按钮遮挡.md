# Flutter 版本升级后的弹窗焦点与按钮遮挡

验证环境：2026-11-29，Flutter 3.38.8 / Dart 3.10.7，Windows，RustDesk 上游 1.5.3。

## 弹窗重新聚焦后全选文字

- 表现：桌面弹窗中输入一个字符，焦点离开再回来后字符被全选，继续输入会覆盖前文；上游 `dialog_text_field_focus_test.dart` 的三个桌面平台变体失败。
- 根因：本机 Flutter 3.38 已有重新聚焦默认全选行为，上游将对应兼容改动放在 Flutter 3.44 CI 补丁脚本中，直接合并源码没有应用该参数。
- 处理：仅为 `DialogTextField` 的 `TextField` 添加 `selectAllOnFocus: isDesktop ? false : null`。
- 验证：Flutter 全套回归通过，桌面三个变体恢复。

## 多服务器弹窗的添加按钮不可见

- 表现：800×600 左右的窗口中，服务器空列表显示正常，但右下角“添加”按钮被弹窗滚动区域裁掉。
- 根因：列表内容固定为桌面 460 高，而标题、内边距和底部关闭按钮进一步占用可用窗口高度；列表内部定位按钮落在不可见区。
- 处理：将该列表高度限制在窗口高度的 60% 内，同时保留原桌面 460 / 移动端 420 的上限，不修改公共弹窗结构。
- 验证：新增真实服务器弹窗的 `FloatingActionButton.hitTestable()` 回归，修改前失败、修改后通过；Flutter 全套 188 通过、2 跳过；Release 程序实际打开弹窗，确认添加按钮可见且能进入编辑表单。


## Windows 客户端更名后安装前缀仍指向旧程序

- 表现：修改 CMake 项目和 exe 品牌后，首次构建仍尝试从旧 vntcrustdesk 安装前缀复制文件，出现路径不存在错误。
- 根因：`flutter/build/windows/x64/CMakeCache.txt` 保留了上一次生成时的安装前缀，与新 BINARY_OUTPUT_NAME 不一致。
- 处理：仅删除该生成缓存文件，重新运行 Flutter Windows Release 构建；不改业务源码。确认 Release 目录中只有新名称 exe，避免旧程序被打包。
- 验证：RUSTDESK2.0 Release 构建及后续增量构建通过，实际启动路径和标题正确，MSI/ZIP 98 个文件与构建载荷一致。

最新配置入口已迁到弹窗 actions 的“添加、导入服务器配置、导出、关闭”文字按钮。800×600 实际 widget 可点击性回归通过；最新 Flutter 全套 197 通过、2 跳过。
