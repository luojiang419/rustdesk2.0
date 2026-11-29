param([Parameter(Mandatory = $true)][string]$SessionPath)
$ErrorActionPreference = 'Stop'
$session = Get-Content -LiteralPath $SessionPath -Raw -Encoding UTF8 | ConvertFrom-Json
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Save-Result($status, $message, $newPid = 0) {
    $result = @{ version = $session.version; status = $status; message = $message; root = $session.root; pid = $newPid; time = (Get-Date -Format o) }
    [System.IO.File]::WriteAllText($session.result, ($result | ConvertTo-Json), $utf8)
}
try {
    Save-Result 'installing' '正在校验更新包'
    if ((Get-Item -LiteralPath $session.package).Length -ne $session.size -or
        (Get-FileHash -LiteralPath $session.package -Algorithm SHA256).Hash -ne $session.sha256) {
        throw '更新包大小或 SHA-256 校验失败'
    }
    $old = Get-Process -Id $session.oldPid -ErrorAction SilentlyContinue
    if ($old) { Wait-Process -Id $session.oldPid -Timeout 120 }
    $appExe = Join-Path $session.root $session.exe
    if ($session.kind -eq 'msi') {
        $installerLog = Join-Path (Split-Path -Parent $SessionPath) ('install-' + $session.version + '.log')
        $arguments = '/i "' + $session.package + '" /passive /norestart /l*v "' + $installerLog + '"'
        $installer = Start-Process -FilePath msiexec.exe -ArgumentList $arguments -Verb RunAs -Wait -PassThru
        if ($installer.ExitCode -notin @(0, 3010)) { throw ('安装更新失败：' + $installer.ExitCode + '；日志：' + $installerLog) }
    } else {
        $expanded = Join-Path (Split-Path -Parent $SessionPath) ('expanded-' + $session.version)
        Expand-Archive -LiteralPath $session.package -DestinationPath $expanded -Force
        # 只关闭当前目录的后台进程，其他 RustDesk 安装与服务不受影响。
        Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -eq $appExe } | ForEach-Object {
            Stop-Process -Id $_.ProcessId -Force
        }
        Get-ChildItem -LiteralPath $expanded | Copy-Item -Destination $session.root -Recurse -Force
    }
    $process = Start-Process -FilePath $appExe -WorkingDirectory $session.root -PassThru
    Save-Result 'success' '更新完成，已重新启动' $process.Id
} catch {
    Save-Result 'error' $_.Exception.Message
    exit 1
}
