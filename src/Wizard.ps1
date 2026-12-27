# Assistent für dich als Ersteller: führt in sechs Schritten zum fertigen Stick oder zur ISO.

function Initialize-ZtWizard {
    $script:ZtWiz = Import-ZtWindow 'Wizard'
    $wiz = $script:ZtWiz
    $script:ZtWizPage = 1
    $script:ZtWizResult = $null
    $script:ZtWizCheck = @{ Job = $null; Status = 'none'; Text = '' }
    $actions = Get-ZtActions
    $wiz.Checks = Add-ZtActionList -Panel $wiz.SettingsList -Actions @($actions | Where-Object { $_.id -notlike 'prog-*' }) -OnClick { $script:ZtWiz.PresetHint.Text = (Get-ZtText 'preset.custom') }
    $programs = Add-ZtActionList -Panel $wiz.ProgramList -Actions @($actions | Where-Object { $_.id -like 'prog-*' })
    foreach ($key in $programs.Keys) { $wiz.Checks[$key] = $programs[$key] }

    foreach ($key in $script:ZtEditions.Keys) { Add-ZtComboItem -Box $wiz.EditionBox -Text (Get-ZtEditionTitle $key) -Tag $key }
    $regions = @($script:ZtRegions.Keys | ForEach-Object { [pscustomobject]@{ Key = $_; Title = Get-ZtRegionTitle $_ } } | Sort-Object Title)
    foreach ($region in $regions) { Add-ZtComboItem -Box $wiz.RegionBox -Text $region.Title -Tag $region.Key }
    $wiz.EditionBox.SelectedIndex = 0
    $wiz.RegionBox.SelectedIndex = [array]::IndexOf(@($regions | ForEach-Object { $_.Key }), (Get-ZtDefaultRegion))
    Select-ZtWizardPreset 'empfohlen'
    Import-ZtWizardChoices

    foreach ($name in 'StickRadio', 'UsbRadio', 'IsoRadio') { $wiz[$name].Add_Checked({ Update-ZtWizardMedium }) }
    foreach ($name in 'AskRadio', 'FixedRadio') { $wiz[$name].Add_Checked({ $script:ZtWiz.UserBox.IsEnabled = [bool]$script:ZtWiz.FixedRadio.IsChecked }) }
    $wiz.UserBox.IsEnabled = [bool]$wiz.FixedRadio.IsChecked
    $script:ZtWizDrivers = Get-ZtDefaultDrivers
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
            $file = Show-ZtDownload -Owner $script:ZtWiz.Window
            if ($file) { Set-ZtWizardIso $file }
        }
        catch { $script:ZtWiz.ErrorText.Text = $_.Exception.Message }
    })
    $script:ZtWizTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtWizTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $script:ZtWizTimer.Add_Tick({ Update-ZtWizardCheck })
    $wiz.Window.Add_Closed({ $script:ZtWizTimer.Stop(); Stop-ZtIsoHash $script:ZtWizCheck.Job })
    $wiz.LoadButton.Add_Click({
        $settings = Open-ZtSettingsDialog $script:ZtWiz.Window
        if ($settings) { Set-ZtWizardSettings $settings }
    })
    $wiz.SaveButton.Add_Click({ Save-ZtSettingsDialog -Owner $script:ZtWiz.Window -ActionIds (Get-ZtWizardSelection) -Setup (Get-ZtWizardSetup) })
    $wiz.CleanButton.Add_Click({
        $item = $script:ZtWiz.DriveBox.SelectedItem
        if (-not $item) { return }
        if (Show-ZtMessage -Owner $script:ZtWiz.Window -Text (Get-ZtText 'wizard.cleanAsk' $item.Tag) -Yes (Get-ZtText 'wizard.cleanYes')) {
            $script:ZtWizResult = @{ Mode = 'clean'; Ids = @(); Media = @{ Path = $item.Tag } }
            $script:ZtWiz.Window.Close()
        }
    })
    $wiz.RecommendedButton.Add_Click({ Select-ZtWizardPreset 'empfohlen' })
    $wiz.MinimalButton.Add_Click({ Select-ZtWizardPreset 'minimal' })
    $wiz.ThoroughButton.Add_Click({ Select-ZtWizardPreset 'gruendlich' })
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

# Nichts ist vorausgewählt: Welcher Stick gelöscht wird, soll eine bewusste Entscheidung sein.
function Update-ZtStickList {
    $wiz = $script:ZtWiz
    $wiz.StickBox.Items.Clear()
    try { foreach ($stick in Get-ZtSticks) { Add-ZtComboItem -Box $wiz.StickBox -Text $stick.Title -Tag $stick.Key } }
    catch { $wiz.StickHint.Text = (Get-ZtText 'wizard.drivesFailed' $_.Exception.Message); return }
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

# --- Echtheit der ISO -------------------------------------------------------

function Set-ZtWizardIso {
    param([string]$Path)
    Stop-ZtIsoHash $script:ZtWizCheck.Job
    $script:ZtWiz.IsoBox.Text = $Path
    $script:ZtWiz.ErrorText.Text = ''
    $script:ZtWizCheck = @{ Job = (Start-ZtIsoHash $Path); Status = 'running'; Text = '' }
    $script:ZtWiz.CheckProgress.Visibility = 'Visible'
    $script:ZtWizTimer.Start()
    Update-ZtWizardCheck
}

function Update-ZtWizardCheck {
    $wiz = $script:ZtWiz
    $check = $script:ZtWizCheck
    Set-ZtTextColor $wiz.CheckText 'Muted'
    if (-not $check.Job.Done) {
        $wiz.CheckProgress.Value = $check.Job.Percent
        $wiz.CheckText.Text = (Get-ZtText 'check.running' $check.Job.Percent)
        return
    }
    $script:ZtWizTimer.Stop()
    $wiz.CheckProgress.Visibility = 'Collapsed'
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
    $wiz.PresetHint.Text = (Get-ZtText 'preset.file')
}

function Select-ZtWizardPreset {
    param([string]$Id)
    $preset = Get-ZtPresets | Where-Object { $_.id -eq $Id }
    foreach ($key in $script:ZtWiz.Checks.Keys) {
        if ($key -notlike 'prog-*') { $script:ZtWiz.Checks[$key].IsChecked = ($preset.actions -contains $key) }
    }
    $script:ZtWiz.PresetHint.Text = "$($preset.title): $($preset.description)"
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
    if ($Page -eq 6) { $wiz.SummaryText.Text = Get-ZtWizardSummary }
    # Erst leeren, damit die verlassene Liste wieder vollständig ist.
    $wiz.SearchBox.Text = ''
    $wiz.SearchPanel.Visibility = if ($Page -in 4, 5) { 'Visible' } else { 'Collapsed' }
    $wiz.SearchBox.Tag = if ($Page -eq 5) { $wiz.ProgramList } else { $wiz.SettingsList }
    $wiz.PageScroll.ScrollToTop()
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
    }
}

function Get-ZtWizardSelection {
    return @($script:ZtWiz.Checks.Keys | Where-Object { $script:ZtWiz.Checks[$_].IsChecked } | Sort-Object)
}

function Get-ZtWizardSummary {
    $wiz = $script:ZtWiz
    $setup = Get-ZtWizardSetup
    $ids = Get-ZtWizardSelection
    $programs = @(Get-ZtActions | Where-Object { $_.id -like 'prog-*' -and $ids -contains $_.id } | ForEach-Object { $_.title })
    $lines = @(
        $(if ($wiz.UsbRadio.IsChecked) { (Get-ZtText 'summary.usb' $wiz.DriveBox.SelectedItem.Content) } else { (Get-ZtText 'summary.iso' $wiz.IsoBox.Text $script:ZtWizCheck.Text) })
        $(if ($wiz.StickRadio.IsChecked) { (Get-ZtText 'summary.stick' $wiz.StickBox.SelectedItem.Content) })
        (Get-ZtText 'summary.windows' $wiz.EditionBox.SelectedItem.Content $wiz.RegionBox.SelectedItem.Content)
        $(if ($setup.Computer) { (Get-ZtText 'summary.computer' $setup.Computer) } else { (Get-ZtText 'summary.computerRandom') })
        $(if ($setup.AskUser) { (Get-ZtText 'summary.accountAsk') } else { (Get-ZtText 'summary.account' $setup.User) })
        (Get-ZtText 'summary.drivers' (Get-ZtDriverSummary $script:ZtWizDrivers))
        (Get-ZtText 'summary.actions' ($ids.Count - $programs.Count))
        $(if ($programs.Count) { (Get-ZtText 'summary.programs' ($programs -join ', ')) } else { (Get-ZtText 'summary.programsNone') })
        ''
        (Get-ZtText 'summary.note')
    )
    return @($lines | Where-Object { $null -ne $_ }) -join "`n"
}

# Prüft nur, was auf der aktuellen Seite steht, damit der Hinweis an der richtigen Stelle erscheint.
function Test-ZtWizardPage {
    $wiz = $script:ZtWiz
    switch ($script:ZtWizPage) {
        1 {
            if ($wiz.UsbRadio.IsChecked -and -not $wiz.DriveBox.SelectedItem) { throw (Get-ZtText 'wizard.needDrive') }
            if ($wiz.UsbRadio.IsChecked) { return }
            if (-not $wiz.IsoBox.Text) { throw (Get-ZtText 'wizard.needIso') }
            switch ($script:ZtWizCheck.Status) {
                'running' { throw (Get-ZtText 'wizard.checking') }
                'unknown' {
                    if (-not (Confirm-ZtUnknownIso)) { throw (Get-ZtText 'wizard.needOriginal') }
                    $script:ZtWizCheck.Status = 'accepted'
                }
            }
            if ($wiz.StickRadio.IsChecked -and -not $wiz.StickBox.SelectedItem) { throw (Get-ZtText 'wizard.needStick') }
        }
        2 { Assert-ZtComputerName $wiz.ComputerBox.Text.Trim() }
        3 {
            $setup = Get-ZtWizardSetup
            if (-not $setup.AskUser -and $setup.User -eq $script:ZtSetupAccount) { throw (Get-ZtText 'wizard.nameReserved' $script:ZtSetupAccount) }
            Assert-ZtSetup $setup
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
    catch { $wiz.ErrorText.Text = $_.Exception.Message; return }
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
        askUser = $setup.AskUser; user = $script:ZtWiz.UserBox.Text.Trim(); computer = $setup.Computer
        edition = $setup.Edition; region = $setup.Region; actions = @(Get-ZtWizardSelection)
    } | ConvertTo-Json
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
    $wiz.PresetHint.Text = (Get-ZtText 'preset.last')
}
