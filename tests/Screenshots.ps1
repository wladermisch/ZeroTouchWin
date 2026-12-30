# Zeichnet alle Fenster als PNG, damit Änderungen an der Oberfläche sichtbar werden (nur Windows).
param([Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
foreach ($file in 'Core', 'Language', 'Steps', 'Engine', 'Commands', 'Media', 'Drivers', 'Stick', 'FirstLogon', 'Theme', 'Gui', 'Settings', 'IsoCheck', 'Download', 'DriverWindow', 'Wizard', 'Welcome', 'Update', 'Cleanup') { . (Join-Path $root "src/$file.ps1") }
$null = New-Item -ItemType Directory -Force $OutDir
Initialize-Zt -Root $root -DataDir (Join-Path ([IO.Path]::GetTempPath()) "ZtShots_$PID") -Language 'en'

function Save-Window {
    param($Window, [string]$Name)
    $Window.Show()
    $Window.UpdateLayout()
    $Window.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::ContextIdle)
    # Doppelte Auflösung, damit die Bilder auch auf der Webseite in docs/ scharf sind.
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int](2 * $Window.ActualWidth)), ([int](2 * $Window.ActualHeight)), 192, 192, ([Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($Window)
    $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create((Join-Path (Resolve-Path $OutDir) "$Name.png"))
    try { $encoder.Save($stream) } finally { $stream.Close() }
}

Initialize-ZtWindow
Save-Window $script:ZtUi.Window 'haupt'
Show-ZtUpdate '9.9.9'; Save-Window $script:ZtUi.Window 'haupt-neue-version'
Switch-ZtTheme; Save-Window $script:ZtUi.Window 'haupt-hell'; Switch-ZtTheme
$script:ZtUi.SearchBox.Text = 'pdf'; Save-Window $script:ZtUi.Window 'haupt-suche'
Set-ZtLanguage 'de'; Initialize-ZtWindow; Save-Window $script:ZtUi.Window 'haupt-deutsch'
# Tooltips sind eigene Fenster, deshalb wird nur ihr Inhalt gezeichnet.
$tip = New-Object Windows.Controls.ToolTip; $tip.Content = $script:ZtUi.Checks['priv-wpbt'].ToolTip
$box = New-Object Windows.Window; $box.SizeToContent = 'WidthAndHeight'; $box.Resources = $script:ZtUi.Window.Resources
$box.Content = New-Object Windows.Controls.ContentControl; $box.Content.Content = $tip.Content; $box.Content.ContentTemplate = $script:ZtUi.Window.Resources[[Windows.Controls.ToolTip]].Setters[1].Value
$box.Background = $script:ZtUi.Window.Resources['Control']; $box.Foreground = $script:ZtUi.Window.Resources['Text']
Save-Window $box 'tooltip'; $box.Close()
Set-ZtLanguage 'en'
Initialize-ZtMessage -Text (Get-ZtText 'wizard.eraseAsk' 'SanDisk Ultra, 32 GB (E: FOTOS)') -Title (Get-ZtText 'wizard.erase') -Yes (Get-ZtText 'wizard.erase') -Danger
Save-Window $script:ZtMsg.Window 'rueckfrage'
$script:ZtMsg.Window.Close()
Initialize-ZtCommandsWindow -Text "winget install --id Git.Git -e`r`nSet-TimeZone -Id 'W. Europe Standard Time'" -Hint (Get-ZtText 'commands.hintMedia')
Save-Window $script:ZtCmd.Window 'befehle'
$script:ZtCmd.Window.Close()
# Ohne echte Laufwerke, sonst überschreibt die Suche den Beispielstick.
function Start-ZtStickScan { }
Initialize-ZtWizard
$script:ZtWiz.StickRadio.IsChecked = $true
Add-ZtComboItem -Box $script:ZtWiz.StickBox -Text 'SanDisk Ultra, 32 GB (E: FOTOS)' -Tag 'x'
$script:ZtWiz.StickBox.SelectedIndex = 0
$script:ZtWiz.IsoBox.Text = 'E:\Win11.iso'
$script:ZtWiz.StickHint.Text = Get-ZtText 'wizard.stickHint'
# Mitten in der Prüfung, der Zeitgeber ändert daran nichts.
$script:ZtWizCheck = @{ Job = @{ Done = $false; Percent = 43 }; Status = 'running'; Text = '' }
foreach ($id in 'prog-firefox', 'prog-vlc') { $script:ZtWiz.Checks[$id].IsChecked = $true }
foreach ($page in 1..6) { Set-ZtWizardPage $page; Save-Window $script:ZtWiz.Window "assistent$page" }
$script:ZtWizCheck = @{ Job = $null; Status = 'unknown'; Text = Get-ZtText 'check.notConfirmed' }
$script:ZtWiz.CheckText.Text = Get-ZtText 'check.warning' (Get-ZtText 'check.unknown' 'ABC')
Set-ZtTextColor $script:ZtWiz.CheckText 'Error'
foreach ($page in 1, 6) { Set-ZtWizardPage $page; Save-Window $script:ZtWiz.Window "assistent$page-unbestaetigt" }
$script:ZtWizProfiles = @([pscustomobject]@{ Name = 'Office'; Use = $true; Actions = @('app-bing', 'prog-vlc') }, [pscustomobject]@{ Name = 'Gaming'; Use = $true; Actions = @('app-bing', 'ui-dunkel', 'prog-steam', 'prog-discord') })
$script:ZtWiz.ProfileCheck.IsChecked = $true; $script:ZtWizCheck.Status = 'ok'; $script:ZtWizCheck.Text = 'Original from Microsoft (26H2, English)'
Update-ZtWizardProfiles; Set-ZtWizardPage 6; Save-Window $script:ZtWiz.Window 'assistent6-profile'
Initialize-ZtDriverWindow (Get-ZtDefaultDrivers); Save-Window $script:ZtDrv.Window 'treiber'
Initialize-ZtWelcome -ActionIds @() -Profiles @([pscustomobject]@{ name = 'Office'; actions = @('app-bing') }, [pscustomobject]@{ name = 'Gaming'; actions = @('ui-dunkel', 'prog-vlc') })
$script:ZtWelcome.ProfileList.Children[1].IsChecked = $true; Save-Window $script:ZtWelcome.Window 'willkommen-profile'
Initialize-ZtWelcome -ActionIds @() -ProfileOnly -Profiles @([pscustomobject]@{ name = 'Office'; actions = @('app-bing') }, [pscustomobject]@{ name = 'Gaming'; actions = @('ui-dunkel', 'prog-vlc') })
Save-Window $script:ZtWelcome.Window 'willkommen-nur-profil'
Initialize-ZtWelcome -ActionIds 'ui-dunkel', 'prog-firefox', 'prog-vlc', 'prog-libreoffice', 'prog-7zip'
Save-Window $script:ZtWelcome.Window 'willkommen'
Set-ZtLanguage 'de'
Initialize-ZtDriverWindow (Get-ZtDefaultDrivers); Save-Window $script:ZtDrv.Window 'treiber-deutsch'
Initialize-ZtWelcome -ActionIds 'ui-dunkel', 'prog-firefox', 'prog-vlc', 'prog-libreoffice', 'prog-7zip'
Save-Window $script:ZtWelcome.Window 'willkommen-deutsch'
Set-ZtLanguage 'en'

# Browserinhalt landet nicht im WPF-Bild, deshalb wird der Bildschirm fotografiert.
Initialize-ZtDownload
$script:ZtDl.Window.Topmost = $true
$script:ZtDl.Window.Show()
$end = (Get-Date).AddSeconds(15)
while ((Get-Date) -lt $end) {
    $script:ZtDl.Window.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::ContextIdle)
    Start-Sleep -Milliseconds 50
}
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
$shot = New-Object Drawing.Bitmap $bounds.Width, $bounds.Height
[Drawing.Graphics]::FromImage($shot).CopyFromScreen(0, 0, 0, 0, $shot.Size)
$shot.Save((Join-Path (Resolve-Path $OutDir) 'download.png'))
$script:ZtDl.Window.Close()
