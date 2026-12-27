# Treiber für das Windows-Setup: Speicher, damit die Festplatte erscheint, und Netzwerk, damit es
# gleich Internet gibt. Alles Weitere holt Windows danach selbst.
# Quelle ist der Update-Katalog von Microsoft, dort liegen die geprüften Treiber der Hersteller.

$script:ZtCatalog = 'https://www.catalog.update.microsoft.com'
$script:ZtHardwarePattern = '(?i)(PCI\\VEN_[0-9A-F]{4}&DEV_[0-9A-F]{4}|USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4})(&SUBSYS_[0-9A-F]{8})?'
$script:ZtDriverFolderLimit = 1GB
$script:ZtDriverThreads = 6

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

# Alle Geräte einer Gruppe. Ein Paket deckt oft mehrere ab, dann entfallen weitere Downloads.
function Save-ZtDriverGroup {
    param([string]$Name, [string[]]$Ids, [string]$Architecture, [string]$Folder, [hashtable]$Covered)
    Write-Zt "$Name ..."
    $result = [pscustomobject]@{ Name = $Name; Hits = @(); Error = '' }
    foreach ($id in $Ids) {
        if (Test-ZtCovered -Covered $Covered -HardwareId $id) { $result.Hits += $id; continue }
        try { if (Add-ZtDriver -HardwareId $id -Architecture $Architecture -Folder $Folder -Covered $Covered) { $result.Hits += $id } }
        catch { $result.Error = $_.Exception.Message; Write-Zt "    $($result.Error)" -Level warn }
    }
    return $result
}

# Lädt mehrere Gruppen gleichzeitig, jede in einen eigenen Ordner. Danach kommt alles zusammen,
# ohne Gruppen, deren Geräte schon ein anderes Paket abdeckt.
function Save-ZtDriverGroups {
    param($Groups, [string]$Architecture, [string]$Folder)
    $covered = @{}
    if ($Groups.Count -eq 1 -or $script:ZtDriverThreads -le 1) {
        foreach ($group in $Groups) {
            if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'drivers.cancelled') }
            Save-ZtDriverGroup -Name $group.name -Ids $group.ids -Architecture $Architecture -Folder $Folder -Covered $covered
        }
        return
    }
    # Windows PowerShell erlaubt sonst nur zwei Verbindungen je Server.
    [Net.ServicePointManager]::DefaultConnectionLimit = [math]::Max([Net.ServicePointManager]::DefaultConnectionLimit, 2 * $script:ZtDriverThreads)
    $parts = Join-Path $Folder 'gruppen'
    $pool = [runspacefactory]::CreateRunspacePool(1, $script:ZtDriverThreads)
    $pool.Open()
    $index = 0
    $jobs = @(foreach ($group in $Groups) {
        $index++
        $part = Join-Path $parts $index
        $null = New-Item -ItemType Directory -Force -Path $part -ErrorAction Stop
        $job = @{ Part = $part; Covered = @{}; Lines = New-Object Collections.ArrayList; Done = $false }
        $job.Ps = [powershell]::Create()
        $job.Ps.RunspacePool = $pool
        $null = $job.Ps.AddScript({
            param($root, $language, $name, $ids, $architecture, $job)
            $ErrorActionPreference = 'Stop'
            $ProgressPreference = 'SilentlyContinue'
            foreach ($file in 'Core', 'Language', 'Drivers') { . (Join-Path $root "src/$file.ps1") }
            $script:ZtRoot = $root
            Set-ZtLanguage $language
            # Meldungen sammeln, sonst stünden sie im Protokoll durcheinander.
            function Write-Zt { param([string]$Message, [string]$Level = 'info', [int]$Percent = -1) $null = $job.Lines.Add(@($Message, $Level)) }
            Save-ZtDriverGroup -Name $name -Ids $ids -Architecture $architecture -Folder $job.Part -Covered $job.Covered
        }.ToString()).AddArgument($script:ZtRoot).AddArgument($script:ZtLanguage).AddArgument($group.name).AddArgument([string[]]$group.ids).AddArgument($Architecture).AddArgument($job)
        $job.Async = $job.Ps.BeginInvoke()
        $job
    })
    try {
        while ($open = @($jobs | Where-Object { -not $_.Done })) {
            if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'drivers.cancelled') }
            foreach ($job in $open | Where-Object { $_.Async.IsCompleted }) {
                $job.Done = $true
                $result = @($job.Ps.EndInvoke($job.Async))[0]
                foreach ($line in $job.Lines) { Write-Zt $line[0] -Level $line[1] }
                if (@($result.Hits | Where-Object { -not (Test-ZtCovered -Covered $covered -HardwareId $_) }).Count) {
                    foreach ($package in Get-ChildItem -LiteralPath $job.Part -Directory) {
                        if (-not (Test-Path -LiteralPath (Join-Path $Folder $package.Name))) { Move-Item -LiteralPath $package.FullName -Destination $Folder -ErrorAction Stop }
                    }
                    foreach ($key in $job.Covered.Keys) { $covered[$key] = $true }
                }
                $result
            }
            Start-Sleep -Milliseconds 200
        }
    }
    finally {
        $stops = @($jobs | Where-Object { -not $_.Done } | ForEach-Object { $_.Ps.BeginStop($null, $null) })
        foreach ($stop in $stops) { $null = $stop.AsyncWaitHandle.WaitOne(5000) }
        foreach ($job in $jobs) { $job.Ps.Dispose() }
        $pool.Dispose()
        Remove-Item -LiteralPath $parts -Recurse -Force -ErrorAction SilentlyContinue
    }
}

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

    $missing = @()
    $lastError = ''
    if ($wanted.Count) {
        Write-Zt (Get-ZtText 'drivers.load' $wanted.Count)
        foreach ($result in Save-ZtDriverGroups -Groups $wanted -Architecture $Architecture -Folder $work) {
            if ($result.Error) { $lastError = $result.Error }
            if (-not $result.Hits.Count) { $missing += $result.Name }
        }
    }
    # Klappt gar nichts, fehlt eher das Internet. Dann lieber abbrechen, bevor der Stick gelöscht wird.
    if ($wanted.Count -and $missing.Count -eq $wanted.Count) { throw (Get-ZtText 'drivers.allFailed' $lastError) }
    if ($missing.Count) { Write-Zt (Get-ZtText 'drivers.missing' ($missing -join '; ')) -Level warn }
    if (-not (Get-ChildItem -LiteralPath $work)) { return }
    $size = (Get-ChildItem -LiteralPath $work -Recurse -File | Measure-Object Length -Sum).Sum
    Write-Zt (Get-ZtText 'drivers.done' ([math]::Ceiling($size / 1MB))) -Level ok
    return $work
}
