# macOS libsodium 构建自检等待与静态库复用

## 表现与证据

Intel macOS 14.8.9、Xcode 16.2、Rust 1.95.0 环境中，首次 Release 构建停在 `libsodium-sys 0.2.7` 的 `make check`。进程树中 `sodium_utils2` 持续等待；独立执行同一测试也在 20 秒后超时。

`sample` 栈停留在 `sodium_memzero → memset_s → _platform_bzero$VARIANT$Haswell`。等待的构建依赖副本使用 `-O0`，同一次构建中已完成的 Release 副本使用 `-O3`。Release 副本的 `test/default/test-suite.log` 显示全部 77 项通过，零跳过、零失败；其安装元数据为 `libsodium 1.0.18`，静态库架构为 `x86_64`。

尚未确定未优化副本等待的底层系统原因，不将本现象归为产品代码回归。

## 本次处理

使用 `libsodium-sys` 本身提供的 `SODIUM_LIB_DIR` 入口，复用已经通过全部自检的同版本 Release 静态库。先将其安装目录复制到任务工具目录，避免依赖临时 Cargo 输出路径：

```bash
ditto /已验证的libsodium输出/installed "$PWD/.tools/libsodium-1.0.18"
export SODIUM_LIB_DIR="$PWD/.tools/libsodium-1.0.18/lib"
bash res/installer/macos/build-rustdesk2.sh
```

本次验证过的原始路径保存在 `开发任务/23-macOS版本构建与运行验证.md`。使用该方式前应有对应静态库的版本、架构和完整自检结果，不能仅按缓存目录名称推定验证通过。

本次未修改 libsodium 源码、测试代码、算法、版本或内存保护选项。`SODIUM_LIB_DIR` 分支会输出“unknown libsodium version”提示；实际版本通过其 `libsodium.pc` 和测试日志确认。`SODIUM_LIB_DIR` 与 `SODIUM_USE_PKG_CONFIG` 是互斥的构建选项。

最终客户端编译和运行结果以任务 23 的最新验收记录为准。
