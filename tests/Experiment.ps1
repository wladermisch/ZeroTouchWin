$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$root = Split-Path $PSScriptRoot -Parent
foreach ($f in 'Core','Language','Steps','Engine','Media','Drivers','Stick') { . "$root/src/$f.ps1" }
Initialize-Zt -Root $root -DataDir "$env:TEMP\ztx" -Language en
Get-CimInstance Win32_PnPEntity | Where-Object { $_.PNPDeviceID -like 'PCI*' } | ForEach-Object { "$($_.PNPDeviceID) $($_.PNPClass)" } | Select-Object -First 12
$t = Get-Date
if ($args[0] -eq 'drivers') {
    $f = Save-ZtDrivers -Drivers (Get-ZtHardware | ForEach-Object -Begin { $h = @() } -Process { $h += $_.id } -End { @{ Hardware = $h; Ids = @(); Folders = @(); ThisPc = $true } }) -Architecture amd64
    "Dauer Sekunden: $([int]((Get-Date) - $t).TotalSeconds), Pakete $(@(Get-ChildItem $f).Count)"
    # Offline in ein echtes Treiberverzeichnis aufnehmen, so prueft Windows Signatur und INF.
    foreach ($i in Get-ChildItem $f -Recurse -Filter *.inf) { $o = & pnputil.exe /add-driver $i.FullName; "$($i.Name): Code $LASTEXITCODE" }
}
else {
    $v = $args[0]; $file = Save-ZtVendorSetup $v; "Geladen nach $([int]((Get-Date) - $t).TotalSeconds) s"; $t = Get-Date
    $p = Start-Process $file -ArgumentList $script:ZtVendors[$v].Arguments -PassThru; $null = $p.Handle
    $end = (Get-Date).AddMinutes(4)
    do { Start-Sleep 10; $n = @(Get-Process | Where-Object { $_.Path -match 'AMD|NVIDIA|ztx|7z' -and $_.Path -notmatch 'Azure' } | ForEach-Object { "$($_.Name)[$($_.MainWindowTitle)]" }) -join ' '; "$([int]((Get-Date) - $t).TotalSeconds)s beendet=$($p.HasExited) $n" } while ((Get-Date) -lt $end -and ($n -or -not $p.HasExited))
    "Exit $(if ($p.HasExited) { $p.ExitCode }) installiert=$(Test-ZtVendorInstalled $v)"
    Get-ChildItem 'C:\Program Files\AMD','C:\AMD','C:\Program Files\NVIDIA Corporation' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }
}
