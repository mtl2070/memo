# Offline smoke test. Run with pwsh -NoProfile -File .\test\install_android_release_test.ps1
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("Memo offline " + [guid]::NewGuid().ToString('N'))
$installer = Join-Path $root 'scripts\install-android-release.ps1'
$apk = Join-Path $root 'releases\Memo-1.0.7+8-arm64.apk'
$fakeTool = Join-Path $root 'fake-sdk.ps1'

# Only the copied installer runs. Never resolve a real SDK or use project releases.
function Get-Command {
    param($Name, $CommandType, $ErrorAction)
    if ($Name -notin 'adb.exe', 'aapt.exe') { throw "Unexpected lookup: $Name" }
    [pscustomobject]@{ Source = $fakeTool }
}
function Test-MemoInstall {
    param($Label, $Options, $Rows, $Reject = '', $Target = '', $Version = '1.0.7')
    $calls = [Collections.Generic.List[string]]::new()
    $failure = ''
    try { & $installer @Options *> $null } catch { $failure = $_.Exception.Message }
    $expected = if ($Target) { "-s|$Target|install|-r|$apk" } else { '' }
    if (($Reject -and $failure -notmatch $Reject) -or (!$Reject -and $failure) -or
        ($calls -join ';') -cne $expected) {
        throw "$Label failed. Error '$failure', calls '$calls'"
    }
    Write-Output "PASS $Label"
}

$paths = @{}
try {
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $installer))
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $apk))
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot '..\scripts\install-android-release.ps1') -Destination $installer
    [IO.File]::WriteAllText($apk, 'offline test fixture')
    [IO.File]::WriteAllText($fakeTool, @'
Set-Variable -Scope 1 -Name LASTEXITCODE -Value 0
if ($args[0] -eq 'dump') {
    "package: name='com.memo.memo_app' versionCode='8' versionName='$Version'"
    "native-code: 'arm64-v8a'"
} elseif ($args[0] -eq 'devices') {
    'List of devices attached'
    $Rows
} else {
    $calls.Add(($args -join '|'))
    'Success'
}
'@)
    foreach ($name in 'PATH','ANDROID_HOME','ANDROID_SDK_ROOT','LOCALAPPDATA') {
        $paths[$name] = [Environment]::GetEnvironmentVariable($name)
        [Environment]::SetEnvironmentVariable($name, $root)
    }
    $valid = @{ ApkPath = $apk; Sha256 = (Get-FileHash -LiteralPath $apk -Algorithm SHA256).Hash }
    $two = @('A device','B device')
    $chosen = $valid + @{ DeviceId = 'B' }
    Test-MemoInstall 'missing archive' @{} $two -Reject 'ApkPath'
    Test-MemoInstall 'wrong digest' @{ ApkPath = $apk; Sha256 = '0' * 64 } $two -Reject 'SHA-256'
    Test-MemoInstall 'wrong version' $valid $two -Version '1.0.6' -Reject 'aapt'
    Test-MemoInstall 'ambiguous devices' $valid $two -Reject 'DeviceId'
    Test-MemoInstall 'offline target' $chosen @('A device','B offline') -Reject 'DeviceId'
    Test-MemoInstall 'single device' $valid @('A device') -Target 'A'
    Test-MemoInstall 'explicit second device' $chosen $two -Target 'B'
} finally {
    foreach ($name in $paths.Keys) { [Environment]::SetEnvironmentVariable($name, $paths[$name]) }
    foreach ($file in $installer, $fakeTool, $apk) { [IO.File]::Delete($file) }
    foreach ($dir in (Split-Path -Parent $installer), (Split-Path -Parent $apk), $root) {
        if ([IO.Directory]::Exists($dir)) { [IO.Directory]::Delete($dir) }
    }
}
