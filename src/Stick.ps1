# Erstellt einen startfähigen USB-Stick aus der ISO, nur mit Bordmitteln von Windows.
# FAT32, weil jedes UEFI davon startet, auch mit Secure Boot. Dateien über 4 GB passen dort nicht
# hinein, deshalb wird install.wim in mehrere .swm-Dateien geteilt. Das Setup versteht beides.

$script:ZtWimLimit = 4GB - 1
$script:ZtSplitMB = 3800

# Nur Wechseldatenträger am USB-Anschluss. Externe Festplatten und SSDs melden sich als
# "External hard disk media" und tauchen absichtlich nicht auf: Dort liegen oft Sicherungen.
function Get-ZtSticks {
    $removable = @(Get-CimInstance Win32_DiskDrive -ErrorAction Stop | Where-Object { $_.MediaType -like 'Removable*' } | ForEach-Object { [int]$_.Index })
    foreach ($disk in Get-Disk -ErrorAction Stop) {
        if ([string]$disk.BusType -ne 'USB' -or $disk.IsBoot -or $disk.IsSystem -or $disk.IsReadOnly) { continue }
        if ($removable -notcontains [int]$disk.Number -or $disk.Size -lt 7GB) { continue }
        $volumes = @(Get-Partition -DiskNumber $disk.Number -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | ForEach-Object {
            $volume = Get-Volume -DriveLetter $_.DriveLetter -ErrorAction SilentlyContinue
            "$($_.DriveLetter): $($volume.FileSystemLabel)".Trim()
        })
        [pscustomobject]@{
            Number = [int]$disk.Number
            Size   = [double]$disk.Size
            Title  = "$(([string]$disk.FriendlyName).Trim()), $([math]::Round($disk.Size / 1GB)) GB$(if ($volumes.Count) { " ($($volumes -join ', '))" })"
            # Nummern vergibt Windows neu, sobald man umsteckt. Der Schlüssel erkennt denselben Stick wieder.
            Key    = "$($disk.Number)|$($disk.UniqueId)|$(([string]$disk.SerialNumber).Trim())|$($disk.Size)"
        }
    }
}

function Get-ZtStick {
    param([string]$Key)
    $stick = @(Get-ZtSticks | Where-Object { $_.Key -eq $Key })
    if (-not $Key -or $stick.Count -ne 1) { throw (Get-ZtText 'stick.gone') }
    return $stick[0]
}

# Startet ein Programm unsichtbar und zeigt den Fortschritt am belegten Platz des Sticks.
function Invoke-ZtStickCopy {
    param([string]$File, [string]$Arguments, [string]$Drive, [double]$Total)
    $process = Start-Process -FilePath $File -ArgumentList $Arguments -WindowStyle Hidden -PassThru
    $null = $process.Handle
    $last = -10
    while (-not $process.WaitForExit(1000)) {
        if ($script:ZtSync -and $script:ZtSync.Cancel) {
            try { $process.Kill() } catch { Write-Zt $_.Exception.Message -Level warn }
            throw (Get-ZtText 'stick.cancelledPartial')
        }
        $info = New-Object IO.DriveInfo $Drive
        $percent = [math]::Min(99, [int](100 * ($info.TotalSize - $info.TotalFreeSpace) / $Total))
        if ($percent -ge $last + 5) {
            $last = $percent
            Write-Zt (Get-ZtText 'stick.progress' $percent) -Percent (10 + [int](0.85 * $percent))
        }
    }
    return $process.ExitCode
}

# Löscht den Stick und legt eine FAT32-Partition an. Gibt den Laufwerksbuchstaben zurück.
function Initialize-ZtStick {
    param([int]$Number)
    $disk = Get-Disk -Number $Number -ErrorAction Stop
    if ([string]$disk.PartitionStyle -ne 'RAW') { Clear-Disk -Number $Number -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop }
    # Wechseldatenträger bleiben nach dem Leeren manchmal schon initialisiert.
    if ([string](Get-Disk -Number $Number).PartitionStyle -eq 'RAW') { Initialize-Disk -Number $Number -PartitionStyle MBR -ErrorAction Stop }
    elseif ([string](Get-Disk -Number $Number).PartitionStyle -ne 'MBR') { Set-Disk -Number $Number -PartitionStyle MBR -ErrorAction Stop }

    # Windows formatiert FAT32 nur bis 32 GB. Der Rest größerer Sticks bleibt frei.
    $free = (Get-Disk -Number $Number).LargestFreeExtent
    $partition = if ($free -gt 32000MB) { New-Partition -DiskNumber $Number -Size 32000MB -MbrType FAT32 -IsActive -ErrorAction Stop }
    else { New-Partition -DiskNumber $Number -UseMaximumSize -MbrType FAT32 -IsActive -ErrorAction Stop }
    # Erst formatieren, dann den Buchstaben vergeben, sonst fragt der Explorer dazwischen.
    $null = $partition | Format-Volume -FileSystem FAT32 -NewFileSystemLabel 'ZEROTOUCH' -Confirm:$false -ErrorAction Stop
    if (-not (Get-Partition -DiskNumber $Number -PartitionNumber $partition.PartitionNumber).DriveLetter) {
        $partition | Add-PartitionAccessPath -AssignDriveLetter -ErrorAction Stop
    }
    for ($i = 0; $i -lt 20; $i++) {
        $letter = (Get-Partition -DiskNumber $Number -PartitionNumber $partition.PartitionNumber).DriveLetter
        if ($letter -and (Test-Path -LiteralPath "${letter}:\")) { return [string]$letter }
        Start-Sleep -Milliseconds 500
    }
    throw (Get-ZtText 'stick.noLetter')
}

function New-ZtStick {
    param([string]$Source, [string]$StickKey, $Setup, [string[]]$ActionIds, [hashtable]$Drivers)
    Assert-ZtSetup $Setup
    $size = [double](Get-Item -LiteralPath $Source -ErrorAction Stop).Length
    $mounted = $false
    try {
        # Alles, was scheitern kann, kommt vor dem Löschen.
        Write-Zt (Get-ZtText 'stick.check') -Percent 2
        $mounted = $true
        $from = "$(Mount-ZtIso $Source):"
        $media = Get-ZtMediaInfo "$from\"
        $null = [xml](New-ZtAnswerFile -Setup $Setup -Media $media)
        $files = @(Get-ChildItem -LiteralPath "$from\" -Recurse -File -Force -ErrorAction Stop)
        $wim = $files | Where-Object { $_.FullName -eq "$from\sources\install.wim" -and $_.Length -gt $script:ZtWimLimit }
        $tooBig = @($files | Where-Object { $_.Length -gt $script:ZtWimLimit -and (-not $wim -or $_.FullName -ne $wim.FullName) })
        if ($tooBig.Count) { throw (Get-ZtText 'stick.bigFile' ($tooBig[0].Name)) }

        # Auch das Laden der Treiber kommt vor dem Löschen.
        $null = Get-ZtStick $StickKey
        $folder = Save-ZtDrivers -Drivers $Drivers -Architecture $media.Architecture
        $extra = if ($folder) { [double](Get-ChildItem -LiteralPath $folder -Recurse -File | Measure-Object Length -Sum).Sum } else { 0 }

        $stick = Get-ZtStick $StickKey
        if ([math]::Min([double]$stick.Size, [double]32000MB) -lt 1.03 * $size + $extra + 20MB) { throw (Get-ZtText 'stick.tooSmall' ([math]::Ceiling((1.03 * $size + $extra) / 1GB))) }
        $letters = @(Get-Partition -DiskNumber $stick.Number -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | ForEach-Object { "$($_.DriveLetter):" })
        foreach ($path in $Source, $script:ZtRoot, $script:ZtDataDir) {
            if ($letters -contains (Split-Path $path -Qualifier)) { throw (Get-ZtText 'stick.sourceOnStick') }
        }
        if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'stick.cancelled') }

        Write-Zt (Get-ZtText 'stick.format' $stick.Title) -Percent 5
        $to = "$(Initialize-ZtStick -Number $stick.Number):"

        # /A-:R entfernt den Schreibschutz, den alle Dateien von einer ISO haben.
        $arguments = "`"$from\.`" `"$to\.`" /E /A-:R /R:2 /W:2 /NFL /NDL /NJH /NJS /NP"
        if ($wim) { $arguments += " /XF `"$($wim.FullName)`"" }
        $code = Invoke-ZtStickCopy -File "$env:SystemRoot\System32\robocopy.exe" -Arguments $arguments -Drive "$to\" -Total $size
        if ($code -ge 8) { throw (Get-ZtText 'stick.copyFailed' $code) }
        if ($wim) {
            $arguments = "/English /Split-Image /ImageFile:`"$($wim.FullName)`" /SWMFile:`"$to\sources\install.swm`" /FileSize:$($script:ZtSplitMB) /CheckIntegrity"
            $code = Invoke-ZtStickCopy -File "$env:SystemRoot\System32\dism.exe" -Arguments $arguments -Drive "$to\" -Total $size
            if ($code -ne 0) { throw (Get-ZtText 'stick.dismFailed' $code) }
        }

        Write-Zt (Get-ZtText 'stick.verify') -Percent 96
        foreach ($file in $files) {
            if ($wim -and $file.FullName -eq $wim.FullName) { continue }
            $copy = Get-Item -LiteralPath "$to$($file.FullName.Substring($from.Length))" -Force -ErrorAction Stop
            if ($copy.Length -ne $file.Length) { throw (Get-ZtText 'stick.incomplete' $file.Name) }
        }
        Add-ZtToMedia -Path "$to\" -Setup $Setup -ActionIds $ActionIds -DriverFolder $folder
        Write-VolumeCache -DriveLetter $to[0] -ErrorAction Stop
        Write-Zt (Get-ZtText 'stick.done' $to) -Level ok -Percent 100
    }
    finally {
        if ($mounted) { $null = Dismount-DiskImage -ImagePath $Source -ErrorAction SilentlyContinue }
    }
}
