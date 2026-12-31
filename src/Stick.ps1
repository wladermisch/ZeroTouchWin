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

# Windows fragt bei jedem noch leeren Laufwerk, ob es formatiert werden soll. Die Frage bleibt offen stehen,
# auch wenn der Stick längst beschrieben wird. Hier wird sie mit "Abbrechen" geschlossen.
# Erkannt wird sie an Titel und Knopf, beide Texte stammen in der Sprache des Nutzers aus shell32.dll.
function Close-ZtFormatPrompt {
    if (-not ('ZtFormatPrompt' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class ZtFormatPrompt {
    delegate bool EnumProc(IntPtr window, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc proc, IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc proc, IntPtr data);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int LoadString(IntPtr module, uint id, StringBuilder text, int size);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibraryEx(string file, IntPtr reserved, uint flags);
    static string Title, Button;
    static string Load(IntPtr module, uint id) { var text = new StringBuilder(256); LoadString(module, id, text, 256); return text.ToString(); }
    static string Text(IntPtr window) { var text = new StringBuilder(256); GetWindowText(window, text, 256); return text.ToString(); }
    public static int Close() {
        if (Title == null) {
            IntPtr module = LoadLibraryEx("shell32.dll", IntPtr.Zero, 0x802);
            Button = Load(module, 4126); Title = Load(module, 4125);
        }
        if (Title == "" || Button == "") return 0;
        int count = 0;
        EnumWindows((window, data) => {
            if (!IsWindowVisible(window) || Text(window) != Title) return true;
            bool found = false;
            EnumChildWindows(window, (child, unused) => { found = Text(child) == Button; return !found; }, IntPtr.Zero);
            if (found) { PostMessage(window, 0x0111, (IntPtr)2, IntPtr.Zero); count++; }
            return true;
        }, IntPtr.Zero);
        return count;
    }
}
'@
    }
    return [ZtFormatPrompt]::Close()
}

# Eine offene Datei auf dem Stick: Solange sie besteht, kann Windows ihn nicht formatieren.
function Protect-ZtStick {
    param([string]$Drive)
    return New-Object IO.FileStream (Join-Path $Drive 'zerotouchwin.tmp'), ([IO.FileMode]::Create), ([IO.FileAccess]::ReadWrite), ([IO.FileShare]::None), 4096, ([IO.FileOptions]::DeleteOnClose)
}

# Löscht den Stick und legt eine FAT32-Partition an. Gibt den Laufwerksbuchstaben zurück.
function Initialize-ZtStick {
    param([int]$Number)
    # Dieser Dienst meldet neue Laufwerke an den Explorer, der dann nach dem Formatieren fragt.
    $service = Get-Service ShellHWDetection -ErrorAction SilentlyContinue | Where-Object { [string]$_.Status -eq 'Running' }
    if ($service) { $service | Stop-Service -Force -ErrorAction SilentlyContinue }
    try {
        $disk = Get-Disk -Number $Number -ErrorAction Stop
        if ([string]$disk.PartitionStyle -ne 'RAW') { Clear-Disk -Number $Number -RemoveData -RemoveOEM -Confirm:$false -ErrorAction Stop }
        # Wechseldatenträger bleiben nach dem Leeren manchmal schon initialisiert.
        if ([string](Get-Disk -Number $Number).PartitionStyle -eq 'RAW') { Initialize-Disk -Number $Number -PartitionStyle MBR -ErrorAction Stop }
        elseif ([string](Get-Disk -Number $Number).PartitionStyle -ne 'MBR') { Set-Disk -Number $Number -PartitionStyle MBR -ErrorAction Stop }

        # Windows formatiert FAT32 nur bis 32 GB. Der Rest größerer Sticks bleibt frei.
        $free = (Get-Disk -Number $Number).LargestFreeExtent
        $partition = if ($free -gt 32000MB) { New-Partition -DiskNumber $Number -Size 32000MB -MbrType FAT32 -IsActive -ErrorAction Stop }
        else { New-Partition -DiskNumber $Number -UseMaximumSize -MbrType FAT32 -IsActive -ErrorAction Stop }
        # Wechseldatenträger bekommen ihren Buchstaben oft schon vor dem Formatieren.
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
    finally {
        if ($service) { Start-Service ShellHWDetection -ErrorAction SilentlyContinue }
        $null = Close-ZtFormatPrompt
    }
}

function New-ZtStick {
    param([string]$Source, [string]$StickKey, $Setup, [string[]]$ActionIds, [hashtable]$Drivers)
    Assert-ZtSetup $Setup
    $size = [double](Get-Item -LiteralPath $Source -ErrorAction Stop).Length
    $mounted = $false
    $guard = $null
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
            if ($letters -contains [IO.Path]::GetPathRoot($path).TrimEnd('\')) { throw (Get-ZtText 'stick.sourceOnStick') }
        }
        if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'stick.cancelled') }

        Write-Zt (Get-ZtText 'stick.format' $stick.Title) -Percent 5
        $to = "$(Initialize-ZtStick -Number $stick.Number):"
        $guard = Protect-ZtStick "$to\"
        $start = Get-ZtCopyStart "$to\"

        # /A-:R entfernt den Schreibschutz, den alle Dateien von einer ISO haben.
        $arguments = "`"$from\.`" `"$to\.`" /E /A-:R /R:2 /W:2 /NFL /NDL /NJH /NJS /NP"
        if ($wim) { $arguments += " /XF `"$($wim.FullName)`"" }
        $code = Invoke-ZtCopy -File "$env:SystemRoot\System32\robocopy.exe" -Arguments $arguments -Start $start -Total $size
        if ($code -ge 8) { throw (Get-ZtText 'stick.copyFailed' $code) }
        if ($wim) {
            # Ohne /CheckIntegrity: Das rechnet jeden Teil noch einmal durch und hält das Schreiben an.
            # Beim Installieren vergleicht Windows die Prüfsummen im Abbild ohnehin.
            $arguments = "/English /Split-Image /ImageFile:`"$($wim.FullName)`" /SWMFile:`"$to\sources\install.swm`" /FileSize:$($script:ZtSplitMB)"
            $code = Invoke-ZtCopy -File "$env:SystemRoot\System32\dism.exe" -Arguments $arguments -Start $start -Total $size
            if ($code -ne 0) { throw (Get-ZtText 'stick.dismFailed' $code) }
        }

        Write-Zt (Get-ZtText 'stick.verify') -Percent 96
        foreach ($file in $files) {
            if ($wim -and $file.FullName -eq $wim.FullName) { continue }
            $copy = Get-Item -LiteralPath "$to$($file.FullName.Substring($from.Length))" -Force -ErrorAction Stop
            if ($copy.Length -ne $file.Length) { throw (Get-ZtText 'stick.incomplete' $file.Name) }
        }
        Write-Zt (Get-ZtText 'stick.extra') -Percent 97
        Add-ZtToMedia -Path "$to\" -Setup $Setup -ActionIds $ActionIds -DriverFolder $folder
        $guard.Dispose()
        Write-VolumeCache -DriveLetter $to[0] -ErrorAction Stop
        Write-Zt (Get-ZtText 'stick.done' $to) -Level ok -Percent 100
    }
    finally {
        if ($guard) { $guard.Dispose() }
        if ($mounted) { $null = Dismount-DiskImage -ImagePath $Source -ErrorAction SilentlyContinue }
    }
}
