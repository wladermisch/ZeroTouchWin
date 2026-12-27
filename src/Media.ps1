# Unbeaufsichtigte Installation: vorhandenen Installationsstick ergänzen oder ISO neu packen.
# Das Windows-Abbild selbst (install.wim/esd) bleibt immer unverändert.

$script:ZtPayloadName = 'ZeroTouchWin'
# Vorläufiges Konto, wenn der Name erst am neuen PC gefragt wird. Es wird danach gelöscht.
$script:ZtSetupAccount = 'Einrichtung'
$script:ZtAnswerBackup = 'autounattend.xml.vor-zerotouchwin'

# Öffentliche Installationsschlüssel von Microsoft. Sie wählen nur die Edition aus und aktivieren nichts.
$script:ZtEditions = [ordered]@{
    auto = @{ Title = 'Automatisch (Lizenz im PC, sonst Nachfrage)'; Key = '' }
    home = @{ Title = 'Windows 11 Home'; Key = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7' }
    pro  = @{ Title = 'Windows 11 Pro'; Key = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T' }
}
$script:ZtRegions = [ordered]@{
    'de-DE' = @{ Title = 'Deutschland'; Keyboard = '0407:00000407'; TimeZone = 'W. Europe Standard Time' }
    'de-AT' = @{ Title = 'Österreich'; Keyboard = '0c07:00000407'; TimeZone = 'W. Europe Standard Time' }
    'de-CH' = @{ Title = 'Schweiz'; Keyboard = '0807:00000807'; TimeZone = 'W. Europe Standard Time' }
    'en-GB' = @{ Title = 'Großbritannien'; Keyboard = '0809:00000809'; TimeZone = 'GMT Standard Time' }
    'en-US' = @{ Title = 'USA (Ostküste)'; Keyboard = '0409:00000409'; TimeZone = 'Eastern Standard Time' }
}

# --- Eingaben prüfen --------------------------------------------------------

function Assert-ZtUserName {
    param([string]$User)
    if ($user -ne $user.Trim() -or $user.Length -lt 1 -or $user.Length -gt 20 -or $user -match '[/\\\[\]:;|=,+*?<>"%@&]' -or $user.EndsWith('.')) {
        throw 'Der Benutzername muss 1 bis 20 Zeichen haben und darf keine Sonderzeichen wie / \ : * ? " < > | % & enthalten.'
    }
    if ($user -in 'Administrator', 'Gast', 'Guest', 'DefaultAccount', 'System', 'None', 'WDAGUtilityAccount', 'Network Service', 'Local Service') {
        throw "Der Benutzername $user ist von Windows reserviert."
    }
}

function Assert-ZtComputerName {
    param([string]$Computer)
    if ($computer) {
        if ($computer -notmatch '^(?!-)[A-Za-z0-9-]{1,15}(?<!-)$' -or $computer -match '^\d+$') {
            throw 'Der PC-Name darf höchstens 15 Buchstaben, Ziffern und Bindestriche haben und nicht nur aus Ziffern bestehen.'
        }
    }
}

function Assert-ZtSetup {
    param([Parameter(Mandatory)]$Setup)
    Assert-ZtUserName $Setup.User
    Assert-ZtComputerName $Setup.Computer
    if ($Setup.Computer -eq $Setup.User) { throw 'PC-Name und Benutzername müssen verschieden sein.' }
    if (-not $script:ZtEditions.Contains([string]$Setup.Edition)) { throw "Unbekannte Edition: $($Setup.Edition)" }
    if (-not $script:ZtRegions.Contains([string]$Setup.Region)) { throw "Unbekannte Region: $($Setup.Region)" }
}

# --- Installationsmedium erkennen -------------------------------------------

function Get-ZtMediaInfo {
    param([Parameter(Mandatory)][string]$Path)
    $image = 'install.wim', 'install.esd', 'install.swm' |
        ForEach-Object { Join-Path $Path "sources/$_" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $image -or -not (Test-Path -LiteralPath (Join-Path $Path 'sources/boot.wim'))) {
        throw 'Hier liegt kein Windows-Installationsmedium. Bitte zuerst mit dem Media Creation Tool erstellen.'
    }
    $arch = if (Test-Path -LiteralPath (Join-Path $Path 'efi/boot/bootx64.efi')) { 'amd64' }
    elseif (Test-Path -LiteralPath (Join-Path $Path 'efi/boot/bootaa64.efi')) { 'arm64' }
    else { throw 'Die Architektur des Installationsmediums ist nicht erkennbar.' }

    $first = Get-WindowsImage -ImagePath $image -Index 1 -ErrorAction Stop
    if (([version]$first.Version).Build -lt 22000) { throw "Das ist kein Windows 11, sondern $($first.ImageName)." }

    # Ohne passende Sprache würde das Setup trotz Antwortdatei nachfragen.
    $language = ''
    $langIni = Join-Path $Path 'sources/lang.ini'
    if (Test-Path -LiteralPath $langIni) {
        $match = [regex]::Match((Get-Content -LiteralPath $langIni -Raw), '(?ims)^\[Available UI Languages\]\s*^\s*([a-z]{2,3}(?:-[a-z0-9]+)+)\s*=')
        if ($match.Success) { $language = $match.Groups[1].Value }
    }
    return [pscustomobject]@{ Architecture = $arch; Language = $language; Name = $first.ImageName; Version = [string]$first.Version }
}

# Alle beschreibbaren Laufwerke, auf denen bereits ein Windows-Setup liegt.
function Get-ZtMediaDrives {
    return @(Get-Volume -ErrorAction SilentlyContinue |
        Where-Object { $_.DriveLetter -and $_.DriveType -ne 'CD-ROM' -and "$($_.DriveLetter):" -ne $env:SystemDrive } |
        Where-Object { Test-Path -LiteralPath "$($_.DriveLetter):\sources\boot.wim" } |
        ForEach-Object { [pscustomobject]@{ Path = "$($_.DriveLetter):\"; Title = "$($_.DriveLetter): $($_.FileSystemLabel) ($([math]::Round($_.Size / 1GB)) GB)" } })
}

# --- Antwortdatei -----------------------------------------------------------

function New-ZtAnswerFile {
    param([Parameter(Mandatory)]$Setup, [Parameter(Mandatory)]$Media)
    Assert-ZtSetup $Setup
    $region = $script:ZtRegions[[string]$Setup.Region]
    $user = [Security.SecurityElement]::Escape($Setup.User)
    $computer = if ($Setup.Computer) { $Setup.Computer } else { '*' }
    $key = $script:ZtEditions[[string]$Setup.Edition].Key
    $keyXml = if ($key) { "<ProductKey><Key>$key</Key><WillShowUI>OnError</WillShowUI></ProductKey>" } else { '' }
    $attr = "processorArchitecture=`"$($Media.Architecture)`" publicKeyToken=`"31bf3856ad364e35`" language=`"neutral`" versionScope=`"nonSxS`""
    $uiLanguage = if ($Media.Language) { "<UILanguage>$($Media.Language)</UILanguage>" } else { '' }
    $peLanguage = if ($Media.Language) {
        @"
    <component name="Microsoft-Windows-International-Core-WinPE" $attr>
      <SetupUILanguage>$uiLanguage</SetupUILanguage>
      <InputLocale>$($region.Keyboard)</InputLocale>
      <SystemLocale>$($Setup.Region)</SystemLocale>
      $uiLanguage
      <UserLocale>$($Setup.Region)</UserLocale>
    </component>
"@
    } else { '' }

    # Sucht das Medium und kopiert ZeroTouchWin nach C:. "Programme" ist für normale Nutzer
    # schreibgeschützt, das ist wichtig, weil die Skripte später mit Adminrechten laufen.
    $target = 'C:\Program Files\ZeroTouchWin'
    $copy = "cmd.exe /c `"if not exist `"$target\ZeroTouchWin.ps1`" for %d in (D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %d:\ZeroTouchWin\unattend.json xcopy %d:\ZeroTouchWin `"$target`" /e /i /y /h`""
    $copy = [Security.SecurityElement]::Escape($copy)
    $start = [Security.SecurityElement]::Escape("powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -File `"$target\ZeroTouchWin.ps1`" -FirstLogon")

    # Keine DiskConfiguration und kein ImageInstall: Das Setup fragt damit genau nach der Partition.
    return @"
<?xml version="1.0" encoding="utf-8"?>
<!-- Erstellt von ZeroTouchWin. Enthält kein Passwort. -->
<unattend xmlns="urn:schemas-microsoft-com:unattend" xmlns:wcm="http://schemas.microsoft.com/WMIConfig/2002/State">
  <settings pass="windowsPE">
$peLanguage
    <component name="Microsoft-Windows-Setup" $attr>
      <UserData>
        $keyXml
        <AcceptEula>true</AcceptEula>
      </UserData>
    </component>
  </settings>
  <settings pass="specialize">
    <component name="Microsoft-Windows-Shell-Setup" $attr>
      <ComputerName>$computer</ComputerName>
      <TimeZone>$($region.TimeZone)</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" $attr>
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Path>$copy</Path>
        </RunSynchronousCommand>
      </RunSynchronous>
    </component>
  </settings>
  <settings pass="oobeSystem">
    <component name="Microsoft-Windows-International-Core" $attr>
      <InputLocale>$($region.Keyboard)</InputLocale>
      <SystemLocale>$($Setup.Region)</SystemLocale>
      $uiLanguage
      <UserLocale>$($Setup.Region)</UserLocale>
    </component>
    <component name="Microsoft-Windows-Shell-Setup" $attr>
      <UserAccounts>
        <LocalAccounts>
          <LocalAccount wcm:action="add">
            <Name>$user</Name>
            <DisplayName>$user</DisplayName>
            <Group>Administrators</Group>
            <Password><Value></Value><PlainText>true</PlainText></Password>
          </LocalAccount>
        </LocalAccounts>
      </UserAccounts>
      <AutoLogon>
        <Username>$user</Username>
        <Enabled>true</Enabled>
        <LogonCount>1</LogonCount>
        <Password><Value></Value><PlainText>true</PlainText></Password>
      </AutoLogon>
      <OOBE>
        <ProtectYourPC>3</ProtectYourPC>
        <HideEULAPage>true</HideEULAPage>
        <HideWirelessSetupInOOBE>true</HideWirelessSetupInOOBE>
        <HideOnlineAccountScreens>true</HideOnlineAccountScreens>
      </OOBE>
      <FirstLogonCommands>
        <SynchronousCommand wcm:action="add">
          <Order>1</Order>
          <CommandLine>$copy</CommandLine>
        </SynchronousCommand>
        <SynchronousCommand wcm:action="add">
          <Order>2</Order>
          <CommandLine>$start</CommandLine>
        </SynchronousCommand>
      </FirstLogonCommands>
    </component>
  </settings>
</unattend>
"@
}

# --- Auf das Medium schreiben -----------------------------------------------

function Add-ZtToMedia {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Setup, [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$ActionIds)
    $media = Get-ZtMediaInfo $Path
    $xml = New-ZtAnswerFile -Setup $Setup -Media $media
    $null = [xml]$xml # Bricht ab, bevor eine kaputte Datei auf dem Medium landet.
    Write-Zt "Gefunden: $($media.Name), Version $($media.Version), $($media.Architecture)"

    # Fremde Antwortdatei sichern, eine eigene von früher einfach ersetzen.
    $answer = Join-Path $Path 'autounattend.xml'
    $backup = Join-Path $Path $script:ZtAnswerBackup
    if ((Test-Path -LiteralPath $answer) -and -not (Test-ZtOwnAnswerFile $answer)) {
        if (Test-Path -LiteralPath $backup) { throw "Auf dem Medium liegen schon eine fremde autounattend.xml und eine Sicherung davon. Bitte $($script:ZtAnswerBackup) zuerst entfernen." }
        Move-Item -LiteralPath $answer -Destination $backup
        Write-Zt "Vorhandene autounattend.xml gesichert als $($script:ZtAnswerBackup)." -Level warn
    }

    $payload = Join-Path $Path $script:ZtPayloadName
    if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload -Recurse -Force -ErrorAction Stop }
    $null = New-Item -ItemType Directory -Path $payload -ErrorAction Stop
    foreach ($item in 'ZeroTouchWin.ps1', 'Start.bat', 'src', 'config', 'ui', 'LICENSE', 'THIRD-PARTY-NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $script:ZtRoot $item) -Destination $payload -Recurse -ErrorAction Stop
    }
    $plan = [pscustomobject]@{ version = 1; askUser = [bool]$Setup.AskUser; user = $Setup.User; setupAccount = ''; actions = @($ActionIds) } | ConvertTo-Json
    $utf8 = New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText((Join-Path $payload 'unattend.json'), $plan, $utf8)
    # Die Antwortdatei zuletzt: Ein halb beschriebener Stick startet so keine Automatik.
    [IO.File]::WriteAllText($answer, $xml, $utf8)
}

function Test-ZtOwnAnswerFile {
    param([string]$File)
    return (Get-Content -LiteralPath $File -Raw -Encoding UTF8) -match 'Erstellt von ZeroTouchWin'
}

function Remove-ZtFromMedia {
    param([Parameter(Mandatory)][string]$Path)
    $answer = Join-Path $Path 'autounattend.xml'
    $backup = Join-Path $Path $script:ZtAnswerBackup
    $payload = Join-Path $Path $script:ZtPayloadName
    if ((Test-Path -LiteralPath $answer) -and (Test-ZtOwnAnswerFile $answer)) { Remove-Item -LiteralPath $answer -Force -ErrorAction Stop }
    if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload -Recurse -Force -ErrorAction Stop }
    if ((Test-Path -LiteralPath $backup) -and -not (Test-Path -LiteralPath $answer)) { Move-Item -LiteralPath $backup -Destination $answer }
}

function Invoke-ZtMediaJob {
    param([Parameter(Mandatory)][ValidateSet('usb', 'stick', 'iso', 'clean')][string]$Mode, $Setup, [string[]]$ActionIds, [string]$Path, [string]$OutputIso, [string]$StickKey)
    $ProgressPreference = 'SilentlyContinue'
    switch ($Mode) {
        'clean' {
            Remove-ZtFromMedia $Path
            Write-Zt "ZeroTouchWin wurde von $Path entfernt." -Level ok -Percent 100
        }
        'usb' {
            Write-Zt "Prüfe $Path ..." -Percent 10
            Add-ZtToMedia -Path $Path -Setup $Setup -ActionIds $ActionIds
            Write-Zt "Stick ist fertig: $Path. PC davon starten, Partition wählen, der Rest läuft allein." -Level ok -Percent 100
        }
        'stick' { New-ZtStick -Source $Path -StickKey $StickKey -Setup $Setup -ActionIds $ActionIds }
        'iso' { New-ZtIso -Source $Path -Output $OutputIso -Setup $Setup -ActionIds $ActionIds }
    }
    return [pscustomobject]@{ Failed = 0; Changed = 0; Report = $null }
}

# --- ISO --------------------------------------------------------------------

# Direkt vom Symbolserver von Microsoft, Adresse und Prüfsumme aus dem winget-Paket Microsoft.OSCDIMG.
# winget selbst scheidet aus: Es verweigert portable Pakete, sobald es mit Adminrechten läuft (0x8A15007D).
$script:ZtOscdimgUrl = 'https://msdl.microsoft.com/download/symbols/oscdimg.exe/688CABB065000/oscdimg.exe'
$script:ZtOscdimgHash = '2000160B2C5044691B2F9A0AC308E5207F273D4880A572457AF16D05886BA861'

function Test-ZtOscdimg {
    param([string]$File)
    return (Test-Path -LiteralPath $File) -and (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash -eq $script:ZtOscdimgHash
}

function Get-ZtOscdimg {
    $tool = Join-Path $script:ZtDataDir 'oscdimg.exe'
    if (Test-ZtOscdimg $tool) { return $tool }
    Write-Zt 'Lade oscdimg von Microsoft ...'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $script:ZtOscdimgUrl -OutFile $tool -UseBasicParsing -ErrorAction Stop
    }
    catch { throw "oscdimg ließ sich nicht von Microsoft laden. Besteht eine Internetverbindung? $($_.Exception.Message)" }
    if (-not (Test-ZtOscdimg $tool)) {
        Remove-Item -LiteralPath $tool -Force
        throw 'Die Prüfsumme von oscdimg stimmt nicht. Die Datei wurde gelöscht.'
    }
    return $tool
}

# efisys.bin fragt beim Start nach einem Tastendruck. Das ist Absicht: Mit der Variante ohne
# Nachfrage würde eine VM nach jedem Neustart wieder das Setup von der ISO starten.
function Get-ZtIsoArguments {
    param([string]$Folder, [string]$Output, [string]$Architecture)
    $efi = "pEF,e,b`"$Folder\efi\microsoft\boot\efisys.bin`""
    $boot = if ($Architecture -eq 'amd64') { "2#p0,e,b`"$Folder\boot\etfsboot.com`"#$efi" } else { "1#$efi" }
    return "-m -o -u2 -udfver102 -bootdata:$boot -lZEROTOUCHWIN `"$Folder`" `"$Output`""
}

function Mount-ZtIso {
    param([string]$Path)
    $disk = Mount-DiskImage -ImagePath $Path -PassThru -ErrorAction Stop
    for ($i = 0; $i -lt 20; $i++) {
        $letter = ($disk | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
        if ($letter) { return $letter }
        Start-Sleep -Milliseconds 500
    }
    throw 'Die ISO hat keinen Laufwerksbuchstaben bekommen.'
}

function New-ZtIso {
    param([string]$Source, [string]$Output, $Setup, [string[]]$ActionIds)
    Assert-ZtSetup $Setup
    if ([IO.Path]::GetFullPath($Source) -eq [IO.Path]::GetFullPath($Output)) { throw 'Die neue ISO darf die Original-ISO nicht überschreiben.' }
    # Gebraucht werden der entpackte Inhalt und die neue Datei, eventuell auf demselben Laufwerk.
    $size = (Get-Item -LiteralPath $Source -ErrorAction Stop).Length
    $work = Join-Path $script:ZtDataDir "iso_$($script:ZtRunId)"
    foreach ($folder in $script:ZtDataDir, (Split-Path $Output -Parent)) {
        $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($folder))).AvailableFreeSpace
        if ($free -lt 2.2 * $size) { throw "Zu wenig Platz auf $([IO.Path]::GetPathRoot($folder)): nötig sind etwa $([math]::Ceiling(2.2 * $size / 1GB)) GB." }
    }
    $tool = Get-ZtOscdimg

    $mounted = $false
    try {
        Write-Zt 'Öffne ISO ...' -Percent 5
        $mounted = $true
        $letter = Mount-ZtIso $Source

        $media = Get-ZtMediaInfo "${letter}:\"
        Write-Zt 'Kopiere Inhalt, das dauert einige Minuten ...' -Percent 15
        $null = New-Item -ItemType Directory -Force -Path $work
        # /A-:R entfernt den Schreibschutz, den alle Dateien von einer ISO haben.
        $null = & "$env:SystemRoot\System32\robocopy.exe" "${letter}:\." $work /E /A-:R /R:1 /W:1 /NFL /NDL /NJH /NJS /NP
        if ($LASTEXITCODE -ge 8) { throw "Kopieren fehlgeschlagen (robocopy $LASTEXITCODE)." }
        if ($script:ZtSync -and $script:ZtSync.Cancel) { throw 'Abgebrochen. Es wurde keine ISO erstellt.' }

        Add-ZtToMedia -Path $work -Setup $Setup -ActionIds $ActionIds
        Write-Zt 'Baue neue ISO ...' -Percent 60
        $process = Start-Process -FilePath $tool -ArgumentList (Get-ZtIsoArguments -Folder $work -Output $Output -Architecture $media.Architecture) -WindowStyle Hidden -PassThru
        $null = $process.Handle
        $process.WaitForExit()
        if ($process.ExitCode -ne 0) {
            Remove-Item -LiteralPath $Output -Force -ErrorAction SilentlyContinue
            throw "oscdimg meldet Fehler $($process.ExitCode)."
        }
        Write-Zt "ISO ist fertig: $Output" -Level ok -Percent 100
    }
    finally {
        if ($mounted) { $null = Dismount-DiskImage -ImagePath $Source -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
