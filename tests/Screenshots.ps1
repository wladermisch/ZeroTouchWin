# Zeichnet alle Fenster als PNG, damit Änderungen an der Oberfläche sichtbar werden (nur Windows).
param([Parameter(Mandatory)][string]$OutDir)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
foreach ($file in 'Core', 'Steps', 'Engine', 'Media', 'FirstLogon', 'Gui', 'Wizard', 'Welcome') { . (Join-Path $root "src/$file.ps1") }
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
Initialize-ZtWizard
$script:ZtWiz.IsoRadio.IsChecked = $true
$script:ZtWiz.IsoBox.Text = 'E:\Win11.iso'
foreach ($id in 'prog-firefox', 'prog-vlc') { $script:ZtWiz.Checks[$id].IsChecked = $true }
foreach ($page in 1..6) { Set-ZtWizardPage $page; Save-Window $script:ZtWiz.Window "assistent$page" }
Initialize-ZtWelcome -ActionIds 'prog-firefox', 'prog-vlc', 'prog-libreoffice', 'prog-7zip'
Save-Window $script:ZtWelcome.Window 'willkommen'
