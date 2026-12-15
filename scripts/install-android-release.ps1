# Install one verified Memo archive without rebuilding it.
[CmdletBinding(PositionalBinding = $false)]
param(
    [string]$ApkPath,
    [Alias('ExpectedSha256')][string]$Sha256,
    [string]$DeviceId
)

$ErrorActionPreference = 'Stop'
if (!$ApkPath -or $Sha256 -notmatch '^[0-9a-fA-F]{64}$') {
    throw '请提供 -ApkPath 和归档时记录的 64 位 -Sha256。用法见 README.md。'
}

$folder = Get-Item -LiteralPath (Join-Path $PSScriptRoot '..\releases')
$apk = Get-Item -LiteralPath $ApkPath
if ($apk -isnot [IO.FileInfo] -or $apk.DirectoryName -ne $folder.FullName -or
    (($apk.Attributes -bor $folder.Attributes) -band [IO.FileAttributes]::ReparsePoint) -or
    $apk.Name -cnotmatch '^Memo-(?<version>\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?)\+(?<code>[1-9]\d*)-arm64(?:-\d{8}-\d{6,9})?\.apk$') {
    throw '仅接受本项目 releases 目录内的 Memo 正式 arm64 归档 APK。'
}
$package = "package: name='com.memo.memo_app' versionCode='$($Matches.code)' versionName='$($Matches.version)'"

# Keep the same file open for reading until adb has finished with it.
$stream = [IO.File]::OpenRead($apk.FullName)
try {
    if ((Get-FileHash -InputStream $stream -Algorithm SHA256).Hash -ne $Sha256) {
        throw 'SHA-256 与归档记录不符。请检查 APK 路径和交付时记录的哈希。'
    }

    $adb = (Get-Command adb.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    $aapt = (Get-Command aapt.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    $sdks = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT, "$env:LOCALAPPDATA\Android\Sdk")
    if ($adb) { $sdks += Split-Path -Parent (Split-Path -Parent $adb) }
    foreach ($sdk in $sdks) {
        if ($adb -and $aapt) { break }
        if (!$sdk) { continue }
        $candidate = Join-Path $sdk 'platform-tools\adb.exe'
        if (!$adb -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { $adb = $candidate }
        if (!$aapt) {
            $aapt = Get-ChildItem -LiteralPath (Join-Path $sdk 'build-tools') -Directory -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
                Sort-Object { [version]$_.Name } -Descending |
                ForEach-Object { Join-Path $_.FullName 'aapt.exe' } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        }
    }
    if (!$adb -or !$aapt) { throw '未找到 adb.exe 或 aapt.exe。请检查 Android SDK 的 platform-tools、build-tools 和 ANDROID_HOME。' }

    $badging = @(& $aapt dump badging $apk.FullName)
    if ($LASTEXITCODE -ne 0 -or !$badging.Count -or
        !$badging[0].StartsWith($package, [StringComparison]::Ordinal) -or
        $badging -cnotcontains "native-code: 'arm64-v8a'" -or $badging -match '^application-debuggable') {
        throw 'aapt 未能确认该 APK 的 Memo 包名、版本号、正式版标记或 arm64 架构。'
    }

    $rows = @(& $adb devices)
    if ($LASTEXITCODE -ne 0 -or $rows -notcontains 'List of devices attached') {
        throw 'adb devices 查询失败。'
    }
    $devices = @(foreach ($row in $rows) {
        if (!$row.Trim() -or $row -eq 'List of devices attached') { continue }
        if ($row -notmatch '^(\S+)\s+(\S+)\s*$') { throw 'adb devices 返回了无法识别的设备记录。' }
        [pscustomobject]@{ Id = $Matches[1]; State = $Matches[2] }
    })
    if ($PSBoundParameters.ContainsKey('DeviceId')) {
        $devices = @($devices | Where-Object { $_.Id -ceq $DeviceId })
    }
    if ($devices.Count -ne 1 -or $devices[0].State -cne 'device') {
        throw '请用 adb devices 核对设备。多台时必须指定 -DeviceId，目标须唯一、在线且已授权。'
    }
    $serial = $devices[0].Id
    Write-Host "正在将 $($apk.Name) 覆盖安装到 $serial"
    $result = @(& $adb -s $serial install -r $apk.FullName)
    if ($LASTEXITCODE -ne 0 -or $result -notcontains 'Success') {
        throw "adb 未确认安装成功。$($result -join ' ')"
    }
    Write-Host '安装完成。' -ForegroundColor Green
} finally {
    $stream.Dispose()
}
