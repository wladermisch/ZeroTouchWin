# Assistent für dich als Ersteller: führt in sechs Schritten zum fertigen Stick oder zur ISO.

function Initialize-ZtWizard {
    $script:ZtWiz = Import-ZtWindow 'Wizard'
    $wiz = $script:ZtWiz
    $script:ZtWizPage = 1
    $script:ZtWizResult = $null
    # Status: none, downloading, running, ok, unknown, accepted
    $script:ZtWizCheck = @{ Job = $null; Status = 'none'; Text = '' }
    $script:ZtStickScan = $null
    $actions = Get-ZtActions
    $wiz.Checks = Add-ZtActionList -Panel $wiz.SettingsList -Actions @($actions | Where-Object { $_.id -notlike 'prog-*' }) -OnClick { Update-ZtWizardProfile (Get-ZtText 'preset.custom') }
    $programs = Add-ZtActionList -Panel $wiz.ProgramList -Actions @($actions | Where-Object { $_.id -like 'prog-*' })
    foreach ($key in $programs.Keys) { $wiz.Checks[$key] = $programs[$key] }

    foreach ($key in $script:ZtEditions.Keys) { Add-ZtComboItem -Box $wiz.EditionBox -Text (Get-ZtEditionTitle $key) -Tag $key }
    $regions = @($script:ZtRegions.Keys | ForEach-Object { [pscustomobject]@{ Key = $_; Title = Get-ZtRegionTitle $_ } } | Sort-Object Title)
    foreach ($region in $regions) { Add-ZtComboItem -Box $wiz.RegionBox -Text $region.Title -Tag $region.Key }
    $wiz.EditionBox.SelectedIndex = 0
    $wiz.RegionBox.SelectedIndex = [array]::IndexOf(@($regions | ForEach-Object { $_.Key }), (Get-ZtDefaultRegion))
    Select-ZtWizardPreset 'empfohlen'
    $script:ZtWizDrivers = Get-ZtDefaultDrivers
    $script:ZtWizProfiles = @(Get-ZtProfiles)
    $script:ZtWizCommands = ''
    Initialize-ZtOfficeBox -Box $wiz.OfficeBox -AutoText (Get-ZtText 'office.languageTarget')
    Import-ZtWizardChoices
    $wiz.CommandsButton.Content = Get-ZtCommandsLabel $script:ZtWizCommands
    $wiz.CommandsButton.Add_Click({
        $text = Show-ZtCommands -Owner $script:ZtWiz.Window -Text $script:ZtWizCommands -Hint (Get-ZtText 'commands.hintMedia')
        if ($null -eq $text) { return }
        $script:ZtWizCommands = $text
        $script:ZtWiz.CommandsButton.Content = Get-ZtCommandsLabel $text
        Update-ZtWizardStatus
    })

    foreach ($name in 'StickRadio', 'UsbRadio', 'IsoRadio') { $wiz[$name].Add_Checked({ Update-ZtWizardMedium }) }
    foreach ($name in 'AskRadio', 'FixedRadio') { $wiz[$name].Add_Checked({ $script:ZtWiz.UserBox.IsEnabled = [bool]$script:ZtWiz.FixedRadio.IsChecked }) }
    $wiz.UserBox.IsEnabled = [bool]$wiz.FixedRadio.IsChecked
    $wiz.DriverText.Text = Get-ZtDriverSummary $script:ZtWizDrivers
    $wiz.DriverButton.Add_Click({
        $chosen = Show-ZtDriverWindow -Owner $script:ZtWiz.Window -Drivers $script:ZtWizDrivers
        if ($chosen) { $script:ZtWizDrivers = $chosen; $script:ZtWiz.DriverText.Text = Get-ZtDriverSummary $chosen }
    })
    $wiz.RefreshButton.Add_Click({ Update-ZtDrives })
    $wiz.StickRefreshButton.Add_Click({ Update-ZtStickList })
    $wiz.IsoButton.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Title = (Get-ZtText 'wizard.isoTitle')
        $dialog.Filter = "$(Get-ZtText 'common.isoFile') (*.iso)|*.iso"
        if ($dialog.ShowDialog($script:ZtWiz.Window)) { Set-ZtWizardIso $dialog.FileName }
    })
    $wiz.DownloadButton.Add_Click({
        try {
            Show-ZtDownload -Owner $script:ZtWiz.Window
            Set-ZtWizardDownload
        }
        catch { $script:ZtWiz.ErrorText.Text = $_.Exception.Message }
    })
    # Download, Prüfsumme und Sticksuche laufen im Hintergrund, hier kommen ihre Ergebnisse an.
    $script:ZtWizTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtWizTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:ZtWizTimer.Add_Tick({ Update-ZtWizardDownload; Update-ZtWizardCheck; Receive-ZtStickScan })
    $wiz.Window.Add_Loaded({ $script:ZtWizTimer.Start() })
    $wiz.Window.Add_Closing({
        param($sender, $eventArgs)
        if (-not (Test-ZtDownloadActive)) { return }
        if (Confirm-ZtDownloadCancel $script:ZtWiz.Window) { Stop-ZtDownload; return }
        $eventArgs.Cancel = $true
        $script:ZtWizResult = $null
    })
    $wiz.Window.Add_Closed({ $script:ZtWizTimer.Stop(); Stop-ZtIsoHash $script:ZtWizCheck.Job })
    $wiz.LoadButton.Add_Click({
        $settings = Open-ZtSettingsDialog $script:ZtWiz.Window
        if ($settings) { Set-ZtWizardSettings $settings }
    })
    $wiz.SaveButton.Add_Click({ Save-ZtSettingsDialog -Owner $script:ZtWiz.Window -ActionIds (Get-ZtWizardSelection) -Setup (Get-ZtWizardSetup) -Drivers $script:ZtWizDrivers })
    $wiz.CleanButton.Add_Click({
        $item = $script:ZtWiz.DriveBox.SelectedItem
        if (-not $item) { return }
        if (Show-ZtMessage -Owner $script:ZtWiz.Window -Text (Get-ZtText 'wizard.cleanAsk' $item.Tag) -Yes (Get-ZtText 'wizard.cleanYes')) {
            $script:ZtWizResult = @{ Mode = 'clean'; Ids = @(); Media = @{ Path = $item.Tag } }
            $script:ZtWiz.Window.Close()
        }
    })
    $wiz.MinimalRadio.Add_Click({ Select-ZtWizardPreset 'minimal' })
    $wiz.RecommendedRadio.Add_Click({ Select-ZtWizardPreset 'empfohlen' })
    $wiz.ThoroughRadio.Add_Click({ Select-ZtWizardPreset 'gruendlich' })
    $wiz.ProfileCheck.Add_Click({ Update-ZtWizardProfiles; Update-ZtWizardStatus })
    $wiz.ProfileButton.Add_Click({ Add-ZtWizardProfile })
    # Enter im Namensfeld soll das Profil speichern und nicht schon das Medium erstellen.
    $wiz.ProfileBox.Add_PreviewKeyDown({
        param($sender, $eventArgs)
        if ($eventArgs.Key -eq 'Return') { $eventArgs.Handled = $true; Add-ZtWizardProfile }
    })
    Update-ZtWizardProfiles
    $wiz.BackButton.Add_Click({ Set-ZtWizardPage ($script:ZtWizPage - 1) })
    $wiz.NextButton.Add_Click({ Step-ZtWizard })
    Initialize-ZtSearch -Box $wiz.SearchBox -Panel $wiz.SettingsList
    Update-ZtWizardMedium
    Set-ZtWizardPage 1
}

function Show-ZtWizard {
    param($Owner)
    Initialize-ZtWizard
    $script:ZtWiz.Window.Owner = $Owner
    $null = $script:ZtWiz.Window.ShowDialog()
    return $script:ZtWizResult
}

function Update-ZtWizardMedium {
    $wiz = $script:ZtWiz
    $usb = [bool]$wiz.UsbRadio.IsChecked
    $wiz.UsbPanel.Visibility = if ($usb) { 'Visible' } else { 'Collapsed' }
    $wiz.IsoPanel.Visibility = if ($usb) { 'Collapsed' } else { 'Visible' }
    $stick = [bool]$wiz.StickRadio.IsChecked
    $wiz.StickPanel.Visibility = if ($stick) { 'Visible' } else { 'Collapsed' }
    if ($usb) { Update-ZtDrives }
    if ($stick) { Update-ZtStickList }
}

# Windows braucht für die Laufwerksabfrage manchmal mehrere Sekunden, deshalb läuft sie nebenher.
function Update-ZtStickList {
    if ($script:ZtStickScan) { return }
    $script:ZtWiz.StickHint.Text = Get-ZtText 'wizard.stickSearch'
    $script:ZtStickScan = Start-ZtStickScan
}

function Start-ZtStickScan {
    $ps = [powershell]::Create()
    $null = $ps.AddScript({
        param($file)
        $ErrorActionPreference = 'Stop'
        . $file
        Get-ZtSticks
    }.ToString()).AddArgument((Join-Path $script:ZtRoot 'src/Stick.ps1'))
    return @{ Ps = $ps; Async = $ps.BeginInvoke() }
}

function Receive-ZtStickScan {
    $scan = $script:ZtStickScan
    if (-not $scan -or -not $scan.Async.IsCompleted) { return }
    $script:ZtStickScan = $null
    try { Set-ZtStickList @($scan.Ps.EndInvoke($scan.Async)) }
    catch { $script:ZtWiz.StickHint.Text = Get-ZtText 'wizard.drivesFailed' $_.Exception.Message }
    finally { $scan.Ps.Dispose() }
}

# Nichts ist vorausgewählt: Welcher Stick gelöscht wird, soll eine bewusste Entscheidung sein.
function Set-ZtStickList {
    param($Sticks)
    $wiz = $script:ZtWiz
    $chosen = if ($wiz.StickBox.SelectedItem) { $wiz.StickBox.SelectedItem.Tag }
    $wiz.StickBox.Items.Clear()
    foreach ($stick in $Sticks) { Add-ZtComboItem -Box $wiz.StickBox -Text $stick.Title -Tag $stick.Key }
    foreach ($item in $wiz.StickBox.Items) { if ($chosen -and $item.Tag -eq $chosen) { $wiz.StickBox.SelectedItem = $item } }
    $wiz.StickHint.Text = if ($wiz.StickBox.Items.Count) { (Get-ZtText 'wizard.stickHint') }
    else { (Get-ZtText 'wizard.stickNone') }
}

function Update-ZtDrives {
    $box = $script:ZtWiz.DriveBox
    $box.Items.Clear()
    foreach ($drive in Get-ZtMediaDrives) { Add-ZtComboItem -Box $box -Text $drive.Title -Tag $drive.Path }
    if ($box.Items.Count) { $box.SelectedIndex = 0 }
    $script:ZtWiz.DriveHint.Text = if ($box.Items.Count) { (Get-ZtText 'wizard.driveHint') }
    else { (Get-ZtText 'wizard.driveNone') }
}

# --- ISO laden und prüfen, beides im Hintergrund ------------------------------

function Set-ZtWizardDownload {
    if (Test-ZtDownloadActive) {
        Stop-ZtIsoHash $script:ZtWizCheck.Job
        $script:ZtWizCheck = @{ Job = $null; Status = 'downloading'; Text = '' }
        $script:ZtWiz.ErrorText.Text = ''
    }
    Update-ZtWizardDownload
}

function Update-ZtWizardDownload {
    $wiz = $script:ZtWiz
    if ($script:ZtWizCheck.Status -ne 'downloading') { return }
    if (Test-ZtDownloadActive) { $wiz.IsoBox.Text = $script:ZtDlState.Path }
    elseif ($script:ZtDlState.Result) { Set-ZtWizardIso $script:ZtDlState.Result; return }
    # Bei offenem Downloadfenster sieht man den Fehler dort und kann neu beginnen.
    elseif (-not $script:ZtDl.Window.IsVisible) {
        $script:ZtWizCheck.Status = 'none'
        $wiz.IsoBox.Text = ''
        $wiz.CheckText.Text = if ($script:ZtDlState.Error) { $script:ZtDlState.Error } else { Get-ZtText 'wizard.isoHint' }
        Set-ZtTextColor $wiz.CheckText $(if ($script:ZtDlState.Error) { 'Error' } else { 'Muted' })
        Stop-ZtDownload
    }
    Update-ZtWizardStatus
}

function Set-ZtWizardIso {
    param([string]$Path)
    Stop-ZtIsoHash $script:ZtWizCheck.Job
    $script:ZtWiz.IsoBox.Text = $Path
    $script:ZtWiz.ErrorText.Text = ''
    $script:ZtWizCheck = @{ Job = (Start-ZtIsoHash $Path); Status = 'running'; Text = '' }
    Update-ZtWizardStatus
}

function Update-ZtWizardCheck {
    $wiz = $script:ZtWiz
    $check = $script:ZtWizCheck
    if ($check.Status -ne 'running' -or -not $check.Job) { return }
    if (-not $check.Job.Done) { Update-ZtWizardStatus; return }
    $known = if ($check.Job.Hash) { Find-ZtKnownIso $check.Job.Hash }
    if ($known) {
        $check.Status = 'ok'
        $check.Text = (Get-ZtText 'check.original' (@($known.release, $known.language | Where-Object { $_ }) -join ', '))
        $wiz.CheckText.Text = "✓ $($check.Text)"
        Set-ZtTextColor $wiz.CheckText 'Ok'
    }
    else {
        $check.Status = 'unknown'
        $check.Text = (Get-ZtText 'check.notConfirmed')
        $reason = if ($check.Job.Error) { (Get-ZtText 'check.unreadable' $check.Job.Error) }
        else { (Get-ZtText 'check.unknown' $check.Job.Hash) }
        $wiz.CheckText.Text = (Get-ZtText 'check.warning' $reason)
        Set-ZtTextColor $wiz.CheckText 'Error'
    }
    Write-Zt "ISO $($wiz.IsoBox.Text): $($check.Text), SHA256 $($check.Job.Hash) $($check.Job.Error)"
    Stop-ZtIsoHash $check.Job
    Update-ZtWizardStatus
}

# Schritt 1 zeigt den Stand unter der ISO, alle anderen Schritte zeigen ihn über den Knöpfen.
function Update-ZtWizardStatus {
    $wiz = $script:ZtWiz
    $check = $script:ZtWizCheck
    $usb = [bool]$wiz.UsbRadio.IsChecked
    $loading = $check.Status -eq 'downloading'
    $busy = $loading -or $check.Status -eq 'running'
    $wiz.IsoButton.IsEnabled = -not $loading
    $wiz.DownloadButton.Content = if ($loading) { Get-ZtText 'wizard.downloadShow' } else { Get-ZtText 'wizard.isoDownload' }
    $wiz.CheckProgress.Visibility = if ($busy) { 'Visible' } else { 'Collapsed' }
    $wiz.StatusProgress.Visibility = $wiz.CheckProgress.Visibility
    if ($busy) {
        $percent = if ($loading) { $script:ZtDl.Progress.Value } else { $check.Job.Percent }
        $text = if ($loading) { $script:ZtDl.StatusText.Text } else { Get-ZtText 'check.running' $percent }
        $next = if ($loading -and [string]$script:ZtDl.ResumeButton.Visibility -eq 'Visible') { Get-ZtText 'wizard.resume' }
        elseif ($script:ZtWizPage -eq 6) { Get-ZtText 'wizard.almost' }
        else { Get-ZtText 'wizard.goOn' }
        $wiz.CheckProgress.Value = $percent; $wiz.StatusProgress.Value = $percent
        $wiz.CheckText.Text = "$text`n$next"; $wiz.StatusText.Text = "$text`n$next"
        Set-ZtTextColor $wiz.CheckText 'Muted'; Set-ZtTextColor $wiz.StatusText 'Muted'
    }
    elseif ($check.Status -eq 'ok') { $wiz.StatusText.Text = "✓ $($check.Text)"; Set-ZtTextColor $wiz.StatusText 'Ok' }
    else { $wiz.StatusText.Text = "⚠ ISO: $($check.Text)"; Set-ZtTextColor $wiz.StatusText 'Error' }
    $wiz.StatusPanel.Visibility = if ($script:ZtWizPage -gt 1 -and -not $usb -and $check.Status -ne 'none') { 'Visible' } else { 'Collapsed' }
    # Nur das Erstellen selbst wartet auf die ISO.
    $wiz.NextButton.IsEnabled = $usb -or -not $busy -or $script:ZtWizPage -lt 6
    if ($script:ZtWizPage -eq 6) { $wiz.SummaryText.Text = Get-ZtWizardSummary }
}

# --- Mehrere Profile zur Wahl am neuen PC -------------------------------------

function Get-ZtProfileCount {
    param([string[]]$Ids)
    $programs = @($Ids | Where-Object { $_ -like 'prog-*' }).Count
    return Get-ZtText 'wizard.profileCount' ($Ids.Count - $programs) $programs
}

function Update-ZtWizardProfiles {
    $wiz = $script:ZtWiz
    $wiz.ProfileArea.Visibility = if ($wiz.ProfileCheck.IsChecked) { 'Visible' } else { 'Collapsed' }
    $wiz.ProfileList.Children.Clear()
    foreach ($entry in $script:ZtWizProfiles) {
        $row = New-Object Windows.Controls.DockPanel
        $row.Margin = '0,0,0,6'
        foreach ($kind in 'delete', 'edit') {
            $button = New-Object Windows.Controls.Button
            $button.Tag = $entry.Name
            $button.Margin = '8,0,0,0'
            $button.Padding = '10,4'
            [Windows.Controls.DockPanel]::SetDock($button, 'Right')
            if ($kind -eq 'edit') {
                $button.Content = Get-ZtText 'wizard.profileEdit'
                Set-ZtTip $button (Get-ZtText 'tip.profileEdit')
                $button.Add_Click({ param($sender) Open-ZtWizardProfile $sender.Tag })
            }
            else {
                $button.Content = Get-ZtText 'common.remove'
                Set-ZtTip $button (Get-ZtText 'tip.profileDelete')
                $button.Add_Click({ param($sender) Remove-ZtWizardProfile $sender.Tag })
            }
            $null = $row.Children.Add($button)
        }
        $check = New-Object Windows.Controls.CheckBox
        $check.Content = "$($entry.Name) ($(Get-ZtProfileCount $entry.Actions))"
        $check.IsChecked = $entry.Use
        $check.Tag = $entry.Name
        $check.VerticalAlignment = 'Center'
        Set-ZtTip $check (Get-ZtText 'tip.profileUse')
        $check.Add_Click({
            param($sender)
            foreach ($item in $script:ZtWizProfiles) { if ($item.Name -eq $sender.Tag) { $item.Use = [bool]$sender.IsChecked } }
            Save-ZtProfiles $script:ZtWizProfiles
            Update-ZtWizardStatus
        })
        $null = $row.Children.Add($check)
        $null = $wiz.ProfileList.Children.Add($row)
    }
}

# Speichert Einstellungen und Programme unter einem Namen. Ein vorhandener Name wird ersetzt.
function Add-ZtWizardProfile {
    $wiz = $script:ZtWiz
    $wiz.ErrorText.Text = ''
    $name = $wiz.ProfileBox.Text.Trim()
    if (-not $name) { $wiz.ErrorText.Text = Get-ZtText 'wizard.profileName'; return }
    $new = [pscustomobject]@{ Name = $name; Use = $true; Actions = @(Get-ZtWizardSelection) }
    $replaced = $false
    $list = @(foreach ($entry in $script:ZtWizProfiles) { if ($entry.Name -eq $name) { $new; $replaced = $true } else { $entry } })
    if (-not $replaced) { $list += $new }
    $script:ZtWizProfiles = $list
    Save-ZtProfiles $list
    $wiz.ProfileBox.Text = ''
    Update-ZtWizardProfiles
    Update-ZtWizardStatus
}

function Remove-ZtWizardProfile {
    param([string]$Name)
    if (-not (Show-ZtMessage -Owner $script:ZtWiz.Window -Text (Get-ZtText 'wizard.profileDeleteAsk' $Name) -Yes (Get-ZtText 'common.remove'))) { return }
    $script:ZtWizProfiles = @($script:ZtWizProfiles | Where-Object { $_.Name -ne $Name })
    Save-ZtProfiles $script:ZtWizProfiles
    Update-ZtWizardProfiles
    Update-ZtWizardStatus
}

# Übernimmt ein Profil in die Auswahl und springt zu den Einstellungen.
function Open-ZtWizardProfile {
    param([string]$Name)
    $entry = $script:ZtWizProfiles | Where-Object { $_.Name -eq $Name } | Select-Object -First 1
    foreach ($key in $script:ZtWiz.Checks.Keys) { $script:ZtWiz.Checks[$key].IsChecked = ($entry.Actions -contains $key) }
    Update-ZtWizardProfile $Name
    $script:ZtWiz.ProfileBox.Text = $Name
    Set-ZtWizardPage 2
}

# Nur wenn am neuen PC gefragt werden soll, sonst gilt allein die Auswahl im Assistenten.
function Get-ZtWizardProfileChoice {
    if (-not $script:ZtWiz.ProfileCheck.IsChecked) { return }
    return $script:ZtWizProfiles | Where-Object { $_.Use } | ForEach-Object { [pscustomobject]@{ name = $_.Name; actions = @($_.Actions) } }
}

function Confirm-ZtUnknownIso {
    $text = (Get-ZtText 'check.ask')
    return Show-ZtMessage -Owner $script:ZtWiz.Window -Text $text -Title (Get-ZtText 'check.askTitle') -Yes (Get-ZtText 'check.askYes') -Danger
}

function Set-ZtWizardSettings {
    param($Settings)
    $wiz = $script:ZtWiz
    foreach ($key in $wiz.Checks.Keys) { $wiz.Checks[$key].IsChecked = ($Settings.Actions -contains $key) }
    if ($null -ne $Settings.AskUser) { $wiz.AskRadio.IsChecked = $Settings.AskUser; $wiz.FixedRadio.IsChecked = -not $Settings.AskUser }
    foreach ($pair in @($wiz.EditionBox, $Settings.Edition), @($wiz.RegionBox, $Settings.Region)) {
        foreach ($item in $pair[0].Items) { if ($item.Tag -eq $pair[1]) { $pair[0].SelectedItem = $item } }
    }
    if ($Settings.Drivers) {
        # Eigene Ordner und die Treiber dieses PCs stehen nicht in der Datei und bleiben, wie sie sind.
        $script:ZtWizDrivers = @{ Hardware = $Settings.Drivers.Hardware; Ids = $Settings.Drivers.Ids; Folders = $script:ZtWizDrivers.Folders; ThisPc = $script:ZtWizDrivers.ThisPc }
        $wiz.DriverText.Text = Get-ZtDriverSummary $script:ZtWizDrivers
    }
    if ($Settings.OfficeLanguage) { Select-ZtOfficeBox $wiz.OfficeBox $Settings.OfficeLanguage }
    Update-ZtWizardProfile (Get-ZtText 'preset.file')
}

function Select-ZtWizardPreset {
    param([string]$Id)
    $preset = Get-ZtPresets | Where-Object { $_.id -eq $Id }
    foreach ($key in $script:ZtWiz.Checks.Keys) {
        if ($key -notlike 'prog-*') { $script:ZtWiz.Checks[$key].IsChecked = ($preset.actions -contains $key) }
    }
    Update-ZtWizardProfile
}

function Get-ZtWizardProfile {
    $ids = @(Get-ZtWizardSelection | Where-Object { $_ -notlike 'prog-*' }) -join ','
    return Get-ZtPresets | Where-Object { (@($_.actions | Sort-Object) -join ',') -eq $ids } | Select-Object -First 1
}

# Markiert das Profil, das genau zur Auswahl passt. Sonst ist keines markiert und $Other erklärt, woher sie kommt.
function Update-ZtWizardProfile {
    param([string]$Other)
    $wiz = $script:ZtWiz
    $preset = Get-ZtWizardProfile
    $wiz.MinimalRadio.IsChecked = $preset.id -eq 'minimal'
    $wiz.RecommendedRadio.IsChecked = $preset.id -eq 'empfohlen'
    $wiz.ThoroughRadio.IsChecked = $preset.id -eq 'gruendlich'
    $wiz.PresetHint.Text = if ($preset) { $preset.description } else { $Other }
}

function Set-ZtWizardPage {
    param([int]$Page)
    $wiz = $script:ZtWiz
    $script:ZtWizPage = $Page
    for ($i = 1; $i -le 6; $i++) { $wiz["Page$i"].Visibility = if ($i -eq $Page) { 'Visible' } else { 'Collapsed' } }
    $wiz.StepText.Text = (Get-ZtText 'wizard.step' $Page)
    $wiz.StepTitle.Text = Get-ZtText "wizard.title$Page"
    $wiz.ErrorText.Text = ''
    $wiz.BackButton.Visibility = if ($Page -eq 1) { 'Collapsed' } else { 'Visible' }
    $wiz.LoadButton.Visibility = if ($Page -eq 1) { 'Visible' } else { 'Collapsed' }
    $wiz.SaveButton.Visibility = if ($Page -eq 6) { 'Visible' } else { 'Collapsed' }
    $usb = [bool]$wiz.UsbRadio.IsChecked
    $wiz.NextButton.Content = if ($Page -lt 6) { (Get-ZtText 'wizard.next') } elseif ($usb) { (Get-ZtText 'wizard.doUsb') } elseif ($wiz.StickRadio.IsChecked) { (Get-ZtText 'wizard.doStick') } else { (Get-ZtText 'wizard.doIso') }
    $wiz.ProgramHint.Text = if ($wiz.AskRadio.IsChecked) { (Get-ZtText 'wizard.programsAsk') }
    else { (Get-ZtText 'wizard.programsAuto') }
    # Erst leeren, damit die verlassene Liste wieder vollständig ist.
    $wiz.SearchBox.Text = ''
    $wiz.SearchPanel.Visibility = if ($Page -in 2, 5) { 'Visible' } else { 'Collapsed' }
    $wiz.ProfilePanel.Visibility = if ($Page -eq 2) { 'Visible' } else { 'Collapsed' }
    $wiz.SearchBox.Tag = if ($Page -eq 5) { $wiz.ProgramList } else { $wiz.SettingsList }
    $wiz.PageScroll.ScrollToTop()
    Update-ZtWizardStatus
}

function Get-ZtWizardSetup {
    $wiz = $script:ZtWiz
    $ask = [bool]$wiz.AskRadio.IsChecked
    return [pscustomobject]@{
        AskUser  = $ask
        User     = $(if ($ask) { $script:ZtSetupAccount } else { $wiz.UserBox.Text.Trim() })
        Computer = $wiz.ComputerBox.Text.Trim()
        Edition  = $wiz.EditionBox.SelectedItem.Tag
        Region   = $wiz.RegionBox.SelectedItem.Tag
        Profiles = @(Get-ZtWizardProfileChoice)
        Commands = $script:ZtWizCommands
        OfficeLanguage = [string]$wiz.OfficeBox.SelectedItem.Tag
    }
}

function Get-ZtWizardSelection {
    return @($script:ZtWiz.Checks.Keys | Where-Object { $script:ZtWiz.Checks[$_].IsChecked } | Sort-Object)
}

function Get-ZtWizardSummary {
    $wiz = $script:ZtWiz
    $setup = Get-ZtWizardSetup
    $ids = Get-ZtWizardSelection
    $preset = Get-ZtWizardProfile
    $checked = if ($script:ZtWizCheck.Text) { $script:ZtWizCheck.Text } else { Get-ZtText 'check.pending' }
    $programs = @(Get-ZtActions | Where-Object { $_.id -like 'prog-*' -and $ids -contains $_.id } | ForEach-Object { $_.title })
    $lines = @(
        $(if ($wiz.UsbRadio.IsChecked) { (Get-ZtText 'summary.usb' $wiz.DriveBox.SelectedItem.Content) } else { (Get-ZtText 'summary.iso' $wiz.IsoBox.Text $checked) })
        $(if ($wiz.StickRadio.IsChecked) { (Get-ZtText 'summary.stick' $wiz.StickBox.SelectedItem.Content) })
        (Get-ZtText 'summary.windows' $wiz.EditionBox.SelectedItem.Content $wiz.RegionBox.SelectedItem.Content)
        $(if ($setup.Computer) { (Get-ZtText 'summary.computer' $setup.Computer) } else { (Get-ZtText 'summary.computerRandom') })
        $(if ($setup.AskUser) { (Get-ZtText 'summary.accountAsk') } else { (Get-ZtText 'summary.account' $setup.User) })
        (Get-ZtText 'summary.drivers' (Get-ZtDriverSummary $script:ZtWizDrivers))
        $(if ($wiz.ProfileCheck.IsChecked) { (Get-ZtText 'summary.profileAsk' (@($setup.Profiles | ForEach-Object { $_.name }) -join ', ')) }
        else {
            (Get-ZtText 'summary.profile' $(if ($preset) { $preset.title } else { Get-ZtText 'preset.custom' }))
            (Get-ZtText 'summary.actions' ($ids.Count - $programs.Count))
            if ($programs.Count) { (Get-ZtText 'summary.programs' ($programs -join ', ')) } else { (Get-ZtText 'summary.programsNone') }
        })
        $(if (@(Get-ZtCommandLines $setup.Commands).Count) { (Get-ZtText 'summary.commands' @(Get-ZtCommandLines $setup.Commands).Count) })
        ''
        (Get-ZtText 'summary.note')
    )
    return @($lines | Where-Object { $null -ne $_ }) -join "`n"
}

# Solange Download oder Prüfung laufen, geht es weiter. Eine unbestätigte ISO braucht eine Zustimmung.
function Assert-ZtWizardIso {
    if (-not $script:ZtWiz.IsoBox.Text) { throw (Get-ZtText 'wizard.needIso') }
    if ($script:ZtWizCheck.Status -ne 'unknown') { return }
    if (-not (Confirm-ZtUnknownIso)) { throw (Get-ZtText 'wizard.needOriginal') }
    $script:ZtWizCheck.Status = 'accepted'
}

# Prüft nur, was auf der aktuellen Seite steht, damit der Hinweis an der richtigen Stelle erscheint.
function Test-ZtWizardPage {
    $wiz = $script:ZtWiz
    switch ($script:ZtWizPage) {
        1 {
            if ($wiz.UsbRadio.IsChecked -and -not $wiz.DriveBox.SelectedItem) { throw (Get-ZtText 'wizard.needDrive') }
            if ($wiz.UsbRadio.IsChecked) { return }
            Assert-ZtWizardIso
            if ($wiz.StickRadio.IsChecked -and -not $wiz.StickBox.SelectedItem) { throw (Get-ZtText 'wizard.needStick') }
        }
        3 { Assert-ZtComputerName $wiz.ComputerBox.Text.Trim() }
        4 {
            $setup = Get-ZtWizardSetup
            if (-not $setup.AskUser -and $setup.User -eq $script:ZtSetupAccount) { throw (Get-ZtText 'wizard.nameReserved' $script:ZtSetupAccount) }
            Assert-ZtSetup $setup
        }
        6 {
            if ($wiz.ProfileCheck.IsChecked -and @(Get-ZtWizardProfileChoice).Count -lt 2) { throw (Get-ZtText 'wizard.needProfiles') }
            if ($wiz.UsbRadio.IsChecked) { return }
            if ($script:ZtWizCheck.Status -in 'downloading', 'running') { throw (Get-ZtText 'wizard.checking') }
            # Eine andere ISO wählt man in Schritt 1.
            try { Assert-ZtWizardIso } catch { Set-ZtWizardPage 1; throw }
        }
    }
}

function Confirm-ZtErase {
    param([string]$Title)
    $text = (Get-ZtText 'wizard.eraseAsk' $Title)
    return Show-ZtMessage -Owner $script:ZtWiz.Window -Text $text -Title (Get-ZtText 'wizard.erase') -Yes (Get-ZtText 'wizard.erase') -Danger
}

function Step-ZtWizard {
    $wiz = $script:ZtWiz
    try { Test-ZtWizardPage }
    catch {
        $wiz.ErrorText.Text = $_.Exception.Message
        return
    }
    if ($script:ZtWizPage -lt 6) { Set-ZtWizardPage ($script:ZtWizPage + 1); return }

    $media = @{ Setup = Get-ZtWizardSetup; OutputIso = ''; Drivers = $script:ZtWizDrivers }
    if ($wiz.UsbRadio.IsChecked) {
        $mode = 'usb'
        $media.Path = $wiz.DriveBox.SelectedItem.Tag
    }
    elseif ($wiz.StickRadio.IsChecked) {
        if (-not (Confirm-ZtErase $wiz.StickBox.SelectedItem.Content)) { return }
        $mode = 'stick'
        $media.Path = $wiz.IsoBox.Text
        $media.StickKey = $wiz.StickBox.SelectedItem.Tag
    }
    else {
        $dialog = New-Object Microsoft.Win32.SaveFileDialog
        $dialog.Title = (Get-ZtText 'wizard.isoSave')
        $dialog.Filter = "$(Get-ZtText 'common.isoFile') (*.iso)|*.iso"
        $dialog.FileName = 'ZeroTouchWin.iso'
        if (-not $dialog.ShowDialog($wiz.Window)) { return }
        $mode = 'iso'
        $media.Path = $wiz.IsoBox.Text
        $media.OutputIso = $dialog.FileName
    }
    Export-ZtWizardChoices
    $script:ZtWizResult = @{ Mode = $mode; Ids = (Get-ZtWizardSelection); Media = $media }
    $wiz.Window.Close()
}

# --- Auswahl für den nächsten Stick merken ------------------------------------

function Export-ZtWizardChoices {
    $setup = Get-ZtWizardSetup
    $json = [pscustomobject]@{
        version = 2; askUser = $setup.AskUser; user = $script:ZtWiz.UserBox.Text.Trim(); computer = $setup.Computer
        edition = $setup.Edition; region = $setup.Region; actions = @(Get-ZtWizardSelection)
        askProfile = [bool]$script:ZtWiz.ProfileCheck.IsChecked
        commands = [string]$script:ZtWizCommands
        officeLanguage = $setup.OfficeLanguage
        drivers = [ordered]@{
            hardware = @($script:ZtWizDrivers.Hardware); ids = @($script:ZtWizDrivers.Ids); folders = @($script:ZtWizDrivers.Folders)
            thisPc = [bool]$script:ZtWizDrivers.ThisPc; known = @(Get-ZtHardware | ForEach-Object { $_.id })
        }
    } | ConvertTo-Json -Depth 4
    [IO.File]::WriteAllText((Join-Path $script:ZtDataDir 'assistent.json'), $json, (New-Object Text.UTF8Encoding $false))
}

function Import-ZtWizardChoices {
    $file = Join-Path $script:ZtDataDir 'assistent.json'
    if (-not (Test-Path -LiteralPath $file)) { return }
    try { $saved = Read-ZtJson $file }
    catch { Write-Zt (Get-ZtText 'wizard.savedBad' $_.Exception.Message) -Level warn; return }
    $wiz = $script:ZtWiz
    $wiz.FixedRadio.IsChecked = -not $saved.askUser
    $wiz.AskRadio.IsChecked = [bool]$saved.askUser
    $wiz.UserBox.Text = [string]$saved.user
    $wiz.ComputerBox.Text = [string]$saved.computer
    foreach ($pair in @($wiz.EditionBox, $saved.edition), @($wiz.RegionBox, $saved.region)) {
        foreach ($item in $pair[0].Items) { if ($item.Tag -eq $pair[1]) { $pair[0].SelectedItem = $item } }
    }
    foreach ($key in $wiz.Checks.Keys) { $wiz.Checks[$key].IsChecked = (@($saved.actions) -contains $key) }
    $wiz.ProfileCheck.IsChecked = $saved.askProfile -eq $true
    $script:ZtWizCommands = [string]$saved.commands
    Select-ZtOfficeBox $wiz.OfficeBox ([string]$saved.officeLanguage)
    $script:ZtWizDrivers = ConvertTo-ZtDriverChoice $saved.drivers
    # Bis 0.6.0 waren NVIDIA App und AMD Software nicht in jedem Profil. Einmal nachtragen, danach zählt die eigene Wahl.
    if ([int]$saved.version -lt 2) { foreach ($key in 'driver-nvidia', 'driver-amd') { $wiz.Checks[$key].IsChecked = $true } }
    Update-ZtWizardProfile (Get-ZtText 'preset.last')
}
