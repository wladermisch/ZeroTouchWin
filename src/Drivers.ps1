# Treiber für das Windows-Setup: Speicher, damit die Festplatte erscheint, und Netzwerk, damit es
# gleich Internet gibt. Alles Weitere holt Windows danach selbst.
# Quelle ist der Update-Katalog von Microsoft, dort liegen die geprüften Treiber der Hersteller.

$script:ZtCatalog = 'https://www.catalog.update.microsoft.com'
$script:ZtHardwarePattern = '(?i)(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})(&SUBSYS_[0-9A-F]{8})?'
$script:ZtDriverFolderLimit = 1GB

function Get-ZtHardware { return @((Read-ZtJson (Join-Path $script:ZtRoot 'config/drivers.json')).hardware) }

function Get-ZtDriverWork { return Join-Path $script:ZtDataDir "treiber_$($script:ZtRunId)" }

# Liest Hardware-IDs aus beliebigem Text, etwa aus dem Geräte-Manager kopiert.
function Get-ZtHardwareIds {
    param([string]$Text)
    return @([regex]::Matches($Text, $script:ZtHardwarePattern) | ForEach-Object { $_.Value.ToUpper() } | Select-Object -Unique)
}

function Get-ZtBaseId { param([string]$Id) return ($Id -replace '(?i)&SUBSYS_.*$', '').ToUpper() }

# --- Katalog ----------------------------------------------------------------

function Invoke-ZtCatalog {
    param([string]$Page, [hashtable]$Post)
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $request = @{ Uri = "$($script:ZtCatalog)/$Page"; UseBasicParsing = $true; TimeoutSec = 60; ErrorAction = 'Stop' }
    if ($Post) { $request.Method = 'Post'; $request.Body = $Post }
    return [string](Invoke-WebRequest @request).Content
}

# Treffer der Suchseite, neueste zuerst. Gleiche Pakete stehen dort je Windows-Version einmal.
function ConvertFrom-ZtCatalogSearch {
    param([string]$Html)
    $seen = @{}
    foreach ($row in [regex]::Matches($Html, '(?s)<tr id="([0-9a-f-]{36})_R\d+".*?</tr>')) {
        $cells = @([regex]::Matches($row.Value, '(?s)<td.*?</td>') | ForEach-Object { ([Net.WebUtility]::HtmlDecode(($_.Value -replace '<[^>]+>', ' ')) -replace '\s+', ' ').Trim() })
        if ($cells.Count -lt 7 -or $cells[2] -notmatch 'Windows 11|Windows - Client, version') { continue }
        $key = "$($cells[1])|$($cells[6])"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        [pscustomobject]@{ Id = $row.Groups[1].Value; Title = $cells[1] }
    }
}

function ConvertFrom-ZtCatalogDetails {
    param([string]$Html)
    $text = [Net.WebUtility]::HtmlDecode($Html)
    $arch = [regex]::Match($text, '(?s)labelArchitecture_Separator.*?</span>\s*(\w+)').Groups[1].Value
    return [pscustomobject]@{ Architecture = $arch.ToLower(); Ids = @(Get-ZtHardwareIds $text); All = [regex]::Matches($text, '(?i)(?:PCI|USB)\\[^\s<]+').Count }
}

function ConvertFrom-ZtCatalogDownload {
    param([string]$Html)
    $url = [regex]::Match($Html, "files\[0\]\.url = '([^']+)'").Groups[1].Value
    $hash = [regex]::Match($Html, "files\[0\]\.sha256 = '([^']+)'").Groups[1].Value
    $uri = $null
    if (-not $hash -or -not [Uri]::TryCreate($url, [UriKind]::Absolute, [ref]$uri)) { return }
    if ($uri.Scheme -ne 'https' -or $uri.Host -notmatch '(^|\.)(windowsupdate|microsoft)\.com$' -or $uri.AbsolutePath -notlike '*.cab') { return }
    return [pscustomobject]@{ Url = $url; Hash = $hash }
}

# Viele Pakete gelten nur für einzelne Notebooks. Vorn steht, was für die Hardware allgemein gilt,
# danach das Paket mit den meisten unterstützten Geräten.
function Find-ZtDriver {
    param([string]$HardwareId, [string]$Architecture)
    $base = Get-ZtBaseId $HardwareId
    $query = [Uri]::EscapeDataString($HardwareId)
    $found = @(ConvertFrom-ZtCatalogSearch (Invoke-ZtCatalog "Search.aspx?q=$query"))
    # Für ein seltenes Modell ohne eigenes Paket genügt der allgemeine Treiber.
    if (-not $found.Count -and $base -ne $HardwareId) { $found = @(ConvertFrom-ZtCatalogSearch (Invoke-ZtCatalog "Search.aspx?q=$([Uri]::EscapeDataString($base))")) }
    $order = 0
    $rated = foreach ($item in $found | Select-Object -First 6) {
        $details = ConvertFrom-ZtCatalogDetails (Invoke-ZtCatalog "ScopedViewInline.aspx?updateid=$($item.Id)")
        if ($details.Architecture -ne $Architecture) { continue }
        $order++
        [pscustomobject]@{ Id = $item.Id; Title = $item.Title; Match = [int]($details.Ids -contains $HardwareId) + [int]($details.Ids -contains $base); All = $details.All; Order = $order }
    }
    return @($rated | Sort-Object @{ Expression = 'Match'; Descending = $true }, @{ Expression = 'All'; Descending = $true }, Order)
}

function Save-ZtDriverPackage {
    param([string]$UpdateId, [string]$Folder)
    $json = '[{"size":0,"languages":"","uidInfo":"' + $UpdateId + '","updateID":"' + $UpdateId + '"}]'
    $file = ConvertFrom-ZtCatalogDownload (Invoke-ZtCatalog 'DownloadDialog.aspx' @{ updateIDs = $json })
    if (-not $file) { throw (Get-ZtText 'drivers.noLink') }
    $cab = "$Folder.cab"
    try {
        Invoke-WebRequest -Uri $file.Url -OutFile $cab -UseBasicParsing -TimeoutSec 600 -ErrorAction Stop
        $hash = (Get-FileHash -LiteralPath $cab -Algorithm SHA256).Hash
        $wanted = [BitConverter]::ToString([Convert]::FromBase64String($file.Hash)).Replace('-', '')
        if ($hash -ne $wanted) { throw (Get-ZtText 'drivers.badHash') }
        $null = New-Item -ItemType Directory -Force -Path $Folder -ErrorAction Stop
        Expand-ZtCab -File $cab -Folder $Folder
    }
    finally { Remove-Item -LiteralPath $cab -Force -ErrorAction SilentlyContinue }
}

function Expand-ZtCab {
    param([string]$File, [string]$Folder)
    $null = & "$env:SystemRoot\System32\expand.exe" -F:* $File $Folder
    if ($LASTEXITCODE -ne 0) { throw (Get-ZtText 'drivers.expand' $LASTEXITCODE) }
}

# Welche Geräte ein entpacktes Paket wirklich unterstützt. Erweiterungen (Class=Extension) sind nur
# Zusätze zu einem anderen Treiber und zählen nicht.
function Get-ZtInfIds {
    param([string]$Folder)
    foreach ($inf in Get-ChildItem -LiteralPath $Folder -Recurse -File | Where-Object { $_.Extension -eq '.inf' }) {
        $text = [IO.File]::ReadAllText($inf.FullName)
        if ($text -match '(?im)^\s*Class\s*=\s*"?(Extension|SoftwareComponent)\b') { continue }
        Get-ZtHardwareIds $text
    }
}

# Reine Netzwerkpakete. Gemischte Ordner gehören ins Setup, denn dort könnte ein Speichertreiber dabei sein.
function Test-ZtNetworkDriver {
    param([string]$Folder)
    $classes = @(Get-ChildItem -LiteralPath $Folder -Recurse -File | Where-Object { $_.Extension -eq '.inf' } |
        ForEach-Object { [regex]::Match([IO.File]::ReadAllText($_.FullName), '(?im)^\s*Class\s*=\s*"?(\w+)').Groups[1].Value } |
        Where-Object { $_ -notin 'Extension', 'SoftwareComponent' })
    return $classes.Count -gt 0 -and -not @($classes | Where-Object { $_ -ne 'Net' }).Count
}

function Test-ZtCovered {
    param([hashtable]$Covered, [string]$HardwareId)
    $base = Get-ZtBaseId $HardwareId
    if ($HardwareId -ne $base) { return [bool]($Covered[$HardwareId] -or $Covered[$base]) }
    # Ohne Modellangabe reicht jede Variante des Chips, die Auswahl oben bevorzugt schon das breiteste Paket.
    return [bool]($Covered[$base] -or $Covered["$base*"])
}

function Add-ZtDriver {
    param([string]$HardwareId, [string]$Architecture, [string]$Folder, [hashtable]$Covered)
    foreach ($candidate in @(Find-ZtDriver -HardwareId $HardwareId -Architecture $Architecture) | Select-Object -First 3) {
        $target = Join-Path $Folder $candidate.Id.Substring(0, 8)
        if (Test-Path -LiteralPath $target) { continue }
        Save-ZtDriverPackage -UpdateId $candidate.Id -Folder $target
        $new = @{}
        foreach ($id in Get-ZtInfIds $target) { $new[$id] = $true; $new["$(Get-ZtBaseId $id)*"] = $true }
        if (Test-ZtCovered -Covered $new -HardwareId $HardwareId) {
            foreach ($key in $new.Keys) { $Covered[$key] = $true }
            Write-Zt "    $($candidate.Title)"
            return $true
        }
        Remove-Item -LiteralPath $target -Recurse -Force
    }
    return $false
}

# --- Dieser PC und eigene Ordner -----------------------------------------------

# Nur nachinstallierte Treiber (oem*.inf) von Netzwerk und Speicher, die anderen bringt Windows mit.
function Export-ZtPcDrivers {
    param([string]$Folder)
    $names = @(Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop |
        Where-Object { $_.InfName -match '^oem\d+\.inf$' -and $_.DeviceClass -in 'NET', 'SCSIADAPTER', 'HDC' -and $_.DeviceID -match '^(PCI|USB)\\' } |
        ForEach-Object { $_.InfName } | Select-Object -Unique)
    foreach ($name in $names) {
        $target = Join-Path $Folder "pc_$($name -replace '\.inf$', '')"
        $null = New-Item -ItemType Directory -Force -Path $target -ErrorAction Stop
        $null = & "$env:SystemRoot\System32\pnputil.exe" /export-driver $name $target
        if ($LASTEXITCODE -ne 0) { throw (Get-ZtText 'drivers.export' $name $LASTEXITCODE) }
    }
    return $names.Count
}

function Assert-ZtDriverFolder {
    param([string]$Path)
    $files = @(Get-ChildItem -LiteralPath $Path -Recurse -File -ErrorAction Stop)
    if (-not @($files | Where-Object { $_.Extension -eq '.inf' }).Count) { throw (Get-ZtText 'drivers.noInf' $Path) }
    if (($files | Measure-Object Length -Sum).Sum -gt $script:ZtDriverFolderLimit) { throw (Get-ZtText 'drivers.bigFolder' $Path) }
}

# --- Alles zusammen -----------------------------------------------------------

# Legt die gewählten Treiber in einen Arbeitsordner und gibt ihn zurück, oder nichts ohne Auswahl.
# Einzelne Lücken sind nur eine Warnung: Die meisten Geräte kennt Windows ohnehin.
function Save-ZtDrivers {
    param([hashtable]$Drivers, [string]$Architecture)
    if (-not $Drivers) { return }
    $wanted = @(Get-ZtHardware | Where-Object { @($Drivers.Hardware) -contains $_.id })
    $wanted += @(@($Drivers.Ids) | Where-Object { $_ } | ForEach-Object { [pscustomobject]@{ name = $_; ids = @($_) } })
    $folders = @(@($Drivers.Folders) | Where-Object { $_ })
    if (-not $wanted.Count -and -not $folders.Count -and -not $Drivers.ThisPc) { return }

    $work = Get-ZtDriverWork
    $null = New-Item -ItemType Directory -Force -Path $work -ErrorAction Stop
    $index = 0
    foreach ($folder in $folders) {
        Assert-ZtDriverFolder $folder
        $index++
        Copy-Item -LiteralPath $folder -Destination (Join-Path $work "eigene_$index") -Recurse -ErrorAction Stop
    }
    if ($Drivers.ThisPc) { Write-Zt (Get-ZtText 'drivers.pc' (Export-ZtPcDrivers $work)) }

    $covered = @{}
    $missing = @()
    $lastError = ''
    if ($wanted.Count) { Write-Zt (Get-ZtText 'drivers.load' $wanted.Count) }
    foreach ($item in $wanted) {
        if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'drivers.cancelled') }
        Write-Zt "$($item.name) ..."
        $hit = $false
        foreach ($id in $item.ids) {
            if (Test-ZtCovered -Covered $covered -HardwareId $id) { $hit = $true; continue }
            try { if (Add-ZtDriver -HardwareId $id -Architecture $Architecture -Folder $work -Covered $covered) { $hit = $true } }
            catch { $lastError = $_.Exception.Message; Write-Zt "    $lastError" -Level warn }
        }
        if (-not $hit) { $missing += $item.name }
    }
    # Klappt gar nichts, fehlt eher das Internet. Dann lieber abbrechen, bevor der Stick gelöscht wird.
    if ($wanted.Count -and $missing.Count -eq $wanted.Count) { throw (Get-ZtText 'drivers.allFailed' $lastError) }
    if ($missing.Count) { Write-Zt (Get-ZtText 'drivers.missing' ($missing -join '; ')) -Level warn }
    if (-not (Get-ChildItem -LiteralPath $work)) { return }
    $size = (Get-ChildItem -LiteralPath $work -Recurse -File | Measure-Object Length -Sum).Sum
    Write-Zt (Get-ZtText 'drivers.done' ([math]::Ceiling($size / 1MB))) -Level ok
    return $work
}
