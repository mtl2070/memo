function Move-ReleaseToRecycleBin {
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][System.IO.FileInfo]$File)

    $source = Get-Item -LiteralPath $File.FullName -Force -ErrorAction Stop
    if ($source -isnot [IO.FileInfo] -or ($source.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Expected a regular file: $($File.FullName)"
    }
    $shell = New-Object -ComObject Shell.Application -ErrorAction Stop
    $bin = $shell.NameSpace(10)
    if ($null -eq $bin) { throw "The Recycle Bin is unavailable. Kept $($source.FullName)" }

    $matchingPaths = {
        foreach ($item in $bin.Items()) {
            $from = [string]$item.ExtendedProperty('System.Recycle.DeletedFrom')
            if (-not $from) { $from = $bin.GetDetailsOf($item, 1) }
            if ($from -ne $source.DirectoryName) { continue }
            $path = [string]$item.Path
            $name = [string]$item.Name
            # Explorer may hide a known extension in the display name.
            if ($name -ne $source.Name -and
                ($name -ne $source.BaseName -or [IO.Path]::GetExtension($path) -ne $source.Extension)) { continue }
            if ($path) { $path }
        }
    }
    $before = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($path in (& $matchingPaths)) { [void]$before.Add($path) }

    $backup = Join-Path $source.DirectoryName ('.recycle-guard-' + [Guid]::NewGuid().ToString('N') + '.tmp')
    [IO.File]::Copy($source.FullName, $backup, $false)
    try {
        $digest = (Get-FileHash -LiteralPath $backup -Algorithm SHA256 -ErrorAction Stop).Hash
        if ((Get-FileHash -LiteralPath $source.FullName -Algorithm SHA256 -ErrorAction Stop).Hash -ne $digest) {
            throw 'The source changed while making the protective copy.'
        }
        # Hide progress and error windows. Do not auto-confirm a destructive prompt.
        $bin.MoveHere($source.FullName, 0x0404)
        $timer = [Diagnostics.Stopwatch]::StartNew()
        do {
            if (-not (Test-Path -LiteralPath $source.FullName -ErrorAction Stop)) {
                foreach ($path in (& $matchingPaths)) {
                    if ($before.Contains($path) -or -not [IO.File]::Exists($path)) { continue }
                    if ((Get-FileHash -LiteralPath $path -Algorithm SHA256 -ErrorAction Stop).Hash -eq $digest) {
                        Remove-Item -LiteralPath $backup -Force -ErrorAction Stop
                        return
                    }
                }
            }
            Start-Sleep -Milliseconds 200
        } while ($timer.Elapsed.TotalSeconds -lt 10)
        throw 'Could not verify a new, matching item in the Recycle Bin.'
    } catch {
        $failure = $_.Exception.Message
        # MoveHere may still finish asynchronously. Keep the guard on any uncertain result.
        if (-not (Test-Path -LiteralPath $source.FullName -ErrorAction Stop)) {
            try { [IO.File]::Copy($backup, $source.FullName, $false) }
            catch { $failure += " Could not restore the source: $($_.Exception.Message)" }
        }
        throw "$failure Protective copy retained at $backup"
    }
}
