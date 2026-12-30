# Auswahl als Datei weitergeben. Namen stehen nicht darin, damit man die Datei teilen kann.

$script:ZtSettingsFormat = 'ZeroTouchWin-Einstellungen'

function Export-ZtSettings {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$ActionIds, $Setup, [hashtable]$Drivers)
    $data = [ordered]@{ format = $script:ZtSettingsFormat; version = 1; actions = @($ActionIds | Sort-Object) }
    if ($Setup) { $data.setup = [ordered]@{ askUser = [bool]$Setup.AskUser; edition = $Setup.Edition; region = $Setup.Region; officeLanguage = $Setup.OfficeLanguage } }
    # Eigene Ordner und die Treiber dieses PCs passen nur hier und bleiben draußen.
    if ($Drivers) { $data.drivers = [ordered]@{ hardware = @($Drivers.Hardware); ids = @($Drivers.Ids) } }
    [IO.File]::WriteAllText($Path, ([pscustomobject]$data | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))
}

# Die Datei kann von irgendwem stammen. Übernommen wird nur, was ZeroTouchWin selbst kennt.
function Import-ZtSettings {
    param([Parameter(Mandatory)][string]$Path)
    if ((Get-Item -LiteralPath $Path -ErrorAction Stop).Length -gt 1MB) { throw (Get-ZtText 'settings.notOurs') }
    try { $data = Read-ZtJson $Path } catch { throw (Get-ZtText 'settings.broken') }
    if (-not $data -or [string]$data.format -ne $script:ZtSettingsFormat) { throw (Get-ZtText 'settings.notOurs') }
    if ([string]$data.version -ne '1') { throw (Get-ZtText 'settings.newer') }
    $known = @(Get-ZtActions | ForEach-Object { $_.id })
    $wanted = @($data.actions | Where-Object { $_ } | ForEach-Object { [string]$_ })
    $result = [pscustomobject]@{
        Actions = @($known | Where-Object { $wanted -contains $_ })
        Unknown = @($wanted | Where-Object { $known -notcontains $_ })
        AskUser = $null; Edition = ''; Region = ''; OfficeLanguage = ''; Drivers = $null
    }
    if ($data.setup) {
        if ($data.setup.askUser -is [bool]) { $result.AskUser = $data.setup.askUser }
        if ($script:ZtEditions.Contains([string]$data.setup.edition)) { $result.Edition = [string]$data.setup.edition }
        if ($script:ZtRegions.Contains([string]$data.setup.region)) { $result.Region = [string]$data.setup.region }
        if ($script:ZtOfficeLanguages -contains [string]$data.setup.officeLanguage) { $result.OfficeLanguage = [string]$data.setup.officeLanguage }
    }
    if ($data.drivers) { $result.Drivers = ConvertTo-ZtDriverChoice ([pscustomobject]@{ hardware = $data.drivers.hardware; ids = $data.drivers.ids }) }
    return $result
}

function Save-ZtSettingsDialog {
    param($Owner, [string[]]$ActionIds = @(), $Setup, [hashtable]$Drivers)
    $dialog = New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Title = (Get-ZtText 'settings.save')
    $dialog.Filter = "$(Get-ZtText 'settings.file') (*.json)|*.json"
    $dialog.FileName = 'ZeroTouchWin-Settings.json'
    if (-not $dialog.ShowDialog($Owner)) { return }
    try { Export-ZtSettings -Path $dialog.FileName -ActionIds $ActionIds -Setup $Setup -Drivers $Drivers }
    catch { $null = Show-ZtMessage -Owner $Owner -Text $_.Exception.Message }
}

function Open-ZtSettingsDialog {
    param($Owner)
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Title = (Get-ZtText 'settings.load')
    $dialog.Filter = "$(Get-ZtText 'settings.file') (*.json)|*.json"
    if (-not $dialog.ShowDialog($Owner)) { return }
    try {
        $settings = Import-ZtSettings $dialog.FileName
        if ($settings.Unknown.Count) {
            $null = Show-ZtMessage -Owner $Owner -Text (Get-ZtText 'settings.unknown' $settings.Unknown.Count)
        }
        return $settings
    }
    catch { $null = Show-ZtMessage -Owner $Owner -Text $_.Exception.Message }
}

# --- Eigene Profile, aus denen man am neuen PC wählen kann ----------------------

function Get-ZtProfiles {
    $file = Join-Path $script:ZtDataDir 'profile.json'
    if (-not (Test-Path -LiteralPath $file)) { return }
    try { $saved = @((Read-ZtJson $file).profiles) }
    catch { Write-Zt (Get-ZtText 'wizard.savedBad' $_.Exception.Message) -Level warn; return }
    $known = @(Get-ZtActions | ForEach-Object { $_.id })
    foreach ($entry in $saved | Where-Object { $_ -and $_.name }) {
        [pscustomobject]@{ Name = [string]$entry.name; Use = $entry.use -eq $true; Actions = @($known | Where-Object { @($entry.actions) -contains $_ }) }
    }
}

function Save-ZtProfiles {
    param([AllowEmptyCollection()][object[]]$Profiles)
    $list = @($Profiles | ForEach-Object { [ordered]@{ name = $_.Name; use = [bool]$_.Use; actions = @($_.Actions) } })
    [IO.File]::WriteAllText((Join-Path $script:ZtDataDir 'profile.json'), ([pscustomobject]@{ version = 1; profiles = $list } | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
}
