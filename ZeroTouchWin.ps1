<#
.SYNOPSIS
    Räumt Windows 11 auf, richtet es ein und bereitet Sticks und ISOs für die automatische Installation vor.
.PARAMETER Preset
    Profil für den Lauf ohne Fenster: minimal, empfohlen oder gruendlich.
.PARAMETER DryRun
    Zeigt nur, was passieren würde (zusammen mit -Preset).
.PARAMETER Undo
    Setzt die Einstellungen des letzten Laufs zurück.
.PARAMETER NoRestorePoint
    Legt keinen Wiederherstellungspunkt an.
.PARAMETER FirstLogon
    Nur intern: Einrichtung bei der ersten Anmeldung nach der automatischen Installation.
.PARAMETER Resume
    Nur intern: holt offene Schritte bei einer späteren Anmeldung nach.
.EXAMPLE
    .\ZeroTouchWin.ps1 -Preset empfohlen -DryRun
#>
[CmdletBinding()]
param(
    [ValidateSet('minimal', 'empfohlen', 'gruendlich')][string]$Preset,
    [switch]$DryRun,
    [switch]$Undo,
    [switch]$NoRestorePoint,
    [switch]$FirstLogon,
    [switch]$Resume
)

$ErrorActionPreference = 'Stop'
foreach ($file in 'Core', 'Steps', 'Engine', 'Media', 'Stick', 'FirstLogon', 'Theme', 'Gui', 'Settings', 'IsoCheck', 'Download', 'Wizard', 'Welcome') { . (Join-Path $PSScriptRoot "src/$file.ps1") }
$headless = $Preset -or $Undo -or $FirstLogon -or $Resume

function Show-ZtFatal {
    param([string]$Text)
    if ($headless) { Write-Host $Text -ForegroundColor Red }
    else {
        Add-Type -AssemblyName PresentationFramework
        $null = [Windows.MessageBox]::Show($Text, 'ZeroTouchWin', 'OK', 'Error')
    }
}

try {
    # Die Appx-Befehle laufen zuverlässig nur in Windows PowerShell 5.1.
    if ($PSVersionTable.PSEdition -eq 'Core' -or -not (Test-ZtAdmin)) {
        $arguments = "-NoProfile -ExecutionPolicy Bypass -STA -File `"$PSCommandPath`""
        if ($Preset) { $arguments += " -Preset $Preset" }
        foreach ($switch in 'DryRun', 'Undo', 'NoRestorePoint', 'FirstLogon', 'Resume') {
            if ($PSBoundParameters[$switch]) { $arguments += " -$switch" }
        }
        $style = if ($headless) { 'Normal' } else { 'Hidden' }
        $process = Start-Process "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -ArgumentList $arguments -Verb RunAs -WindowStyle $style -PassThru -Wait:$headless
        if ($headless) {
            Write-Host "Beendet mit Code $($process.ExitCode). Protokoll und Bericht: $env:LOCALAPPDATA\ZeroTouchWin"
            exit $process.ExitCode
        }
        exit 0
    }

    $blocker = Get-ZtBlocker
    if ($blocker) { throw $blocker }
    Initialize-Zt -Root $PSScriptRoot

    if ($FirstLogon -or $Resume) {
        $Host.UI.RawUI.WindowTitle = 'ZeroTouchWin richtet den PC ein. Bitte nicht schließen.'
        if ($FirstLogon) { Invoke-ZtFirstLogon } else { Invoke-ZtResume }
        Start-Sleep -Seconds 10
        exit 0
    }
    if ($Undo) { $result = Invoke-ZtUndo }
    elseif ($Preset) {
        $ids = @((Get-ZtPresets | Where-Object { $_.id -eq $Preset }).actions)
        $result = Invoke-ZtRun -ActionIds $ids -DryRun:$DryRun -NoRestorePoint:$NoRestorePoint
    }
    else { Show-ZtWindow; exit 0 }

    if ($result.Failed -gt 0) { exit 2 }
    exit 0
}
catch {
    if ($script:ZtLogPath) { Write-Zt $_.Exception.Message -Level error }
    Show-ZtFatal $_.Exception.Message
    if ($FirstLogon -or $Resume) { Start-Sleep -Seconds 60 }
    exit 1
}
