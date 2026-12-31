# Protokoll, Ereignisse, Systemprüfungen und Registry-Zugriff.

$script:ZtVersion = '0.9.1'
# Gilt für den ganzen Prozess, also auch für die Hintergrundläufe.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Initialize-Zt {
    param(
        [Parameter(Mandatory)][string]$Root,
        [string]$DataDir = (Join-Path $env:LOCALAPPDATA 'ZeroTouchWin'),
        [hashtable]$Sync,
        [string]$Language
    )
    $script:ZtRoot = $Root
    $script:ZtDataDir = $DataDir
    $script:ZtSync = $Sync
    $null = New-Item -ItemType Directory -Force -Path $DataDir
    Set-ZtLanguage $Language
    $script:ZtRunId = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss-fff'
    $script:ZtLogPath = Join-Path $DataDir "log_$($script:ZtRunId).txt"
    Add-Content -LiteralPath $script:ZtLogPath -Value "ZeroTouchWin $($script:ZtVersion), Windows $([Environment]::OSVersion.Version)" -Encoding UTF8
}

# Schreibt ins Protokoll und meldet das Ereignis an die Oberfläche oder die Konsole.
function Write-Zt {
    param(
        [Parameter(Mandatory)][string]$Message,
        [ValidateSet('info', 'ok', 'warn', 'error')][string]$Level = 'info',
        [int]$Percent = -1
    )
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level.ToUpper(), $Message
    Add-Content -LiteralPath $script:ZtLogPath -Value $line -Encoding UTF8
    if ($script:ZtSync) {
        $script:ZtSync.Events.Enqueue([pscustomobject]@{ Message = $Message; Level = $Level; Percent = $Percent })
    }
    else {
        Write-Host $line
    }
}

function Test-ZtAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    return ([Security.Principal.WindowsPrincipal]$identity).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Liefert einen Grund, warum das Programm hier nicht laufen darf, sonst nichts.
function Get-ZtBlocker {
    $os = Get-CimInstance Win32_OperatingSystem
    if ([int]$os.BuildNumber -lt 22000 -or $os.ProductType -ne 1) {
        return (Get-ZtText 'app.onlyWin11' $os.Caption $os.BuildNumber)
    }
    # Gibt ein Standardnutzer im UAC-Fenster ein fremdes Admin-Konto an, würden alle
    # Benutzereinstellungen im Profil des Admins landen statt beim angemeldeten Nutzer.
    $session = (Get-Process -Id $PID).SessionId
    $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" |
        Where-Object { $_.SessionId -eq $session } | Select-Object -First 1
    if ($explorer) {
        $owner = Invoke-CimMethod -InputObject $explorer -MethodName GetOwnerSid
        $current = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        if ($owner.Sid -and $owner.Sid -ne $current) {
            return (Get-ZtText 'app.otherAccount')
        }
    }
}

function New-ZtRestorePoint {
    $path = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'
    $name = 'SystemRestorePointCreationFrequency'
    $before = Get-ZtRegValue -Path $path -Name $name
    try {
        Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction Stop
        $old = @(Get-ComputerRestorePoint -ErrorAction SilentlyContinue | ForEach-Object { $_.SequenceNumber })
        # Windows erlaubt sonst nur einen Punkt in 24 Stunden und überspringt weitere ohne Fehler.
        Set-ZtRegValue -Path $path -Name $name -Kind DWord -Value 0
        Checkpoint-Computer -Description 'ZeroTouchWin' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop -WarningAction SilentlyContinue
        $new = @(Get-ComputerRestorePoint -ErrorAction Stop | Where-Object { $old -notcontains $_.SequenceNumber })
        if ($new.Count -eq 0) { throw (Get-ZtText 'run.restoreNone') }
    }
    finally {
        Restore-ZtRegValue -Path $path -Name $name -Before $before
    }
}

function Test-ZtSigned {
    param([string]$File, [string]$Publisher)
    $signature = Get-AuthenticodeSignature -LiteralPath $File -ErrorAction Stop
    return [string]$signature.Status -eq 'Valid' -and $signature.SignerCertificate.Subject -match $Publisher
}

# Freier Platz am Ziel. Bei Netzwerkpfaden lässt er sich so nicht abfragen, dann kommt nichts zurück.
function Get-ZtFreeSpace {
    param([string]$Path)
    try { return (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Path))).AvailableFreeSpace } catch { return }
}

# --- Registry -------------------------------------------------------------
# Direkt über .NET statt über den PowerShell-Provider: So bleiben Datentyp und
# nicht aufgelöste Variablen (%SystemRoot%) für das Rückgängigmachen erhalten.

function Split-ZtRegPath {
    param([string]$Path)
    $parts = $Path -split '\\', 2
    $hive = switch ($parts[0]) {
        'HKLM' { 'LocalMachine' }
        'HKCU' { 'CurrentUser' }
        default { throw (Get-ZtText 'error.regHive' $Path) }
    }
    return [pscustomobject]@{ Hive = $hive; SubKey = $parts[1] }
}

function Open-ZtRegHive {
    param([string]$Hive)
    return [Microsoft.Win32.RegistryKey]::OpenBaseKey([Microsoft.Win32.RegistryHive]$Hive, [Microsoft.Win32.RegistryView]::Registry64)
}

function Get-ZtRegValue {
    param([string]$Path, [string]$Name)
    $p = Split-ZtRegPath $Path
    $base = Open-ZtRegHive $p.Hive
    try {
        $key = $base.OpenSubKey($p.SubKey)
        if (-not $key) { return [pscustomobject]@{ Exists = $false; Kind = $null; Value = $null } }
        try {
            if ($key.GetValueNames() -notcontains $Name) {
                return [pscustomobject]@{ Exists = $false; Kind = $null; Value = $null }
            }
            return [pscustomobject]@{
                Exists = $true
                Kind   = [string]$key.GetValueKind($Name)
                Value  = $key.GetValue($Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
            }
        }
        finally { $key.Close() }
    }
    finally { $base.Close() }
}

function Set-ZtRegValue {
    param([string]$Path, [string]$Name, [string]$Kind, $Value)
    $typed = ConvertTo-ZtRegData -Kind $Kind -Value $Value
    $p = Split-ZtRegPath $Path
    $base = Open-ZtRegHive $p.Hive
    try {
        $key = $base.CreateSubKey($p.SubKey)
        try { $key.SetValue($Name, $typed, [Microsoft.Win32.RegistryValueKind]$Kind) }
        finally { $key.Close() }
    }
    finally { $base.Close() }
}

function Remove-ZtRegValue {
    param([string]$Path, [string]$Name)
    $p = Split-ZtRegPath $Path
    $base = Open-ZtRegHive $p.Hive
    try {
        $key = $base.OpenSubKey($p.SubKey, $true)
        if ($key) {
            try { $key.DeleteValue($Name, $false) } finally { $key.Close() }
        }
    }
    finally { $base.Close() }
}

function Test-ZtRegKey {
    param([string]$Path)
    $p = Split-ZtRegPath $Path
    $base = Open-ZtRegHive $p.Hive
    try {
        $key = $base.OpenSubKey($p.SubKey)
        if ($key) { $key.Close(); return $true }
        return $false
    }
    finally { $base.Close() }
}

# Löscht einen Schlüssel nur, wenn er weder Werte noch Unterschlüssel enthält.
function Remove-ZtRegKeyIfEmpty {
    param([string]$Path)
    $p = Split-ZtRegPath $Path
    $base = Open-ZtRegHive $p.Hive
    try {
        $key = $base.OpenSubKey($p.SubKey)
        if (-not $key) { return }
        $empty = ($key.ValueCount -eq 0 -and $key.SubKeyCount -eq 0)
        $key.Close()
        if ($empty) { $base.DeleteSubKey($p.SubKey, $false) }
    }
    finally { $base.Close() }
}

# Schlüssel, die für diesen Pfad neu entstehen würden, der tiefste zuerst.
function Get-ZtMissingRegKeys {
    param([string]$Path)
    $missing = @()
    $current = $Path
    while (($current -split '\\').Count -gt 2 -and -not (Test-ZtRegKey $current)) {
        $missing += $current
        $current = $current.Substring(0, $current.LastIndexOf('\'))
    }
    return $missing
}

function ConvertTo-ZtRegData {
    param([string]$Kind, $Value)
    # Die Kommas verhindern, dass PowerShell Arrays bei der Rückgabe zerlegt.
    switch ($Kind) {
        'DWord' { return [int]$Value }
        'QWord' { return [long]$Value }
        'Binary' { return , [byte[]]@($Value) }
        'MultiString' { return , [string[]]@($Value) }
        { $_ -in 'String', 'ExpandString' } { return [string]$Value }
        default { throw (Get-ZtText 'error.regKind' $Kind) }
    }
}

function Test-ZtRegEqual {
    param($Current, [string]$Kind, $Value)
    if (-not $Current.Exists -or $Current.Kind -ne $Kind) { return $false }
    return ((@($Current.Value) -join '|') -ceq (@($Value) -join '|'))
}

function Restore-ZtRegValue {
    param([string]$Path, [string]$Name, $Before)
    if ($Before.Exists) { Set-ZtRegValue -Path $Path -Name $Name -Kind $Before.Kind -Value $Before.Value }
    else { Remove-ZtRegValue -Path $Path -Name $Name }
}
