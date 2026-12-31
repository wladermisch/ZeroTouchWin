# WPF-Oberfläche. Die Arbeit läuft in einem eigenen Runspace, damit das Fenster bedienbar bleibt.

function Import-ZtWindow {
    param([Parameter(Mandatory)][string]$Name)
    Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
    $text = Get-Content -LiteralPath (Join-Path $script:ZtRoot "ui/$Name.xaml") -Raw -Encoding UTF8
    $styles = Get-Content -LiteralPath (Join-Path $script:ZtRoot 'ui/Styles.xml') -Raw -Encoding UTF8
    [xml]$xaml = $text.Replace('<!--STYLES-->', $styles)
    # "@schlüssel" im XAML steht für einen Text aus lang/. {} verhindert, dass WPF geschweifte Klammern auswertet.
    foreach ($attribute in $xaml.SelectNodes('//@*[starts-with(., "@")]')) { $attribute.Value = '{}' + (Get-ZtText $attribute.Value.Substring(1)) }
    $window = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $xaml))
    $ui = @{ Window = $window; Checks = @{} }
    Set-ZtTheme $window (Get-ZtTheme)
    # Erst jetzt gibt es ein Fenster, dessen Titelleiste sich färben lässt.
    $window.Add_SourceInitialized({ param($sender) Set-ZtTitleBar $sender })
    foreach ($node in $xaml.SelectNodes('//*[@Name]')) {
        $name = $node.GetAttribute('Name')
        $ui[$name] = $window.FindName($name)
        if ($node.HasAttribute('ToolTip')) { Set-ZtTip $ui[$name] }
    }
    return $ui
}

# Lange genug zum Lesen und auch dann sichtbar, wenn etwas gerade nicht wählbar ist.
function Set-ZtTip {
    param($Element, [string]$Text)
    if ($Text) { $Element.ToolTip = $Text }
    [Windows.Controls.ToolTipService]::SetShowDuration($Element, 60000)
    [Windows.Controls.ToolTipService]::SetShowOnDisabled($Element, $true)
}

function New-ZtText {
    param([string]$Text, [double]$Size = 13, [string]$Color = 'Text', [string]$Weight = 'Normal')
    $block = New-Object Windows.Controls.TextBlock
    $block.Text = $Text
    $block.FontSize = $Size
    $block.FontWeight = $Weight
    Set-ZtTextColor $block $Color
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
            if (-not $Compact -and $action.description) { $null = $content.Children.Add((New-ZtText -Text $action.description -Size 12 -Color 'Muted')) }
            $check = New-Object Windows.Controls.CheckBox
            $check.Content = $content
            $check.Margin = '0,4,12,6'
            $tip = if ($Compact) { $action.description } else { $action.tip }
            if ($tip) { Set-ZtTip $check $tip }
            # Danach sucht das Suchfeld.
            $check.Tag = "$($action.title) $($action.description) $category $($action.steps.id)"
            if ($OnClick) { $check.Add_Click($OnClick) }
            $checks[$action.id] = $check
            $null = $Panel.Children.Add($check)
        }
    }
    return $checks
}

# Zeigt nur Einträge, in denen jedes Suchwort vorkommt. Überschriften ohne Treffer verschwinden mit.
function Set-ZtListFilter {
    param($Panel, [string]$Text)
    $words = @($Text -split '\s+' | Where-Object { $_ })
    $header = $null
    $any = $false
    foreach ($child in $Panel.Children) {
        if ($child -isnot [Windows.Controls.CheckBox]) {
            $header = $child
            $header.Visibility = 'Collapsed'
            continue
        }
        $show = @($words | Where-Object { ([string]$child.Tag).IndexOf($_, [StringComparison]::CurrentCultureIgnoreCase) -lt 0 }).Count -eq 0
        $child.Visibility = if ($show) { 'Visible' } else { 'Collapsed' }
        if ($show) { $any = $true; if ($header) { $header.Visibility = 'Visible' } }
    }
    return $any
}

# Das Suchfeld merkt sich in Tag, welche Liste es filtert.
function Initialize-ZtSearch {
    param($Box, $Panel)
    $Box.Tag = $Panel
    $Box.Add_TextChanged({
        param($sender)
        $hint = $sender.Parent.FindName('NoMatchText')
        $found = Set-ZtListFilter -Panel $sender.Tag -Text $sender.Text
        $hint.Visibility = if ($found) { 'Collapsed' } else { 'Visible' }
    })
    # Enter soll beim Suchen nicht den Hauptknopf auslösen, Esc leert das Feld.
    $Box.Add_PreviewKeyDown({
        param($sender, $eventArgs)
        if ($eventArgs.Key -eq 'Return') { $eventArgs.Handled = $true }
        if ($eventArgs.Key -eq 'Escape' -and $sender.Text) { $sender.Text = ''; $eventArgs.Handled = $true }
    })
}

function Set-ZtChecks {
    param([hashtable]$Checks, $Ids, [switch]$KeepPrograms)
    foreach ($key in $Checks.Keys) {
        if (-not $KeepPrograms -or $key -notlike 'prog-*') { $Checks[$key].IsChecked = (@($Ids) -contains $key) }
    }
}

# Gibt es den Eintrag nicht, bleibt die Auswahl.
function Select-ZtComboTag {
    param($Box, [string]$Tag)
    foreach ($item in $Box.Items) { if ($item.Tag -eq $Tag) { $Box.SelectedItem = $item } }
}

# Füllt eine Sprachauswahl für Office. Der erste Eintrag heißt "wie Windows".
function Initialize-ZtOfficeBox {
    param($Box, [string]$AutoText, [string]$Chosen)
    Add-ZtComboItem -Box $Box -Text $AutoText -Tag ''
    $languages = $script:ZtOfficeLanguages | ForEach-Object { [pscustomobject]@{ Code = $_; Name = [Globalization.CultureInfo]::GetCultureInfo($_).NativeName } } | Sort-Object Name
    foreach ($language in $languages) { Add-ZtComboItem -Box $Box -Text $language.Name -Tag $language.Code }
    $Box.SelectedIndex = 0
    Select-ZtComboTag $Box $Chosen
}

# Öffnen- oder Speichern-Dialog für eine Dateiart. Bei Abbruch kommt nichts zurück.
function Read-ZtFilePath {
    param($Owner, [string]$Label, [string]$Extension, [string]$Title, [string]$FileName, [switch]$Save)
    $dialog = New-Object "Microsoft.Win32.$(if ($Save) { 'Save' } else { 'Open' })FileDialog"
    if ($Title) { $dialog.Title = $Title }
    $dialog.Filter = "$Label (*.$Extension)|*.$Extension"
    $dialog.FileName = $FileName
    if ($dialog.ShowDialog($Owner)) { return $dialog.FileName }
}

function Update-ZtCount {
    $count = (Get-ZtSelection).Count
    $own = @(Get-ZtCommandLines $script:ZtCommands).Count
    $script:ZtUi.StartButton.Content = if ($count -eq 0 -and $own) { (Get-ZtText 'main.startCommands') } elseif ($count -eq 1) { (Get-ZtText 'main.startOne') } else { (Get-ZtText 'main.startMany' $count) }
    $script:ZtUi.StartButton.IsEnabled = $count -gt 0 -or $own -gt 0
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
    Set-ZtChecks $script:ZtUi.Checks $preset.actions -KeepPrograms
    $script:ZtUi.PresetHint.Text = "$($preset.title): $($preset.description)"
    Update-ZtCount
}

function Set-ZtBusy {
    param([bool]$Busy)
    $ui = $script:ZtUi
    foreach ($name in 'SidePanel', 'ActionList', 'LanguageBox') { $ui[$name].IsEnabled = -not $Busy }
    $ui.StartButton.Visibility = if ($Busy) { 'Collapsed' } else { 'Visible' }
    $ui.CancelButton.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $ui.UndoButton.IsEnabled = (-not $Busy) -and [bool](Get-ZtLastBackup)
}

function Start-ZtWorker {
    param([ValidateSet('run', 'undo', 'usb', 'stick', 'iso', 'clean')][string]$Mode, [string[]]$Ids = @(), [bool]$DryRun, [bool]$NoRestorePoint, [hashtable]$Media = @{}, [string]$Commands, [string]$OfficeLanguage)
    $ui = $script:ZtUi
    $ui.LogBox.Clear()
    $ui.Progress.Value = 0
    $ui.ReportButton.Visibility = 'Collapsed'
    $ui.RestartButton.Visibility = 'Collapsed'
    $ui.CancelButton.IsEnabled = $Mode -in 'run', 'iso', 'stick'
    $ui.CancelButton.Content = (Get-ZtText 'common.cancel')
    Set-ZtBusy $true

    $script:ZtJob = [hashtable]::Synchronized(@{
        Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
        Cancel = $false; Done = $false; Result = $null; Error = $null
        Mode = $Mode; Ids = $Ids; Commands = $Commands; OfficeLanguage = $OfficeLanguage; DryRun = $DryRun; NoRestorePoint = $NoRestorePoint; Media = $Media
        Root = $script:ZtRoot; DataDir = $script:ZtDataDir; Language = $script:ZtLanguage
    })
    $script:ZtRunspace = [runspacefactory]::CreateRunspace()
    $script:ZtRunspace.Open()
    $script:ZtRunspace.SessionStateProxy.SetVariable('job', $script:ZtJob)
    $script:ZtPs = [powershell]::Create()
    $script:ZtPs.Runspace = $script:ZtRunspace
    $null = $script:ZtPs.AddScript({
        $ErrorActionPreference = 'Stop'
        try {
            foreach ($file in 'Core', 'Language', 'Steps', 'Engine', 'Commands', 'Media', 'Drivers', 'Stick') { . (Join-Path $job.Root "src/$file.ps1") }
            Initialize-Zt -Root $job.Root -DataDir $job.DataDir -Sync $job -Language $job.Language
            $script:ZtOfficeLanguage = $job.OfficeLanguage
            $job.Result = switch ($job.Mode) {
                'undo' { Invoke-ZtUndo }
                'run' { Invoke-ZtRun -ActionIds $job.Ids -Commands $job.Commands -DryRun:$job.DryRun -NoRestorePoint:$job.NoRestorePoint }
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
        $null = Show-ZtMessage -Owner $ui.Window -Text $script:ZtJob.Error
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
    $ui.Checks = Add-ZtActionList -Panel $ui.ActionList -Actions (Get-ZtActions) -OnClick { $script:ZtUi.PresetHint.Text = (Get-ZtText 'preset.custom'); Update-ZtCount }

    $script:ZtTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtTimer.Interval = [TimeSpan]::FromMilliseconds(150)
    $script:ZtTimer.Add_Tick({ Receive-ZtEvents })

    $ui.ThemeButton.Content = if ($ui.Window.Tag -eq 'dark') { (Get-ZtText 'main.light') } else { (Get-ZtText 'main.dark') }
    $ui.ThemeButton.Add_Click({ Switch-ZtTheme })
    Initialize-ZtSearch -Box $ui.SearchBox -Panel $ui.ActionList
    $languages = @(Get-ZtLanguages)
    $windows = Find-ZtLanguage
    Add-ZtComboItem -Box $ui.LanguageBox -Text (Get-ZtText 'main.languageAuto' ($languages | Where-Object { $_.Code -eq $windows }).Name) -Tag ''
    foreach ($language in $languages) { Add-ZtComboItem -Box $ui.LanguageBox -Text $language.Name -Tag $language.Code }
    $saved = Get-ZtSavedLanguage
    $ui.LanguageBox.SelectedIndex = 1 + [array]::IndexOf(@($languages | ForEach-Object { $_.Code }), $saved)
    $ui.LanguageBox.Add_SelectionChanged({ Switch-ZtLanguage $script:ZtUi.LanguageBox.SelectedItem.Tag })
    $ui.MinimalButton.Add_Click({ Select-ZtPreset 'minimal' })
    $ui.RecommendedButton.Add_Click({ Select-ZtPreset 'empfohlen' })
    $ui.ThoroughButton.Add_Click({ Select-ZtPreset 'gruendlich' })
    $ui.SaveButton.Add_Click({ Save-ZtSettingsDialog -Owner $script:ZtUi.Window -ActionIds (Get-ZtSelection) })
    $ui.LoadButton.Add_Click({
        $settings = Open-ZtSettingsDialog $script:ZtUi.Window
        if (-not $settings) { return }
        Set-ZtChecks $script:ZtUi.Checks $settings.Actions
        if ($null -ne $settings.OfficeLanguage) {
            $script:ZtUi.OfficeBox.SelectedIndex = 0
            Select-ZtComboTag $script:ZtUi.OfficeBox $settings.OfficeLanguage
        }
        $script:ZtUi.PresetHint.Text = (Get-ZtText 'preset.file')
        Update-ZtCount
    })
    $ui.ClearButton.Add_Click({
        foreach ($check in $script:ZtUi.Checks.Values) { $check.IsChecked = $false }
        $script:ZtUi.PresetHint.Text = (Get-ZtText 'preset.custom')
        Update-ZtCount
    })
    $ui.CommandsButton.Content = Get-ZtCommandsLabel $script:ZtCommands
    $ui.CommandsButton.Add_Click({
        $text = Show-ZtCommands -Owner $script:ZtUi.Window -Text $script:ZtCommands -Hint (Get-ZtText 'commands.hintHere')
        if ($null -eq $text) { return }
        $script:ZtCommands = $text
        $script:ZtUi.CommandsButton.Content = Get-ZtCommandsLabel $text
        Update-ZtCount
    })
    $system = [Globalization.CultureInfo]::GetCultureInfo((Resolve-ZtOfficeLanguage)).NativeName
    Initialize-ZtOfficeBox -Box $ui.OfficeBox -AutoText (Get-ZtText 'office.languageSystem' $system) -Chosen $script:ZtOfficeLanguage
    $ui.OfficeBox.Add_SelectionChanged({ $script:ZtOfficeLanguage = [string]$script:ZtUi.OfficeBox.SelectedItem.Tag })
    $ui.StartButton.Add_Click({
        $ids = Get-ZtSelection
        $dry = [bool]$script:ZtUi.DryRunCheck.IsChecked
        if (-not $dry) {
            $text = (Get-ZtText 'main.runAsk' $ids.Count)
            $own = @(Get-ZtCommandLines $script:ZtCommands).Count
            if ($own) { $text += "`n`n$(Get-ZtText 'commands.runAsk' $own)" }
            if (-not (Show-ZtMessage -Owner $script:ZtUi.Window -Text $text -Yes (Get-ZtText 'main.runYes'))) { return }
        }
        Start-ZtWorker -Mode run -Ids $ids -DryRun $dry -NoRestorePoint (-not $script:ZtUi.RestoreCheck.IsChecked) -Commands $script:ZtCommands -OfficeLanguage $script:ZtOfficeLanguage
    })
    $ui.WizardButton.Add_Click({
        $request = Show-ZtWizard -Owner $script:ZtUi.Window
        if ($request) { Start-ZtWorker -Mode $request.Mode -Ids $request.Ids -Media $request.Media }
    })
    $ui.CancelButton.Add_Click({
        $script:ZtJob.Cancel = $true
        $script:ZtUi.CancelButton.IsEnabled = $false
        $script:ZtUi.CancelButton.Content = (Get-ZtText 'main.stopping')
    })
    $ui.UndoButton.Add_Click({
        $text = (Get-ZtText 'main.undoAsk')
        if (Show-ZtMessage -Owner $script:ZtUi.Window -Text $text -Yes (Get-ZtText 'main.undoYes')) { Start-ZtWorker -Mode undo }
    })
    $ui.ReportButton.Add_Click({ Start-Process -FilePath $script:ZtJob.Result.Report })
    $ui.RestartButton.Add_Click({
        if (Show-ZtMessage -Owner $script:ZtUi.Window -Text (Get-ZtText 'main.restartAsk') -Yes (Get-ZtText 'main.restart') -Danger) { Restart-Computer }
    })
    $ui.Window.Add_Closing({
        param($sender, $eventArgs)
        if ($script:ZtJob -and -not $script:ZtJob.Done) {
            $eventArgs.Cancel = $true
            $null = Show-ZtMessage -Owner $script:ZtUi.Window -Text (Get-ZtText 'main.busy')
        }
    })

    $ui.UpdateCheck.IsChecked = Test-ZtUpdateWanted
    $ui.UpdateCheck.Add_Click({ Save-ZtUpdateWanted ([bool]$script:ZtUi.UpdateCheck.IsChecked) })
    $ui.UpdateButton.Add_Click({ Start-Process $script:ZtReleasePage })
    $script:ZtUpdateTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtUpdateTimer.Interval = [TimeSpan]::FromMilliseconds(500)
    $script:ZtUpdateTimer.Add_Tick({
        if (-not $script:ZtUpdateJob.Async.IsCompleted) { return }
        $script:ZtUpdateTimer.Stop()
        Show-ZtUpdate (Receive-ZtUpdateCheck $script:ZtUpdateJob)
    })
    $ui.Window.Add_Loaded({
        if (-not (Test-ZtUpdateWanted)) { return }
        $script:ZtUpdateJob = Start-ZtUpdateCheck
        $script:ZtUpdateTimer.Start()
    })
    $ui.Window.Add_Closed({ $script:ZtUpdateTimer.Stop() })

    Select-ZtPreset 'empfohlen'
    Set-ZtBusy $false
}

function Show-ZtUpdate {
    param([string]$Version)
    if (-not $Version) { return }
    $script:ZtUi.UpdateButton.Content = Get-ZtText 'main.update' $Version
    $script:ZtUi.UpdateButton.Visibility = 'Visible'
}

function Switch-ZtTheme {
    $ui = $script:ZtUi
    $theme = if ($ui.Window.Tag -eq 'dark') { 'light' } else { 'dark' }
    Set-ZtTheme $ui.Window $theme
    Save-ZtTheme $theme
    $ui.ThemeButton.Content = if ($theme -eq 'dark') { (Get-ZtText 'main.light') } else { (Get-ZtText 'main.dark') }
}

# Baut das Fenster in der neuen Sprache auf und behält die Auswahl.
function Switch-ZtLanguage {
    param([string]$Code)
    Save-ZtLanguage $Code
    Set-ZtLanguage
    $old = $script:ZtUi
    $script:ZtReopen = @{ Ids = @(Get-ZtSelection); Restore = $old.RestoreCheck.IsChecked; DryRun = $old.DryRunCheck.IsChecked }
    $old.Window.Close()
}

function Restore-ZtSelection {
    param($State)
    $ui = $script:ZtUi
    Set-ZtChecks $ui.Checks $State.Ids
    $ui.RestoreCheck.IsChecked = $State.Restore
    $ui.DryRunCheck.IsChecked = $State.DryRun
    $ui.PresetHint.Text = Get-ZtText 'preset.custom'
    Update-ZtCount
}

function Show-ZtWindow {
    $script:ZtReopen = $null
    do {
        $state = $script:ZtReopen
        $script:ZtReopen = $null
        Initialize-ZtWindow
        if ($state) { Restore-ZtSelection $state }
        $null = $script:ZtUi.Window.ShowDialog()
    } while ($script:ZtReopen)
}
