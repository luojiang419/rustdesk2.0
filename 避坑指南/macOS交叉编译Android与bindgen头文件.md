# macOS 上交叉编译 Android：bindgen 找不到 stdlib.h

## 现象（2026-12-05）

Intel macOS 14.8.9 上用 `cargo ndk --target aarch64-linux-android` 编译时，`kcp-sys` 的 build script 失败：

```
./kcp/ikcp.h:16:10: fatal error: 'stdlib.h' file not found
Unable to generate bindings: ClangDiagnostic(...)
```

## 原因

macOS 构建环境把 `LIBCLANG_PATH` 指向 Xcode 工具链（编 macOS 版需要）。bindgen 用 Xcode 的 libclang 解析 Android 目标的头文件时，没有 NDK 的 sysroot，找不到 C 标准库头。Linux CI 用系统 LLVM 且 cargo-ndk 环境不同，所以没遇到。

## 解法

编 Android 时改用 NDK 自带的 libclang，并给 bindgen 指定 sysroot（已写进 `res/installer/android/build-rustdesk2-android.sh`）：

```bash
NDK_LLVM="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/darwin-x86_64"
export LIBCLANG_PATH="$NDK_LLVM/lib"
export BINDGEN_EXTRA_CLANG_ARGS_aarch64_linux_android="--sysroot=$NDK_LLVM/sysroot"
```

编 macOS 版时仍用 Xcode 的 `LIBCLANG_PATH`，两者不要混在同一个 shell 里。

## 同类问题：libsodium 链接成 macOS 目标文件

`build_logs/env.sh` 里的 `SODIUM_LIB_DIR` 指向 macOS x86_64 的 libsodium（见 `macOS-libsodium构建自检等待与静态库复用.md`）。编 Android 时如果没清掉，`ld.lld` 会报 `archive member 'libsodium_la-*.o' is neither ET_REL nor LLVM bitcode` 并链接失败。构建脚本已在编 Android 前 `unset SODIUM_LIB_DIR`，让 libsodium-sys 为 Android 自行编译（交叉编译不跑 make check，不会卡在自检）。

## 另：Android 工具链位置

JDK 17、android-sdk（platform 36、build-tools 36.0.0、NDK 28.2.13676358；Gradle 另外自动装了 NDK 27.0.12077973）都装在项目 `.tools/` 下，构建脚本自己导出环境变量。vcpkg 的 arm64-android 依赖装在单独的 `.tools/vcpkg-android/installed`，由构建脚本按需安装（有二进制缓存时几秒）。

## 同类问题：装 Android 依赖后 macOS 编译报 `libavutil/attributes.h` 找不到（2026-12-05）

用 `flutter/build_android_deps.sh arm64-v8a` 往共用的 `.tools/vcpkg/installed` 装 Android 依赖时，vcpkg 清单模式会删除本次计划以外的包，`ffmpeg:x64-osx` 被删，macOS 版 `hwcodec` 随后编译失败。恢复：`.tools/vcpkg/vcpkg install --triplet x64-osx --x-install-root=.tools/vcpkg/installed`（命中 `~/.cache/vcpkg/archives` 二进制缓存，秒级）。以后 Android 依赖只装进 `.tools/vcpkg-android/installed`，编 Android 时让 `VCPKG_ROOT` 指向 `.tools/vcpkg-android`（hwcodec 只认 `$VCPKG_ROOT/installed`，不支持 `VCPKG_INSTALLED_ROOT`）。

## 同类问题：Flutter 3.44 下插件编译报 `PluginRegistry.Registrar` 找不到

Flutter 3.44 删除了 v1 embedding。项目为旧 Flutter 锁定的几个插件（file_picker 5.5.0、sqflite 2.2.0、flutter_plugin_android_lifecycle 2.0.17、git 版 uni_links）编 Android 时 `compileReleaseJavaWithJavac` 失败。处理方式见 `开发任务/24-无线副屏.md` 的“构建”一节（Windows 端记录在 `开发任务/28-无线副屏.md`）：仅 Android 构建期间覆盖依赖并恢复锁文件。

## 同类问题：Gradle `Java heap space`

`:app:mergeReleaseNativeLibs` 里 Jetifier 转换 Flutter 引擎 jar 时，项目 `gradle.properties` 的 `-Xmx1024M` 不够。没有改项目文件，而是在 Mac mini 的 `~/.gradle/gradle.properties` 设 `org.gradle.jvmargs=-Xmx4g -XX:MaxMetaspaceSize=1g`（用户级配置优先于项目配置）。

## 同类问题：切换 vcpkg 目录后链接仍查找旧路径

增量构建报 `ld.lld: error: unable to find library -lndk_compat`。Android 依赖已安装在独立目录，Cargo 仍沿用上次 build script 输出的共享目录链接路径。

`build.rs` 声明 `VCPKG_ROOT` 和 `VCPKG_INSTALLED_ROOT` 变更时重跑 Android 链接配置。APK 脚本显式使用独立的安装目录，先设置 `ANDROID_NDK_HOME` 再引用它，并只编译 APK 所用的 Rust 库。已从未配置 NDK 环境变量的 shell 重建 arm64 APK。
