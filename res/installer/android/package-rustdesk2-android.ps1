# Packages the arm64 Android APK on Windows from a prebuilt Rust library.
#
# The Rust library (librustdesk.so) is cross-compiled elsewhere (macOS or Linux, see
# build-rustdesk2-android.sh): libsodium and OpenSSL need a Unix make, which a plain
# Windows host does not have. This script does the Flutter/Gradle half, which is the
# slow part on small machines.
#
# Usage:
#   pwsh res/installer/android/package-rustdesk2-android.ps1 -RustLib D:\path\librustdesk.so
param(
    [Parameter(Mandatory = $true)][string]$RustLib,
    [string]$FlutterBat = "D:\flutter\bin\flutter.bat",
    [string]$AndroidSdk = $env:ANDROID_HOME,
    [string]$NdkVersion = "28.2.13676358",
    # Reuse one keystore across machines so a new APK installs over the previous one.
    [string]$Keystore = ""
)
$ErrorActionPreference = "Stop"
$repo = (Resolve-Path "$PSScriptRoot\..\..\..").Path
Set-Location $repo

function Step($text) { Write-Host ("=== {0} {1}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $text) }
function Run($exe, [string[]]$arguments) {
    & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "$exe $($arguments -join ' ') failed with exit code $LASTEXITCODE" }
}

$ndk = Join-Path $AndroidSdk "ndk\$NdkVersion"
$libcxx = Join-Path $ndk "toolchains\llvm\prebuilt\windows-x86_64\sysroot\usr\lib\aarch64-linux-android\libc++_shared.so"
foreach ($need in $RustLib, $FlutterBat, $libcxx) {
    if (-not (Test-Path $need)) { throw "Missing $need" }
}

Step "native libraries"
$jni = Join-Path $repo "flutter\android\app\src\main\jniLibs\arm64-v8a"
New-Item -ItemType Directory -Force $jni | Out-Null
Copy-Item $RustLib (Join-Path $jni "librustdesk.so") -Force
Copy-Item $libcxx $jni -Force

if (-not $Keystore) { $Keystore = Join-Path $repo ".tools\android-debug.keystore" }
if (-not (Test-Path $Keystore)) {
    Step "debug keystore"
    New-Item -ItemType Directory -Force (Split-Path $Keystore) | Out-Null
    Run "keytool" @("-genkeypair", "-keystore", $Keystore, "-storepass", "android", "-keypass", "android",
        "-alias", "androiddebugkey", "-keyalg", "RSA", "-keysize", "2048", "-validity", "10000",
        "-dname", "CN=Android Debug,O=Android,C=US")
}
$utf8 = New-Object System.Text.UTF8Encoding($false)
$keyProps = "storePassword=android`nkeyPassword=android`nkeyAlias=androiddebugkey`nstoreFile=$($Keystore -replace '\\', '/')`n"
[IO.File]::WriteAllText((Join-Path $repo "flutter\android\key.properties"), $keyProps, $utf8)

Step "flutter apk"
Set-Location (Join-Path $repo "flutter")
# The project pins plugin versions that still use Flutter's removed v1 Android embedding
# (fine for desktop builds). Override them for this Android build only, then put the
# tracked files back so desktop builds are unaffected. Flutter's migrator and the larger
# Gradle heap below also touch tracked Gradle files.
$restoreDir = Join-Path $repo "build_logs\android-restore"
New-Item -ItemType Directory -Force $restoreDir | Out-Null
$tracked = @{
    "pubspec.lock"              = "pubspec.lock"
    "android\app\build.gradle"  = "build.gradle"
    "android\gradle.properties" = "gradle.properties"
}
foreach ($entry in $tracked.GetEnumerator()) { Copy-Item $entry.Key (Join-Path $restoreDir $entry.Value) -Force }
try {
    # The default 1 GB heap runs out while Jetifier transforms the Flutter engine jar.
    $gradleProps = Get-Content "android\gradle.properties" -Raw
    $gradleProps = $gradleProps -replace "org\.gradle\.jvmargs=.*", "org.gradle.jvmargs=-Xmx4g -XX:MaxMetaspaceSize=1g"
    [IO.File]::WriteAllText((Join-Path (Get-Location) "android\gradle.properties"), $gradleProps, $utf8)

    # uni_links (git) only lacks the v1 `registerWith`; its v2 registration is intact.
    Run $FlutterBat @("pub", "get")
    $pubCache = if ($env:PUB_CACHE) { $env:PUB_CACHE } else { Join-Path $env:LOCALAPPDATA "Pub\Cache" }
    $uniLinks = Get-ChildItem (Join-Path $pubCache "git") -Directory -Filter "uni_links-*" |
        Where-Object { Test-Path (Join-Path $_.FullName "uni_links\android") } | Select-Object -First 1
    if (-not $uniLinks) { throw "uni_links not found in $pubCache\git" }
    $patched = Join-Path $repo "build_logs\android-patches\uni_links"
    if (Test-Path $patched) { Remove-Item $patched -Recurse -Force }
    New-Item -ItemType Directory -Force (Split-Path $patched) | Out-Null
    Copy-Item (Join-Path $uniLinks.FullName "uni_links") $patched -Recurse
    $plugin = Join-Path $patched "android\src\main\java\name\avioli\unilinks\UniLinksPlugin.java"
    $java = [IO.File]::ReadAllText($plugin) -replace "`r`n", "`n"
    $stripped = [regex]::Replace($java,
        "\n    /\*\* Plugin registration\. \*/\n    public static void registerWith\(.*?\n    }\n", "`n",
        [Text.RegularExpressions.RegexOptions]::Singleline)
    if ($stripped -eq $java) { throw "registerWith not found in $plugin" }
    [IO.File]::WriteAllText($plugin, $stripped, $utf8)

    $overrides = @"
dependency_overrides:
  intl: ^0.19.0
  flutter_plugin_android_lifecycle: 2.0.34
  file_picker: 8.0.7
  sqflite: 2.3.3+2
  uni_links:
    path: ../build_logs/android-patches/uni_links
"@
    [IO.File]::WriteAllText((Join-Path (Get-Location) "pubspec_overrides.yaml"), $overrides + "`n", $utf8)
    Run $FlutterBat @("pub", "get")
    Run $FlutterBat @("build", "apk", "--release", "--target-platform", "android-arm64", "--split-per-abi")
    Get-ChildItem "build\app\outputs\flutter-apk" | Format-Table Name, Length
}
finally {
    foreach ($entry in $tracked.GetEnumerator()) { Copy-Item (Join-Path $restoreDir $entry.Value) $entry.Key -Force }
    Remove-Item "pubspec_overrides.yaml" -ErrorAction SilentlyContinue
}
Step "DONE"
