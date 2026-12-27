# Zeichnet alle Fenster als PNG, damit Änderungen an der Oberfläche sichtbar werden (nur Windows).
param([Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
foreach ($file in 'Core', 'Steps', 'Engine', 'Media', 'Stick', 'FirstLogon', 'Theme', 'Gui', 'Settings', 'IsoCheck', 'Download', 'Wizard', 'Welcome') { . (Join-Path $root "src/$file.ps1") }
$null = New-Item -ItemType Directory -Force $OutDir
Initialize-Zt -Root $root -DataDir (Join-Path ([IO.Path]::GetTempPath()) "ZtShots_$PID")

function Save-Window {
    param($Window, [string]$Name)
    $Window.Show()
    $Window.UpdateLayout()
    $Window.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::ContextIdle)
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$Window.ActualWidth), ([int]$Window.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($Window)
    $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create((Join-Path (Resolve-Path $OutDir) "$Name.png"))
    try { $encoder.Save($stream) } finally { $stream.Close() }
}

Initialize-ZtWindow
Save-Window $script:ZtUi.Window 'haupt'
Switch-ZtTheme; Save-Window $script:ZtUi.Window 'haupt-hell'; Switch-ZtTheme
Initialize-ZtMessage -Text "ALLE Daten auf diesem Stick werden gelöscht:`n`nSanDisk Ultra, 32 GB (E: FOTOS)`n`nDas lässt sich nicht rückgängig machen. Fortfahren?" -Title 'Stick löschen' -Yes 'Stick löschen' -Danger
Save-Window $script:ZtMsg.Window 'rueckfrage'
$script:ZtMsg.Window.Close()
Initialize-ZtWizard
$script:ZtWiz.StickRadio.IsChecked = $true
Add-ZtComboItem -Box $script:ZtWiz.StickBox -Text 'SanDisk Ultra, 32 GB (E: FOTOS)' -Tag 'x'
$script:ZtWiz.StickBox.SelectedIndex = 0
$script:ZtWiz.IsoBox.Text = 'E:\Win11.iso'
$script:ZtWiz.CheckText.Text = "⚠ Nicht als Original bestätigt. Die Prüfsumme steht nicht in der Liste von Microsoft."
foreach ($id in 'prog-firefox', 'prog-vlc') { $script:ZtWiz.Checks[$id].IsChecked = $true }
Set-ZtTextColor $script:ZtWiz.CheckText 'Error'
foreach ($page in 1..6) { Set-ZtWizardPage $page; Save-Window $script:ZtWiz.Window "assistent$page" }
Initialize-ZtWelcome -ActionIds 'ui-dunkel', 'prog-firefox', 'prog-vlc', 'prog-libreoffice', 'prog-7zip'
Save-Window $script:ZtWelcome.Window 'willkommen'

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
