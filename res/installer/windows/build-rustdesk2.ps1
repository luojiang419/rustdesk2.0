param([switch]$SkipClientBuild)

$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot '../../..')).Path
$releaseDir = Join-Path $projectRoot 'flutter/build/windows/x64/runner/Release'
$stageRoot = Join-Path $projectRoot ('build/windows-installer/' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$payloadDir = Join-Path $stageRoot 'payload'
$msiDir = Join-Path $stageRoot 'msi'
$outputDir = Join-Path $projectRoot 'dist'
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$msbuild = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild -find 'MSBuild/Current/Bin/MSBuild.exe'

Push-Location $projectRoot
try {
    if (-not $SkipClientBuild) {
        & cargo build --locked --features flutter --lib --release
        if ($LASTEXITCODE -ne 0) { throw 'Rust Release 编译失败。' }
        $flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
        if (-not $flutter) { $flutter = 'D:\flutter\bin\flutter.bat' }
        Push-Location (Join-Path $projectRoot 'flutter')
        try {
            & $flutter build windows --release --no-pub
            if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows Release 编译失败。' }
        } finally { Pop-Location }
    }

    $version = (Get-Item (Join-Path $releaseDir 'RUSTDESK2.0.exe')).VersionInfo.FileVersion.Split('+')[0]
    New-Item -ItemType Directory -Path $payloadDir, $msiDir, $outputDir -Force | Out-Null
    Copy-Item -Path (Join-Path $releaseDir '*') -Destination $payloadDir -Recurse
    $displayArchive = Join-Path $stageRoot 'usbmmidd_v2.zip'
    Invoke-WebRequest 'https://github.com/rustdesk-org/rdev/releases/download/usbmmidd_v2/usbmmidd_v2.zip' -OutFile $displayArchive
    if ((Get-FileHash -LiteralPath $displayArchive -Algorithm SHA256).Hash -ne '629B51E9944762BAE73948171C65D09A79595CF4C771A82EBC003FBBA5B24F51') {
        throw 'Amyuni 虚拟显示驱动包校验失败。'
    }
    $displayExtract = Join-Path $stageRoot 'virtual-display'
    Expand-Archive -LiteralPath $displayArchive -DestinationPath $displayExtract
    $displayPayload = Join-Path $payloadDir 'usbmmidd_v2'
    New-Item -ItemType Directory -Path $displayPayload -Force | Out-Null
    foreach ($entry in @('License.txt', 'usbmmIdd.inf', 'usbmmidd.cat', 'x64')) {
        Copy-Item -LiteralPath (Join-Path $displayExtract "usbmmidd_v2/$entry") -Destination $displayPayload -Recurse -Force
    }
    $msiSource = Join-Path $projectRoot 'res/msi'
    & robocopy $msiSource $msiDir /E /XD bin obj .vs packages (Join-Path $msiSource 'x64') (Join-Path $msiSource 'CustomActions/x64') /NFL /NDL /NJH /NJS
    if ($LASTEXITCODE -ge 8) { throw 'MSI 源码复制失败。' }
    Copy-Item -LiteralPath (Join-Path $projectRoot 'res/icon.ico') -Destination (Join-Path $stageRoot 'icon.ico')

    foreach ($package in @('WixToolset.DUtil', 'WixToolset.WcaUtil')) {
        $packageId = $package.ToLowerInvariant()
        $archivePath = Join-Path $stageRoot "$package.4.0.5.zip"
        Invoke-WebRequest "https://api.nuget.org/v3-flatcontainer/$packageId/4.0.5/$packageId.4.0.5.nupkg" -OutFile $archivePath
        Expand-Archive -LiteralPath $archivePath -DestinationPath (Join-Path $msiDir "packages/$package.4.0.5")
    }

    $driverBase = 'https://github.com/rustdesk/hbb_common/releases/download/driver'
    Invoke-WebRequest "$driverBase/sha256sums" -OutFile (Join-Path $stageRoot 'sha256sums')
    foreach ($archive in @('rustdesk_printer_driver_v4-1.4.zip', 'printer_driver_adapter.zip')) {
        $archivePath = Join-Path $stageRoot $archive
        Invoke-WebRequest "$driverBase/$archive" -OutFile $archivePath
        $hashLine = Get-Content (Join-Path $stageRoot 'sha256sums') | Where-Object { $_.EndsWith("*$archive") }
        $expectedHash = $hashLine.Split(' ')[0]
        if ((Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash -ne $expectedHash) {
            throw "上游打印组件校验失败：$archive"
        }
        Expand-Archive -LiteralPath $archivePath -DestinationPath (Join-Path $stageRoot 'printer') -Force
    }
    New-Item -ItemType Directory -Path (Join-Path $payloadDir 'drivers') -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $stageRoot 'printer/rustdesk_printer_driver_v4-1.4') -Destination (Join-Path $payloadDir 'drivers/RustDeskPrinterDriver') -Recurse
    Copy-Item -LiteralPath (Join-Path $stageRoot 'printer/printer_driver_adapter.dll') -Destination $payloadDir

    Push-Location $msiDir
    try {
        & python ./preprocess.py --dist-dir $payloadDir --app-name RUSTDESK2.0 --version $version --manufacturer 'RUSTDESK2.0 Project' --custom
        if ($LASTEXITCODE -ne 0) { throw 'MSI 预处理失败。' }
        & $msbuild ./msi.sln /restore /p:RestorePackagesConfig=true /p:Configuration=Release /p:Platform=x64 /m /verbosity:minimal
        if ($LASTEXITCODE -ne 0) { throw 'MSI 编译失败。' }
    } finally { Pop-Location }

    $packageName = "RUSTDESK2.0-$version-windows-x64"
    $msiPath = Join-Path $outputDir "$packageName.msi"
    $zipPath = Join-Path $outputDir "$packageName-portable.zip"
    Copy-Item -LiteralPath (Join-Path $msiDir 'Package/bin/x64/Release/en-US/Package.msi') -Destination $msiPath -Force
    Compress-Archive -Path (Join-Path $payloadDir '*') -DestinationPath $zipPath -CompressionLevel Optimal -Force
    Get-FileHash -LiteralPath $msiPath, $zipPath -Algorithm SHA256 | ForEach-Object {
        "$($_.Hash) *$(Split-Path -Leaf $_.Path)"
    } | Set-Content -LiteralPath (Join-Path $outputDir "$packageName-sha256.txt") -Encoding ascii
    & python ./scripts/modelscope_update.py manifest --dist $outputDir --version $version
    if ($LASTEXITCODE -ne 0) { throw '更新清单生成失败。' }
    Write-Output "安装包：$msiPath"
    Write-Output "便携包：$zipPath"
    Write-Output "构建目录：$stageRoot"
} finally { Pop-Location }
