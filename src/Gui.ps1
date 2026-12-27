# WPF-Oberfläche. Die Arbeit läuft in einem eigenen Runspace, damit das Fenster bedienbar bleibt.

function Import-ZtWindow {
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    [xml]$xaml = Get-Content -LiteralPath (Join-Path $script:ZtRoot 'ui/MainWindow.xaml') -Raw -Encoding UTF8
    $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $ui = @{ Window = $window; Checks = @{} }
    foreach ($node in $xaml.SelectNodes('//*[@Name]')) {
        $name = $node.GetAttribute('Name')
        $ui[$name] = $window.FindName($name)
    }
    return $ui
}

function New-ZtText {
    param([string]$Text, [double]$Size = 13, [string]$Color = '#1B1F24', [string]$Weight = 'Normal')
    $block = New-Object Windows.Controls.TextBlock
    $block.Text = $Text
    $block.FontSize = $Size
    $block.FontWeight = $Weight
    $block.Foreground = $Color
    $block.TextWrapping = 'Wrap'
    return $block
}

function Add-ZtActionList {
    param($Ui)
    $actions = Get-ZtActions
    foreach ($category in ($actions | ForEach-Object { $_.category } | Select-Object -Unique)) {
        $header = New-ZtText -Text $category -Size 16 -Weight 'SemiBold'
        $header.Margin = '0,14,0,6'
        $null = $Ui.ActionList.Children.Add($header)
        foreach ($action in ($actions | Where-Object { $_.category -eq $category })) {
            $content = New-Object Windows.Controls.StackPanel
            $null = $content.Children.Add((New-ZtText -Text $action.title))
            $null = $content.Children.Add((New-ZtText -Text $action.description -Size 12 -Color '#5A6472'))
            $check = New-Object Windows.Controls.CheckBox
            $check.Content = $content
            $check.Margin = '0,4,12,6'
            $check.Add_Click({ $script:ZtUi.PresetHint.Text = 'Eigene Auswahl'; Update-ZtCount })
            $Ui.Checks[$action.id] = $check
            $null = $Ui.ActionList.Children.Add($check)
        }
    }
}

function Get-ZtSelection {
    return @($script:ZtUi.Checks.Keys | Where-Object { $script:ZtUi.Checks[$_].IsChecked })
}

function Update-ZtCount {
    $count = (Get-ZtSelection).Count
    $target = Get-ZtTarget
    $script:ZtUi.StartButton.Content = switch ($target) {
        'usb' { "Stick vorbereiten ($count Aktionen)" }
        'iso' { "ISO erstellen ($count Aktionen)" }
        default { if ($count -eq 1) { '1 Aktion starten' } else { "$count Aktionen starten" } }
    }
    $script:ZtUi.StartButton.IsEnabled = $count -gt 0
}

function Get-ZtTarget {
    if ($script:ZtUi.TargetUsb.IsChecked) { return 'usb' }
    if ($script:ZtUi.TargetIso.IsChecked) { return 'iso' }
    return 'pc'
}

function Update-ZtTarget {
    $ui = $script:ZtUi
    $target = Get-ZtTarget
    $ui.PcPanel.Visibility = if ($target -eq 'pc') { 'Visible' } else { 'Collapsed' }
    $ui.SetupPanel.Visibility = if ($target -eq 'pc') { 'Collapsed' } else { 'Visible' }
    $ui.UsbPanel.Visibility = if ($target -eq 'usb') { 'Visible' } else { 'Collapsed' }
    $ui.IsoPanel.Visibility = if ($target -eq 'iso') { 'Visible' } else { 'Collapsed' }
    if ($target -eq 'usb') { Update-ZtDrives }
    Update-ZtCount
}

function Update-ZtDrives {
    $box = $script:ZtUi.DriveBox
    $box.Items.Clear()
    foreach ($drive in Get-ZtMediaDrives) { Add-ZtComboItem -Box $box -Text $drive.Title -Tag $drive.Path }
    if ($box.Items.Count) { $box.SelectedIndex = 0 }
    $script:ZtUi.DriveHint.Text = if ($box.Items.Count) { 'Vorhandene Dateien auf dem Stick bleiben erhalten.' }
    else { 'Kein Installationsstick gefunden. Erstelle ihn zuerst mit dem Media Creation Tool von Microsoft und aktualisiere dann.' }
}

function Add-ZtComboItem {
    param($Box, [string]$Text, [string]$Tag)
    $item = New-Object Windows.Controls.ComboBoxItem
    $item.Content = $Text
    $item.Tag = $Tag
    $null = $Box.Items.Add($item)
}

# Prüft alle Angaben, bevor der Hintergrundlauf beginnt. Gibt bei Abbruch nichts zurück.
function Read-ZtMediaRequest {
    param([string]$Target)
    $ui = $script:ZtUi
    $setup = [pscustomobject]@{
        User     = $ui.UserBox.Text.Trim()
        Computer = $ui.ComputerBox.Text.Trim()
        Edition  = $ui.EditionBox.SelectedItem.Tag
        Region   = $ui.RegionBox.SelectedItem.Tag
    }
    Assert-ZtSetup $setup
    if ($Target -eq 'usb') {
        if (-not $ui.DriveBox.SelectedItem) { throw 'Bitte zuerst einen Installationsstick auswählen.' }
        return @{ Mode = 'usb'; Setup = $setup; Path = $ui.DriveBox.SelectedItem.Tag; OutputIso = '' }
    }
    if (-not $ui.IsoBox.Text) { throw 'Bitte zuerst eine Windows-11-ISO auswählen.' }
    $dialog = New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Title = 'Neue ISO speichern'
    $dialog.Filter = 'ISO-Datei (*.iso)|*.iso'
    $dialog.FileName = 'ZeroTouchWin.iso'
    if (-not $dialog.ShowDialog($ui.Window)) { return }
    return @{ Mode = 'iso'; Setup = $setup; Path = $ui.IsoBox.Text; OutputIso = $dialog.FileName }
}

function Select-ZtPreset {
    param([string]$Id)
    $preset = Get-ZtPresets | Where-Object { $_.id -eq $Id }
    # Ausgewählte Programme bleiben beim Wechsel des Profils erhalten.
    foreach ($key in $script:ZtUi.Checks.Keys) {
        if ($key -notlike 'prog-*') { $script:ZtUi.Checks[$key].IsChecked = ($preset.actions -contains $key) }
    }
    $script:ZtUi.PresetHint.Text = "$($preset.title): $($preset.description)"
    Update-ZtCount
}

function Set-ZtBusy {
    param([bool]$Busy)
    $ui = $script:ZtUi
    foreach ($name in 'SidePanel', 'ActionList') { $ui[$name].IsEnabled = -not $Busy }
    $ui.StartButton.Visibility = if ($Busy) { 'Collapsed' } else { 'Visible' }
    $ui.CancelButton.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $ui.UndoButton.IsEnabled = (-not $Busy) -and [bool](Get-ZtLastBackup)
}

function Start-ZtWorker {
    param([ValidateSet('run', 'undo', 'usb', 'iso', 'clean')][string]$Mode, [string[]]$Ids = @(), [bool]$DryRun, [bool]$NoRestorePoint, [hashtable]$Media = @{})
    $ui = $script:ZtUi
    $ui.LogBox.Clear()
    $ui.Progress.Value = 0
    $ui.ReportButton.Visibility = 'Collapsed'
    $ui.RestartButton.Visibility = 'Collapsed'
    $ui.CancelButton.IsEnabled = $Mode -in 'run', 'iso'
    $ui.CancelButton.Content = 'Abbrechen'
    Set-ZtBusy $true

    $script:ZtJob = [hashtable]::Synchronized(@{
        Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
        Cancel = $false; Done = $false; Result = $null; Error = $null
        Mode = $Mode; Ids = $Ids; DryRun = $DryRun; NoRestorePoint = $NoRestorePoint; Media = $Media
        Root = $script:ZtRoot; DataDir = $script:ZtDataDir
    })
    $script:ZtRunspace = [runspacefactory]::CreateRunspace()
    $script:ZtRunspace.Open()
    $script:ZtRunspace.SessionStateProxy.SetVariable('job', $script:ZtJob)
    $script:ZtPs = [powershell]::Create()
    $script:ZtPs.Runspace = $script:ZtRunspace
    $null = $script:ZtPs.AddScript({
        $ErrorActionPreference = 'Stop'
        try {
            foreach ($file in 'Core', 'Steps', 'Engine', 'Media') { . (Join-Path $job.Root "src/$file.ps1") }
            Initialize-Zt -Root $job.Root -DataDir $job.DataDir -Sync $job
            $job.Result = switch ($job.Mode) {
                'undo' { Invoke-ZtUndo }
                'run' { Invoke-ZtRun -ActionIds $job.Ids -DryRun:$job.DryRun -NoRestorePoint:$job.NoRestorePoint }
                default {
                    $media = $job.Media
                    Invoke-ZtMediaJob -Mode $job.Mode -ActionIds $job.Ids @media
                }
            }
        }
        catch { $job.Error = $_.Exception.Message }
        finally { $job.Done = $true }
    }.ToString())
    $null = $script:ZtPs.BeginInvoke()
    $script:ZtTimer.Start()
}

function Receive-ZtEvents {
    $ui = $script:ZtUi
    # Vor dem Leeren merken, sonst gingen Meldungen verloren, die dazwischen eintreffen.
    $done = $script:ZtJob.Done
    $item = $null
    while ($script:ZtJob.Events.TryDequeue([ref]$item)) {
        $prefix = switch ($item.Level) { 'ok' { '✓ ' } 'warn' { '! ' } 'error' { '✗ ' } default { '' } }
        $ui.LogBox.AppendText("$prefix$($item.Message)`r`n")
        $ui.LogBox.ScrollToEnd()
        if ($item.Percent -ge 0) { $ui.Progress.Value = $item.Percent }
    }
    if (-not $done) { return }

    $script:ZtTimer.Stop()
    $script:ZtPs.Dispose()
    $script:ZtRunspace.Dispose()
    if ($script:ZtJob.Error) {
        $ui.LogBox.AppendText("✗ $($script:ZtJob.Error)`r`n")
        $ui.LogBox.ScrollToEnd()
        $null = [Windows.MessageBox]::Show($ui.Window, $script:ZtJob.Error, 'ZeroTouchWin', 'OK', 'Error')
    }
    elseif ($script:ZtJob.Result) {
        if ($script:ZtJob.Result.Report) { $ui.ReportButton.Visibility = 'Visible' }
        if ($script:ZtJob.Result.Changed -gt 0) { $ui.RestartButton.Visibility = 'Visible' }
    }
    Set-ZtBusy $false
}

function Show-ZtWindow {
    $script:ZtUi = Import-ZtWindow
    $ui = $script:ZtUi
    Add-ZtActionList $ui

    foreach ($key in $script:ZtEditions.Keys) { Add-ZtComboItem -Box $ui.EditionBox -Text $script:ZtEditions[$key].Title -Tag $key }
    foreach ($key in $script:ZtRegions.Keys) { Add-ZtComboItem -Box $ui.RegionBox -Text $script:ZtRegions[$key].Title -Tag $key }
    $ui.EditionBox.SelectedIndex = 0
    $ui.RegionBox.SelectedIndex = 0
    foreach ($name in 'TargetPc', 'TargetUsb', 'TargetIso') { $ui[$name].Add_Checked({ Update-ZtTarget }) }
    $ui.RefreshButton.Add_Click({ Update-ZtDrives })
    $ui.CleanButton.Add_Click({
        $item = $script:ZtUi.DriveBox.SelectedItem
        if (-not $item) { return }
        if ([Windows.MessageBox]::Show($script:ZtUi.Window, "ZeroTouchWin von $($item.Tag) entfernen? Der normale Installationsstick bleibt erhalten.", 'ZeroTouchWin', 'YesNo', 'Question') -eq 'Yes') {
            Start-ZtWorker -Mode clean -Media @{ Path = $item.Tag }
        }
    })
    $ui.IsoButton.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Title = 'Original-ISO von Windows 11 wählen'
        $dialog.Filter = 'ISO-Datei (*.iso)|*.iso'
        if ($dialog.ShowDialog($script:ZtUi.Window)) { $script:ZtUi.IsoBox.Text = $dialog.FileName }
    })

    $script:ZtTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtTimer.Interval = [TimeSpan]::FromMilliseconds(150)
    $script:ZtTimer.Add_Tick({ Receive-ZtEvents })

    $ui.MinimalButton.Add_Click({ Select-ZtPreset 'minimal' })
    $ui.RecommendedButton.Add_Click({ Select-ZtPreset 'empfohlen' })
    $ui.ClearButton.Add_Click({
        foreach ($check in $script:ZtUi.Checks.Values) { $check.IsChecked = $false }
        $script:ZtUi.PresetHint.Text = 'Eigene Auswahl'
        Update-ZtCount
    })
    $ui.StartButton.Add_Click({
        $ids = Get-ZtSelection
        $target = Get-ZtTarget
        if ($target -ne 'pc') {
            try { $request = Read-ZtMediaRequest $target }
            catch {
                $null = [Windows.MessageBox]::Show($script:ZtUi.Window, $_.Exception.Message, 'ZeroTouchWin', 'OK', 'Warning')
                return
            }
            if (-not $request) { return }
            $mode = $request.Mode
            $request.Remove('Mode')
            Start-ZtWorker -Mode $mode -Ids $ids -Media $request
            return
        }
        $dry = [bool]$script:ZtUi.DryRunCheck.IsChecked
        if (-not $dry) {
            $text = "$($ids.Count) Aktionen jetzt ausführen?`n`nEinstellungen lassen sich später zurücksetzen. Entfernte Apps gibt es bei Bedarf wieder im Microsoft Store."
            if ([Windows.MessageBox]::Show($script:ZtUi.Window, $text, 'ZeroTouchWin', 'YesNo', 'Question') -ne 'Yes') { return }
        }
        Start-ZtWorker -Mode run -Ids $ids -DryRun $dry -NoRestorePoint (-not $script:ZtUi.RestoreCheck.IsChecked)
    })
    $ui.CancelButton.Add_Click({
        $script:ZtJob.Cancel = $true
        $script:ZtUi.CancelButton.IsEnabled = $false
        $script:ZtUi.CancelButton.Content = 'Wird gleich beendet ...'
    })
    $ui.UndoButton.Add_Click({
        $text = "Alle Einstellungen des letzten Laufs zurücksetzen?`n`nEntfernte Apps und installierte Programme sind davon nicht betroffen."
        if ([Windows.MessageBox]::Show($script:ZtUi.Window, $text, 'ZeroTouchWin', 'YesNo', 'Question') -eq 'Yes') { Start-ZtWorker -Mode undo }
    })
    $ui.ReportButton.Add_Click({ Start-Process -FilePath $script:ZtJob.Result.Report })
    $ui.RestartButton.Add_Click({
        if ([Windows.MessageBox]::Show($script:ZtUi.Window, 'Windows jetzt neu starten? Bitte vorher alles speichern.', 'ZeroTouchWin', 'YesNo', 'Question') -eq 'Yes') { Restart-Computer }
    })
    $ui.Window.Add_Closing({
        param($sender, $eventArgs)
        if ($script:ZtJob -and -not $script:ZtJob.Done) {
            $eventArgs.Cancel = $true
            $null = [Windows.MessageBox]::Show($script:ZtUi.Window, 'ZeroTouchWin arbeitet noch. Bitte warten oder zuerst abbrechen.', 'ZeroTouchWin', 'OK', 'Information')
        }
    })

    Select-ZtPreset 'empfohlen'
    Set-ZtBusy $false
    $null = $ui.Window.ShowDialog()
}
