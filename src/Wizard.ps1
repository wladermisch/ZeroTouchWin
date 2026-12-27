# Assistent für dich als Ersteller: führt in sechs Schritten zum fertigen Stick oder zur ISO.

$script:ZtWizardTitles = 'Was möchtest du erstellen?', 'Windows', 'Benutzerkonto', 'Aufräumen und Einstellungen', 'Programme', 'Passt alles?'

function Initialize-ZtWizard {
    $script:ZtWiz = Import-ZtWindow 'Wizard'
    $wiz = $script:ZtWiz
    $script:ZtWizPage = 1
    $script:ZtWizResult = $null
    $script:ZtWizCheck = @{ Job = $null; Status = 'none'; Text = '' }
    $actions = Get-ZtActions
    $wiz.Checks = Add-ZtActionList -Panel $wiz.SettingsList -Actions @($actions | Where-Object { $_.id -notlike 'prog-*' }) -OnClick { $script:ZtWiz.PresetHint.Text = 'Eigene Auswahl' }
    $programs = Add-ZtActionList -Panel $wiz.ProgramList -Actions @($actions | Where-Object { $_.id -like 'prog-*' })
    foreach ($key in $programs.Keys) { $wiz.Checks[$key] = $programs[$key] }

    foreach ($key in $script:ZtEditions.Keys) { Add-ZtComboItem -Box $wiz.EditionBox -Text $script:ZtEditions[$key].Title -Tag $key }
    foreach ($key in $script:ZtRegions.Keys) { Add-ZtComboItem -Box $wiz.RegionBox -Text $script:ZtRegions[$key].Title -Tag $key }
    $wiz.EditionBox.SelectedIndex = 0
    $wiz.RegionBox.SelectedIndex = 0
    Select-ZtWizardPreset 'empfohlen'
    Import-ZtWizardChoices

    foreach ($name in 'StickRadio', 'UsbRadio', 'IsoRadio') { $wiz[$name].Add_Checked({ Update-ZtWizardMedium }) }
    foreach ($name in 'AskRadio', 'FixedRadio') { $wiz[$name].Add_Checked({ $script:ZtWiz.UserBox.IsEnabled = [bool]$script:ZtWiz.FixedRadio.IsChecked }) }
    $wiz.UserBox.IsEnabled = [bool]$wiz.FixedRadio.IsChecked
    $wiz.RefreshButton.Add_Click({ Update-ZtDrives })
    $wiz.StickRefreshButton.Add_Click({ Update-ZtStickList })
    $wiz.IsoButton.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Title = 'Original-ISO von Windows 11 wählen'
        $dialog.Filter = 'ISO-Datei (*.iso)|*.iso'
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
        if ([Windows.MessageBox]::Show($script:ZtWiz.Window, "ZeroTouchWin von $($item.Tag) entfernen? Der normale Installationsstick bleibt erhalten.", 'ZeroTouchWin', 'YesNo', 'Question') -eq 'Yes') {
            $script:ZtWizResult = @{ Mode = 'clean'; Ids = @(); Media = @{ Path = $item.Tag } }
            $script:ZtWiz.Window.Close()
        }
    })
    $wiz.RecommendedButton.Add_Click({ Select-ZtWizardPreset 'empfohlen' })
    $wiz.MinimalButton.Add_Click({ Select-ZtWizardPreset 'minimal' })
    $wiz.ThoroughButton.Add_Click({ Select-ZtWizardPreset 'gruendlich' })
    $wiz.BackButton.Add_Click({ Set-ZtWizardPage ($script:ZtWizPage - 1) })
    $wiz.NextButton.Add_Click({ Step-ZtWizard })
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
    catch { $wiz.StickHint.Text = "Die Laufwerke ließen sich nicht lesen: $($_.Exception.Message)"; return }
    $wiz.StickHint.Text = if ($wiz.StickBox.Items.Count) { 'Externe Festplatten und SSDs erscheinen zum Schutz deiner Daten nicht. Von großen Sticks werden 32 GB genutzt.' }
    else { 'Kein passender Stick gefunden. Nötig sind mindestens 8 GB, für aktuelle ISOs besser 16 GB. Externe Festplatten und SSDs erscheinen zum Schutz deiner Daten nicht.' }
}

function Update-ZtDrives {
    $box = $script:ZtWiz.DriveBox
    $box.Items.Clear()
    foreach ($drive in Get-ZtMediaDrives) { Add-ZtComboItem -Box $box -Text $drive.Title -Tag $drive.Path }
    if ($box.Items.Count) { $box.SelectedIndex = 0 }
    $script:ZtWiz.DriveHint.Text = if ($box.Items.Count) { 'Der Stick wird nicht formatiert, vorhandene Dateien bleiben erhalten.' }
    else { 'Kein Installationsstick gefunden. Erstelle ihn zuerst mit dem Media Creation Tool von Microsoft und klicke dann auf „Aktualisieren“.' }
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
    $wiz.CheckText.Foreground = '#5A6472'
    if (-not $check.Job.Done) {
        $wiz.CheckProgress.Value = $check.Job.Percent
        $wiz.CheckText.Text = "Prüfsumme wird berechnet: $($check.Job.Percent) %"
        return
    }
    $script:ZtWizTimer.Stop()
    $wiz.CheckProgress.Visibility = 'Collapsed'
    $known = if ($check.Job.Hash) { Find-ZtKnownIso $check.Job.Hash }
    if ($known) {
        $check.Status = 'ok'
        $check.Text = "Original von Microsoft ($(@($known.release, $known.language | Where-Object { $_ }) -join ', '))"
        $wiz.CheckText.Text = "✓ $($check.Text)"
        $wiz.CheckText.Foreground = '#18733B'
    }
    else {
        $check.Status = 'unknown'
        $check.Text = 'NICHT als Original bestätigt'
        $reason = if ($check.Job.Error) { "Die Datei ließ sich nicht prüfen: $($check.Job.Error)" }
        else { "Die Prüfsumme steht nicht in der Liste von Microsoft. Die ISO kann verändert, beschädigt oder eine andere Ausgabe sein.`nSHA256: $($check.Job.Hash)" }
        $wiz.CheckText.Text = "⚠ Nicht als Original bestätigt. $reason"
        $wiz.CheckText.Foreground = '#B42318'
    }
    Write-Zt "ISO $($wiz.IsoBox.Text): $($check.Text), SHA256 $($check.Job.Hash) $($check.Job.Error)"
    Stop-ZtIsoHash $check.Job
}

function Confirm-ZtUnknownIso {
    $text = "Diese ISO ist nicht als Original von Microsoft bestätigt.`n`nEine veränderte ISO kann Schadsoftware enthalten, die auf jedem damit installierten PC landet. Harmlos ist die Warnung bei ISOs aus dem Media Creation Tool, bei Insider- und Firmenversionen und bei älteren Ausgaben.`n`nTrotzdem mit dieser ISO weitermachen?"
    return [Windows.MessageBox]::Show($script:ZtWiz.Window, $text, 'Vorsicht, ISO nicht bestätigt', 'YesNo', 'Warning', 'No') -eq 'Yes'
}

function Set-ZtWizardSettings {
    param($Settings)
    $wiz = $script:ZtWiz
    foreach ($key in $wiz.Checks.Keys) { $wiz.Checks[$key].IsChecked = ($Settings.Actions -contains $key) }
    if ($null -ne $Settings.AskUser) { $wiz.AskRadio.IsChecked = $Settings.AskUser; $wiz.FixedRadio.IsChecked = -not $Settings.AskUser }
    foreach ($pair in @($wiz.EditionBox, $Settings.Edition), @($wiz.RegionBox, $Settings.Region)) {
        foreach ($item in $pair[0].Items) { if ($item.Tag -eq $pair[1]) { $pair[0].SelectedItem = $item } }
    }
    $wiz.PresetHint.Text = 'Auswahl aus der geladenen Datei'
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
    $wiz.StepText.Text = "Schritt $Page von 6"
    $wiz.StepTitle.Text = $script:ZtWizardTitles[$Page - 1]
    $wiz.ErrorText.Text = ''
    $wiz.BackButton.Visibility = if ($Page -eq 1) { 'Collapsed' } else { 'Visible' }
    $wiz.LoadButton.Visibility = if ($Page -eq 1) { 'Visible' } else { 'Collapsed' }
    $wiz.SaveButton.Visibility = if ($Page -eq 6) { 'Visible' } else { 'Collapsed' }
    $usb = [bool]$wiz.UsbRadio.IsChecked
    $wiz.NextButton.Content = if ($Page -lt 6) { 'Weiter' } elseif ($usb) { 'Stick ergänzen' } elseif ($wiz.StickRadio.IsChecked) { 'Stick erstellen' } else { 'ISO erstellen' }
    $wiz.ProgramHint.Text = if ($wiz.AskRadio.IsChecked) { 'Diese Programme sind am neuen PC vorausgewählt. Der Nutzer kann dort einzelne abwählen.' }
    else { 'Diese Programme werden automatisch installiert.' }
    if ($Page -eq 6) { $wiz.SummaryText.Text = Get-ZtWizardSummary }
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
        $(if ($wiz.UsbRadio.IsChecked) { "Medium: $($wiz.DriveBox.SelectedItem.Content)" } else { "Vorlage: $($wiz.IsoBox.Text)`nPrüfung: $($script:ZtWizCheck.Text)" })
        $(if ($wiz.StickRadio.IsChecked) { "Stick: $($wiz.StickBox.SelectedItem.Content), WIRD KOMPLETT GELÖSCHT" })
        "Windows: $($wiz.EditionBox.SelectedItem.Content), $($wiz.RegionBox.SelectedItem.Content)"
        $(if ($setup.Computer) { "PC-Name: $($setup.Computer)" } else { 'PC-Name: zufällig' })
        $(if ($setup.AskUser) { 'Konto: wird am neuen PC gefragt' } else { "Konto: $($setup.User)" })
        "Aufräumen und Einstellungen: $($ids.Count - $programs.Count) Aktionen"
        $(if ($programs.Count) { "Programme: $($programs -join ', ')" } else { 'Programme: keine' })
        ''
        'Am neuen PC musst du nur noch vom Medium starten und die Partition wählen. Achtung: Dabei können Daten auf diesem PC gelöscht werden.'
    )
    return @($lines | Where-Object { $null -ne $_ }) -join "`n"
}

# Prüft nur, was auf der aktuellen Seite steht, damit der Hinweis an der richtigen Stelle erscheint.
function Test-ZtWizardPage {
    $wiz = $script:ZtWiz
    switch ($script:ZtWizPage) {
        1 {
            if ($wiz.UsbRadio.IsChecked -and -not $wiz.DriveBox.SelectedItem) { throw 'Bitte zuerst einen Installationsstick auswählen.' }
            if ($wiz.UsbRadio.IsChecked) { return }
            if (-not $wiz.IsoBox.Text) { throw 'Bitte zuerst eine Windows-11-ISO auswählen.' }
            switch ($script:ZtWizCheck.Status) {
                'running' { throw 'Die ISO wird noch geprüft. Bitte einen Moment warten.' }
                'unknown' {
                    if (-not (Confirm-ZtUnknownIso)) { throw 'Bitte eine Original-ISO wählen oder bei Microsoft herunterladen.' }
                    $script:ZtWizCheck.Status = 'accepted'
                }
            }
            if ($wiz.StickRadio.IsChecked -and -not $wiz.StickBox.SelectedItem) { throw 'Bitte einen USB-Stick auswählen.' }
        }
        2 { Assert-ZtComputerName $wiz.ComputerBox.Text.Trim() }
        3 {
            $setup = Get-ZtWizardSetup
            if (-not $setup.AskUser -and $setup.User -eq $script:ZtSetupAccount) { throw "Der Name $($script:ZtSetupAccount) ist für die Einrichtung reserviert." }
            Assert-ZtSetup $setup
        }
    }
}

function Confirm-ZtErase {
    param([string]$Title)
    $text = "ALLE Daten auf diesem Stick werden gelöscht:`n`n$Title`n`nDas lässt sich nicht rückgängig machen. Fortfahren?"
    return [Windows.MessageBox]::Show($script:ZtWiz.Window, $text, 'Stick löschen', 'YesNo', 'Warning', 'No') -eq 'Yes'
}

function Step-ZtWizard {
    $wiz = $script:ZtWiz
    try { Test-ZtWizardPage }
    catch { $wiz.ErrorText.Text = $_.Exception.Message; return }
    if ($script:ZtWizPage -lt 6) { Set-ZtWizardPage ($script:ZtWizPage + 1); return }

    $media = @{ Setup = Get-ZtWizardSetup; OutputIso = '' }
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
        $dialog.Title = 'Neue ISO speichern'
        $dialog.Filter = 'ISO-Datei (*.iso)|*.iso'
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
    catch { Write-Zt "Gespeicherte Auswahl ist unlesbar und wird ignoriert: $($_.Exception.Message)" -Level warn; return }
    $wiz = $script:ZtWiz
    $wiz.FixedRadio.IsChecked = -not $saved.askUser
    $wiz.AskRadio.IsChecked = [bool]$saved.askUser
    $wiz.UserBox.Text = [string]$saved.user
    $wiz.ComputerBox.Text = [string]$saved.computer
    foreach ($pair in @($wiz.EditionBox, $saved.edition), @($wiz.RegionBox, $saved.region)) {
        foreach ($item in $pair[0].Items) { if ($item.Tag -eq $pair[1]) { $pair[0].SelectedItem = $item } }
    }
    foreach ($key in $wiz.Checks.Keys) { $wiz.Checks[$key].IsChecked = (@($saved.actions) -contains $key) }
    $wiz.PresetHint.Text = 'Deine Auswahl vom letzten Mal'
}
