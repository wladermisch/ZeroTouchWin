# WPF-Oberfläche. Die Arbeit läuft in einem eigenen Runspace, damit das Fenster bedienbar bleibt.

function Import-ZtWindow {
    param([Parameter(Mandatory)][string]$Name)
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $text = Get-Content -LiteralPath (Join-Path $script:ZtRoot "ui/$Name.xaml") -Raw -Encoding UTF8
    $styles = Get-Content -LiteralPath (Join-Path $script:ZtRoot 'ui/Styles.xml') -Raw -Encoding UTF8
    [xml]$xaml = $text.Replace('<!--STYLES-->', $styles)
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

# Baut eine Liste mit Häkchen und liefert sie nach Aktions-ID geordnet zurück.
function Add-ZtActionList {
    param($Panel, $Actions, [scriptblock]$OnClick, [switch]$Compact)
    $checks = @{}
    foreach ($category in ($Actions | ForEach-Object { $_.category } | Select-Object -Unique)) {
        if (-not $Compact) {
            $header = New-ZtText -Text $category -Size 16 -Weight 'SemiBold'
            $header.Margin = '0,14,0,6'
            $null = $Panel.Children.Add($header)
        }
        foreach ($action in ($Actions | Where-Object { $_.category -eq $category })) {
            $content = New-Object Windows.Controls.StackPanel
            $null = $content.Children.Add((New-ZtText -Text $action.title))
            if (-not $Compact) { $null = $content.Children.Add((New-ZtText -Text $action.description -Size 12 -Color '#5A6472')) }
            $check = New-Object Windows.Controls.CheckBox
            $check.Content = $content
            $check.Margin = '0,4,12,6'
            if ($OnClick) { $check.Add_Click($OnClick) }
            $checks[$action.id] = $check
            $null = $Panel.Children.Add($check)
        }
    }
    return $checks
}

function Update-ZtCount {
    $count = (Get-ZtSelection).Count
    $script:ZtUi.StartButton.Content = if ($count -eq 1) { '1 Aktion starten' } else { "$count Aktionen starten" }
    $script:ZtUi.StartButton.IsEnabled = $count -gt 0
}

function Get-ZtSelection {
    return @($script:ZtUi.Checks.Keys | Where-Object { $script:ZtUi.Checks[$_].IsChecked })
}

function Add-ZtComboItem {
    param($Box, [string]$Text, [string]$Tag)
    $item = New-Object Windows.Controls.ComboBoxItem
    $item.Content = $Text
    $item.Tag = $Tag
    $null = $Box.Items.Add($item)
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
    param([ValidateSet('run', 'undo', 'usb', 'stick', 'iso', 'clean')][string]$Mode, [string[]]$Ids = @(), [bool]$DryRun, [bool]$NoRestorePoint, [hashtable]$Media = @{})
    $ui = $script:ZtUi
    $ui.LogBox.Clear()
    $ui.Progress.Value = 0
    $ui.ReportButton.Visibility = 'Collapsed'
    $ui.RestartButton.Visibility = 'Collapsed'
    $ui.CancelButton.IsEnabled = $Mode -in 'run', 'iso', 'stick'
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
            foreach ($file in 'Core', 'Steps', 'Engine', 'Media', 'Stick') { . (Join-Path $job.Root "src/$file.ps1") }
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

function Initialize-ZtWindow {
    $script:ZtUi = Import-ZtWindow 'MainWindow'
    $ui = $script:ZtUi
    $ui.Window.Title = "ZeroTouchWin $($script:ZtVersion)"
    $ui.Checks = Add-ZtActionList -Panel $ui.ActionList -Actions (Get-ZtActions) -OnClick { $script:ZtUi.PresetHint.Text = 'Eigene Auswahl'; Update-ZtCount }

    $script:ZtTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtTimer.Interval = [TimeSpan]::FromMilliseconds(150)
    $script:ZtTimer.Add_Tick({ Receive-ZtEvents })

    $ui.MinimalButton.Add_Click({ Select-ZtPreset 'minimal' })
    $ui.RecommendedButton.Add_Click({ Select-ZtPreset 'empfohlen' })
    $ui.ThoroughButton.Add_Click({ Select-ZtPreset 'gruendlich' })
    $ui.SaveButton.Add_Click({ Save-ZtSettingsDialog -Owner $script:ZtUi.Window -ActionIds (Get-ZtSelection) })
    $ui.LoadButton.Add_Click({
        $settings = Open-ZtSettingsDialog $script:ZtUi.Window
        if (-not $settings) { return }
        foreach ($key in $script:ZtUi.Checks.Keys) { $script:ZtUi.Checks[$key].IsChecked = ($settings.Actions -contains $key) }
        $script:ZtUi.PresetHint.Text = 'Auswahl aus der geladenen Datei'
        Update-ZtCount
    })
    $ui.ClearButton.Add_Click({
        foreach ($check in $script:ZtUi.Checks.Values) { $check.IsChecked = $false }
        $script:ZtUi.PresetHint.Text = 'Eigene Auswahl'
        Update-ZtCount
    })
    $ui.StartButton.Add_Click({
        $ids = Get-ZtSelection
        $dry = [bool]$script:ZtUi.DryRunCheck.IsChecked
        if (-not $dry) {
            $text = "$($ids.Count) Aktionen jetzt ausführen?`n`nEinstellungen lassen sich später zurücksetzen. Entfernte Apps gibt es bei Bedarf wieder im Microsoft Store."
            if ([Windows.MessageBox]::Show($script:ZtUi.Window, $text, 'ZeroTouchWin', 'YesNo', 'Question') -ne 'Yes') { return }
        }
        Start-ZtWorker -Mode run -Ids $ids -DryRun $dry -NoRestorePoint (-not $script:ZtUi.RestoreCheck.IsChecked)
    })
    $ui.WizardButton.Add_Click({
        $request = Show-ZtWizard -Owner $script:ZtUi.Window
        if ($request) { Start-ZtWorker -Mode $request.Mode -Ids $request.Ids -Media $request.Media }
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
}

function Show-ZtWindow {
    Initialize-ZtWindow
    $null = $script:ZtUi.Window.ShowDialog()
}
