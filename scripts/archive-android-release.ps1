# Archive the signed arm64 build and retire releases by Android versionCode.
$ErrorActionPreference = 'Stop'
if ($PSVersionTable.PSEdition -eq 'Desktop') {
    # Gradle may inherit PowerShell 7's module path while launching Windows PowerShell.
    Import-Module (Join-Path $PSHOME 'Modules/Microsoft.PowerShell.Utility/Microsoft.PowerShell.Utility.psd1')
}
. (Join-Path $PSScriptRoot 'move-release-to-recycle-bin.ps1')

$root = Split-Path -Parent $PSScriptRoot
$outputs = Join-Path $root 'build/app/outputs'
$source = Join-Path $outputs 'flutter-apk/app-release.apk'
$gradle = Join-Path $outputs 'apk/release'
$metadata = Get-Content -LiteralPath (Join-Path $gradle 'output-metadata.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$elements = @($metadata.elements)
if ($metadata.applicationId -ne 'com.memo.memo_app' -or $metadata.variantName -ne 'release' -or $elements.Count -ne 1) {
    throw 'Expected one Memo release APK.'
}
$release = $elements[0]
$version = [string]$release.versionName
$code = [int]$release.versionCode
if ($version -notmatch '^\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?$' -or $code -le 0 -or $release.outputFile -ne 'app-release.apk') {
    throw 'Unexpected APK version or output name.'
}
$hash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
if ($hash -ne (Get-FileHash -LiteralPath (Join-Path $gradle 'app-release.apk') -Algorithm SHA256).Hash) {
    throw 'Flutter and Gradle APKs differ. Archives have been left in place.'
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$apk = [IO.Compression.ZipFile]::OpenRead($source)
try {
    $libs = @($apk.Entries.FullName -like 'lib/*/*.so')
    if ($libs -notcontains 'lib/arm64-v8a/libapp.so' -or ($libs -notlike 'lib/arm64-v8a/*')) {
        throw 'Expected an arm64-only APK.'
    }
} finally { $apk.Dispose() }

$folder = [IO.Directory]::CreateDirectory((Join-Path $root 'releases')).FullName
$lock = [IO.FileStream]::new((Join-Path $folder '.memo-archive.lock'), [IO.FileMode]::OpenOrCreate,
    [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
try {
    $records = @(foreach ($file in Get-ChildItem -LiteralPath $folder -File) {
        if ($file.Name -match '^Memo-\d+\.\d+\.\d+(?:-[a-zA-Z0-9.-]+)?\+(?<code>\d+)-(?:(?:arm64|universal)(?:-\d{8}-\d{6,9})?\.apk|recovery\.zip)$') {
            [pscustomobject]@{ Code = [long]$Matches.code; File = $file }
        }
    })
    $keep = @(@($code) + @($records | ForEach-Object { $_.Code }) | Sort-Object -Unique -Descending | Select-Object -First 2)
    if ($code -notin $keep) {
        Write-Host "Older rebuild ($version+$code): the two newer archived releases are already present."
        return
    }

    $base = "Memo-$version+$code-arm64"
    $existing = Get-ChildItem -LiteralPath $folder -File -Filter "$base*.apk" |
        Where-Object { $_.BaseName -match ('^' + [regex]::Escape($base) + '(?:-\d{8}-\d{6,9})?$') } |
        Where-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash -eq $hash } |
        Select-Object -First 1
    if ($existing) {
        $target = $existing.FullName
    } else {
        $target = Join-Path $folder "$base.apk"
        if (Test-Path -LiteralPath $target) { $target = Join-Path $folder "$base-$(Get-Date -Format yyyyMMdd-HHmmssfff).apk" }
        $temp = Join-Path $folder ('.memo-' + [guid]::NewGuid().ToString('N') + '.part')
        try {
            [IO.File]::Copy($source, $temp)
            if ((Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $hash) { throw 'Archive copy verification failed.' }
            [IO.File]::Move($temp, $target)
        } finally {
            if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
        }
    }
    Write-Host "Verified APK: $target"
    Write-Host "SHA-256: $hash"
    foreach ($record in $records) {
        if ($record.Code -notin $keep) {
            try {
                Move-ReleaseToRecycleBin -File $record.File
                Write-Host "Recycled: $($record.File.Name)"
            } catch {
                Write-Warning "Archive verified. Recycling stopped at $($record.File.Name): $_"
                break
            }
        }
    }
} finally { $lock.Dispose() }
