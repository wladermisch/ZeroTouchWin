# Vergleicht eine ISO mit den Prüfsummen (SHA256), die Microsoft auf der Downloadseite veröffentlicht.

function Get-ZtKnownIsos {
    $isos = @((Read-ZtJson (Join-Path $script:ZtRoot 'config/iso-hashes.json')).isos)
    # Beim Öffnen der Downloadseite gelesene Werte, damit auch neuere Ausgaben bekannt sind.
    $learned = Join-Path $script:ZtDataDir 'iso-hashes.json'
    if (Test-Path -LiteralPath $learned) {
        try { $isos += @((Read-ZtJson $learned).isos) }
        catch { Write-Zt "Gemerkte Prüfsummen sind unlesbar: $($_.Exception.Message)" -Level warn }
    }
    return $isos
}

function Find-ZtKnownIso {
    param([string]$Hash)
    return Get-ZtKnownIsos | Where-Object { $_.sha256 -eq $Hash } | Select-Object -First 1
}

function Add-ZtKnownIsos {
    param($Isos)
    $file = Join-Path $script:ZtDataDir 'iso-hashes.json'
    $all = @{}
    if (Test-Path -LiteralPath $file) {
        try { foreach ($iso in (Read-ZtJson $file).isos) { $all[[string]$iso.sha256] = $iso } }
        catch { Write-Zt 'Gemerkte Prüfsummen waren unlesbar und werden neu angelegt.' -Level warn }
    }
    foreach ($iso in $Isos) { $all[[string]$iso.sha256] = $iso }
    $json = [pscustomobject]@{ isos = @($all.Values) } | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText($file, $json, (New-Object Text.UTF8Encoding $false))
}

# Rechnet im Hintergrund, bei 7 GB dauert das je nach Laufwerk bis zu einigen Minuten.
function Start-ZtIsoHash {
    param([Parameter(Mandatory)][string]$Path)
    $job = [hashtable]::Synchronized(@{ Path = $Path; Percent = 0; Hash = ''; Error = ''; Done = $false; Cancel = $false })
    $runspace = [runspacefactory]::CreateRunspace()
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable('job', $job)
    $ps = [powershell]::Create()
    $ps.Runspace = $runspace
    $null = $ps.AddScript({
        $ErrorActionPreference = 'Stop'
        $stream = $null; $sha = $null
        try {
            $stream = New-Object IO.FileStream $job.Path, 'Open', 'Read', 'Read', 4194304
            $sha = if ($PSVersionTable.PSEdition -eq 'Core') { [Security.Cryptography.SHA256]::Create() } else { New-Object Security.Cryptography.SHA256Cng }
            $buffer = New-Object byte[] 4194304
            while (($count = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                if ($job.Cancel) { return }
                $null = $sha.TransformBlock($buffer, 0, $count, $null, 0)
                $job.Percent = [int](100 * $stream.Position / $stream.Length)
            }
            $null = $sha.TransformFinalBlock($buffer, 0, 0)
            $job.Hash = [BitConverter]::ToString($sha.Hash).Replace('-', '')
        }
        catch { $job.Error = $_.Exception.Message }
        finally {
            if ($stream) { $stream.Dispose() }
            if ($sha) { $sha.Dispose() }
            $job.Done = $true
        }
    }.ToString())
    $job.Ps = $ps
    $job.Async = $ps.BeginInvoke()
    return $job
}

function Stop-ZtIsoHash {
    param($Job)
    if (-not $Job -or -not $Job.Ps) { return }
    $Job.Cancel = $true
    try { $null = $Job.Ps.EndInvoke($Job.Async) } catch { Write-Zt "Prüfung beendet: $($_.Exception.Message)" -Level warn }
    $runspace = $Job.Ps.Runspace
    $Job.Ps.Dispose()
    $runspace.Dispose()
    $Job.Ps = $null
}
