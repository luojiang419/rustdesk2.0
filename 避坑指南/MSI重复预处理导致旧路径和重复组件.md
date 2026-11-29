# MSI 重复预处理导致旧路径和重复组件

验证环境：2026-11-29，Windows，WiX 4.0.5，RustDesk 上游 1.5.3。

- 表现：对已有生成内容的 MSI 模板再次运行 `preprocess.py`，WiX 报 WIX0091，提示 File、Component 和 ARP Property 重复；Includes.wxi 同时存在旧版本、旧机器 `G:` 路径与本次参数。
- 根因：`read_lines_and_start_index()` 读取了开始与结束标记，未清除中间原生成内容；调用方继续在开始标记后插入，区块不断叠加。模板初次为空时不暴露。
- 处理：读取标记后删除 `lines[index_start + 1:index_end]`，只替换该生成区块。使用独立构建目录预处理，避免把本机绝对路径和生成内容写回用户草稿。
- 回归：`python -m unittest discover -s res/msi -p test_preprocess.py`。覆盖连续生成时替换已移除的载荷文件、保留区块外静态组件，以及替换旧版本和旧路径。
- 结果：两项回归修改前失败、修改后通过；MSI 成功编译；管理解包退出码 0，98 个文件逐一 SHA256 与构建载荷一致，便携 ZIP 同样一致。
