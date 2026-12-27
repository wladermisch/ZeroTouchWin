# Auswahl als Datei weitergeben. Namen stehen nicht darin, damit man die Datei teilen kann.

$script:ZtSettingsFormat = 'ZeroTouchWin-Einstellungen'

function Export-ZtSettings {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$ActionIds, $Setup)
    $data = [ordered]@{ format = $script:ZtSettingsFormat; version = 1; actions = @($ActionIds | Sort-Object) }
    if ($Setup) { $data.setup = [ordered]@{ askUser = [bool]$Setup.AskUser; edition = $Setup.Edition; region = $Setup.Region } }
    [IO.File]::WriteAllText($Path, ([pscustomobject]$data | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false))
}

# Die Datei kann von irgendwem stammen. Übernommen wird nur, was ZeroTouchWin selbst kennt.
function Import-ZtSettings {
    param([Parameter(Mandatory)][string]$Path)
    if ((Get-Item -LiteralPath $Path -ErrorAction Stop).Length -gt 1MB) { throw 'Das ist keine Einstellungsdatei von ZeroTouchWin.' }
    try { $data = Read-ZtJson $Path } catch { throw 'Die Datei ist beschädigt oder keine Einstellungsdatei von ZeroTouchWin.' }
    if (-not $data -or [string]$data.format -ne $script:ZtSettingsFormat) { throw 'Das ist keine Einstellungsdatei von ZeroTouchWin.' }
    if ([string]$data.version -ne '1') { throw 'Die Datei stammt aus einer neueren Version von ZeroTouchWin.' }
    $known = @(Get-ZtActions | ForEach-Object { $_.id })
    $wanted = @($data.actions | Where-Object { $_ } | ForEach-Object { [string]$_ })
    $result = [pscustomobject]@{
        Actions = @($known | Where-Object { $wanted -contains $_ })
        Unknown = @($wanted | Where-Object { $known -notcontains $_ })
        AskUser = $null; Edition = ''; Region = ''
    }
    if ($data.setup) {
        if ($data.setup.askUser -is [bool]) { $result.AskUser = $data.setup.askUser }
        if ($script:ZtEditions.Contains([string]$data.setup.edition)) { $result.Edition = [string]$data.setup.edition }
        if ($script:ZtRegions.Contains([string]$data.setup.region)) { $result.Region = [string]$data.setup.region }
    }
    return $result
}

function Save-ZtSettingsDialog {
    param($Owner, [string[]]$ActionIds = @(), $Setup)
    $dialog = New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Title = 'Einstellungen speichern'
    $dialog.Filter = 'ZeroTouchWin-Einstellungen (*.json)|*.json'
    $dialog.FileName = 'ZeroTouchWin-Einstellungen.json'
    if (-not $dialog.ShowDialog($Owner)) { return }
    try { Export-ZtSettings -Path $dialog.FileName -ActionIds $ActionIds -Setup $Setup }
    catch { $null = [Windows.MessageBox]::Show($Owner, $_.Exception.Message, 'ZeroTouchWin', 'OK', 'Warning') }
}

function Open-ZtSettingsDialog {
    param($Owner)
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Title = 'Einstellungen laden'
    $dialog.Filter = 'ZeroTouchWin-Einstellungen (*.json)|*.json'
    if (-not $dialog.ShowDialog($Owner)) { return }
    try {
        $settings = Import-ZtSettings $dialog.FileName
        if ($settings.Unknown.Count) {
            $null = [Windows.MessageBox]::Show($Owner, "$($settings.Unknown.Count) Einstellungen kennt diese Version nicht, sie werden ausgelassen.", 'ZeroTouchWin', 'OK', 'Information')
        }
        return $settings
    }
    catch { $null = [Windows.MessageBox]::Show($Owner, $_.Exception.Message, 'ZeroTouchWin', 'OK', 'Warning') }
}
