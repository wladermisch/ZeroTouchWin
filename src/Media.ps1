# Unbeaufsichtigte Installation: vorhandenen Installationsstick ergänzen oder ISO neu packen.
# Das Windows-Abbild selbst (install.wim/esd) bleibt immer unverändert.

$script:ZtPayloadName = 'ZeroTouchWin'
# Vorläufiges Konto, wenn der Name erst am neuen PC gefragt wird. Es wird danach gelöscht.
$script:ZtSetupAccount = 'ZtSetup'
$script:ZtAnswerBackup = 'autounattend.xml.vor-zerotouchwin'

# Öffentliche Installationsschlüssel von Microsoft. Sie wählen nur die Edition aus und aktivieren nichts.
$script:ZtEditions = [ordered]@{
    auto = @{ Key = '' }
    home = @{ Key = 'YTMG3-N6DKC-DKB77-7M9GH-8HVX7' }
    pro  = @{ Key = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T' }
}
# Region, übliche Tastatur nach Microsofts Liste (Default Input Profiles) und Zeitzone.
# Wo die Tastatur keine lateinischen Buchstaben hat, kommt die englische dazu, sonst ließe sich kein WLAN-Passwort tippen.
$script:ZtRegions = [ordered]@{
    'de-DE' = @{ Keyboard = '0407:00000407'; TimeZone = 'W. Europe Standard Time' }
    'de-AT' = @{ Keyboard = '0c07:00000407'; TimeZone = 'W. Europe Standard Time' }
    'de-CH' = @{ Keyboard = '0807:00000807'; TimeZone = 'W. Europe Standard Time' }
    'de-LI' = @{ Keyboard = '1407:00000807'; TimeZone = 'W. Europe Standard Time' }
    'de-LU' = @{ Keyboard = '1007:00000407'; TimeZone = 'W. Europe Standard Time' }
    'en-US' = @{ Keyboard = '0409:00000409'; TimeZone = 'Eastern Standard Time' }
    'en-GB' = @{ Keyboard = '0809:00000809'; TimeZone = 'GMT Standard Time' }
    'en-IE' = @{ Keyboard = '1809:00001809'; TimeZone = 'GMT Standard Time' }
    'en-AU' = @{ Keyboard = '0c09:00000409'; TimeZone = 'AUS Eastern Standard Time' }
    'en-CA' = @{ Keyboard = '1009:00000409'; TimeZone = 'Eastern Standard Time' }
    'en-NZ' = @{ Keyboard = '1409:00001409'; TimeZone = 'New Zealand Standard Time' }
    'en-IN' = @{ Keyboard = '4009:00004009'; TimeZone = 'India Standard Time' }
    'en-ZA' = @{ Keyboard = '1c09:00000409'; TimeZone = 'South Africa Standard Time' }
    'en-SG' = @{ Keyboard = '4809:00000409'; TimeZone = 'Singapore Standard Time' }
    'fr-FR' = @{ Keyboard = '040c:0000040c'; TimeZone = 'Romance Standard Time' }
    'fr-BE' = @{ Keyboard = '080c:0000080c'; TimeZone = 'Romance Standard Time' }
    'fr-CH' = @{ Keyboard = '100c:0000100c'; TimeZone = 'W. Europe Standard Time' }
    'fr-CA' = @{ Keyboard = '0c0c:00001009'; TimeZone = 'Eastern Standard Time' }
    'fr-LU' = @{ Keyboard = '140c:0000100c'; TimeZone = 'W. Europe Standard Time' }
    'nl-NL' = @{ Keyboard = '0413:00020409'; TimeZone = 'W. Europe Standard Time' }
    'nl-BE' = @{ Keyboard = '0813:00000813'; TimeZone = 'Romance Standard Time' }
    'it-IT' = @{ Keyboard = '0410:00000410'; TimeZone = 'W. Europe Standard Time' }
    'it-CH' = @{ Keyboard = '0810:0000100c'; TimeZone = 'W. Europe Standard Time' }
    'es-ES' = @{ Keyboard = '0c0a:0000040a'; TimeZone = 'Romance Standard Time' }
    'es-MX' = @{ Keyboard = '080a:0000080a'; TimeZone = 'Central Standard Time (Mexico)' }
    'es-AR' = @{ Keyboard = '2c0a:0000080a'; TimeZone = 'Argentina Standard Time' }
    'es-CO' = @{ Keyboard = '240a:0000080a'; TimeZone = 'SA Pacific Standard Time' }
    'es-CL' = @{ Keyboard = '340a:0000080a'; TimeZone = 'Pacific SA Standard Time' }
    'pt-PT' = @{ Keyboard = '0816:00000816'; TimeZone = 'GMT Standard Time' }
    'pt-BR' = @{ Keyboard = '0416:00000416'; TimeZone = 'E. South America Standard Time' }
    'da-DK' = @{ Keyboard = '0406:00000406'; TimeZone = 'Romance Standard Time' }
    'sv-SE' = @{ Keyboard = '041d:0000041d'; TimeZone = 'W. Europe Standard Time' }
    'nb-NO' = @{ Keyboard = '0414:00000414'; TimeZone = 'W. Europe Standard Time' }
    'fi-FI' = @{ Keyboard = '040b:0000040b'; TimeZone = 'FLE Standard Time' }
    'is-IS' = @{ Keyboard = '040f:0000040f'; TimeZone = 'Greenwich Standard Time' }
    'et-EE' = @{ Keyboard = '0425:00000425'; TimeZone = 'FLE Standard Time' }
    'lv-LV' = @{ Keyboard = '0426:00020426'; TimeZone = 'FLE Standard Time' }
    'lt-LT' = @{ Keyboard = '0427:00010427'; TimeZone = 'FLE Standard Time' }
    'pl-PL' = @{ Keyboard = '0415:00000415'; TimeZone = 'Central European Standard Time' }
    'cs-CZ' = @{ Keyboard = '0405:00000405'; TimeZone = 'Central Europe Standard Time' }
    'sk-SK' = @{ Keyboard = '041b:0000041b'; TimeZone = 'Central Europe Standard Time' }
    'hu-HU' = @{ Keyboard = '040e:0000040e'; TimeZone = 'Central Europe Standard Time' }
    'sl-SI' = @{ Keyboard = '0424:00000424'; TimeZone = 'Central Europe Standard Time' }
    'hr-HR' = @{ Keyboard = '041a:0000041a'; TimeZone = 'Central European Standard Time' }
    'ro-RO' = @{ Keyboard = '0418:00010418'; TimeZone = 'GTB Standard Time' }
    'bg-BG' = @{ Keyboard = '0402:00030402;0409:00000409'; TimeZone = 'FLE Standard Time' }
    'el-GR' = @{ Keyboard = '0408:00000408;0409:00000409'; TimeZone = 'GTB Standard Time' }
    'uk-UA' = @{ Keyboard = '0422:00020422;0409:00000409'; TimeZone = 'FLE Standard Time' }
    'tr-TR' = @{ Keyboard = '041f:0000041f'; TimeZone = 'Turkey Standard Time' }
    'he-IL' = @{ Keyboard = '040d:0002040d;0409:00000409'; TimeZone = 'Israel Standard Time' }
    'ja-JP' = @{ Keyboard = '0411:{03B5835F-F03C-411B-9CE2-AA23E1171E36}{A76C93D9-5523-4E90-AAFA-4DB112F9AC76}'; TimeZone = 'Tokyo Standard Time' }
    'ko-KR' = @{ Keyboard = '0412:{A028AE76-01B1-46C2-99C4-ACD9858AE02F}{B5FE1F02-D5F2-4445-9C03-C568F23C99A1}'; TimeZone = 'Korea Standard Time' }
    'zh-CN' = @{ Keyboard = '0804:{81D4E9C9-1D3B-41BC-9E6C-4B40BF79E35E}{FA550B04-5AD7-411F-A5AC-CA038EC515D7}'; TimeZone = 'China Standard Time' }
    'zh-TW' = @{ Keyboard = '0404:{B115690A-EA02-48D5-A231-E3578D2FDF80}{B2F9C502-1742-11D4-9790-0080C882687E}'; TimeZone = 'Taipei Standard Time' }
}

function Get-ZtEditionTitle {
    param([string]$Key)
    switch ($Key) { 'home' { 'Windows 11 Home' } 'pro' { 'Windows 11 Pro' } default { Get-ZtText 'edition.auto' } }
}

# Name in der eigenen Sprache, so findet ihn jeder ohne Übersetzung.
function Get-ZtRegionTitle {
    param([string]$Region)
    $name = [Globalization.CultureInfo]::GetCultureInfo($Region).NativeName
    return $name.Substring(0, 1).ToUpper() + $name.Substring(1)
}

# Länder wie die USA haben mehrere Zeitzonen. Steht dieser PC im selben Land, passt seine am ehesten.
function Get-ZtRegionTimeZone {
    param([string]$Region, [string]$Culture = [Globalization.CultureInfo]::CurrentCulture.Name, [string]$Local = [TimeZoneInfo]::Local.Id)
    if ($Region -eq $Culture -and $Local -match '^(UTC|[A-Z][\w. ()+-]*Time( \(Mexico\))?)$') { return $Local }
    return $script:ZtRegions[$Region].TimeZone
}

# Vorschlag passend zu diesem PC: gleiche Region, sonst gleiche Sprache, sonst USA.
function Get-ZtDefaultRegion {
    param([string]$Culture = [Globalization.CultureInfo]::CurrentCulture.Name)
    if ($script:ZtRegions.Contains($Culture)) { return $Culture }
    $same = @($script:ZtRegions.Keys | Where-Object { ($_ -split '-')[0] -eq ($Culture -split '-')[0] })
    if ($same.Count) { return $same[0] }
    return 'en-US'
}

# --- Eingaben prüfen --------------------------------------------------------

function Assert-ZtUserName {
    param([string]$User)
    if ($user -ne $user.Trim() -or $user.Length -lt 1 -or $user.Length -gt 20 -or $user -match '[/\\\[\]:;|=,+*?<>"%@&]' -or $user.EndsWith('.')) {
        throw (Get-ZtText 'check.userChars')
    }
    if ($user -in 'Administrator', 'Gast', 'Guest', 'DefaultAccount', 'System', 'None', 'WDAGUtilityAccount', 'Network Service', 'Local Service') {
        throw (Get-ZtText 'check.userReserved' $user)
    }
}

function Assert-ZtComputerName {
    param([string]$Computer)
    if ($computer) {
        if ($computer -notmatch '^(?!-)[A-Za-z0-9-]{1,15}(?<!-)$' -or $computer -match '^\d+$') {
            throw (Get-ZtText 'check.computer')
        }
    }
}

function Assert-ZtSetup {
    param([Parameter(Mandatory)]$Setup)
    Assert-ZtUserName $Setup.User
    Assert-ZtComputerName $Setup.Computer
    if ($Setup.Computer -eq $Setup.User) { throw (Get-ZtText 'check.same') }
    if (-not $script:ZtEditions.Contains([string]$Setup.Edition)) { throw (Get-ZtText 'check.edition' $Setup.Edition) }
    if (-not $script:ZtRegions.Contains([string]$Setup.Region)) { throw (Get-ZtText 'check.region' $Setup.Region) }
}

# --- Installationsmedium erkennen -------------------------------------------

function Get-ZtMediaInfo {
    param([Parameter(Mandatory)][string]$Path)
    $image = 'install.wim', 'install.esd', 'install.swm' |
        ForEach-Object { Join-Path $Path "sources/$_" } | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $image -or -not (Test-Path -LiteralPath (Join-Path $Path 'sources/boot.wim'))) {
        throw (Get-ZtText 'media.none')
    }
    $arch = if (Test-Path -LiteralPath (Join-Path $Path 'efi/boot/bootx64.efi')) { 'amd64' }
    elseif (Test-Path -LiteralPath (Join-Path $Path 'efi/boot/bootaa64.efi')) { 'arm64' }
    else { throw (Get-ZtText 'media.arch') }

    $first = Get-WindowsImage -ImagePath $image -Index 1 -ErrorAction Stop
    if (([version]$first.Version).Build -lt 22000) { throw (Get-ZtText 'media.notWin11' $first.ImageName) }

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
    # Ein fehlender Ordner oder ein unpassender Treiber darf die Installation nicht aufhalten.
    $drivers = "cmd.exe /c `"(for %d in (D E F G H I J K L M N O P Q R S T U V W Y Z) do if exist %d:\$($script:ZtDriverFolders.Network) pnputil /add-driver %d:\$($script:ZtDriverFolders.Network)\*.inf /subdirs /install) & exit 0`""
    $drivers = [Security.SecurityElement]::Escape($drivers)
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
      <TimeZone>$(Get-ZtRegionTimeZone ([string]$Setup.Region))</TimeZone>
    </component>
    <component name="Microsoft-Windows-Deployment" $attr>
      <RunSynchronous>
        <RunSynchronousCommand wcm:action="add">
          <Order>1</Order>
          <Path>$copy</Path>
        </RunSynchronousCommand>
        <RunSynchronousCommand wcm:action="add">
          <Order>2</Order>
          <Path>$drivers</Path>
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

# '$WinPEDriver$' durchsucht das Windows-Setup selbst, lädt die Treiber und übernimmt sie ins neue Windows.
# Netzwerktreiber braucht es dort nicht, manche laufen da auch nicht. Sie liegen daneben, und die
# Antwortdatei installiert sie, sobald das neue Windows zum ersten Mal startet.
$script:ZtDriverFolders = @{ Setup = '$WinPEDriver$/ZeroTouchWin'; Network = 'ZeroTouchWin-Treiber' }

function Set-ZtMediaDrivers {
    param([string]$Path, [string]$DriverFolder)
    foreach ($name in $script:ZtDriverFolders.Values) {
        $own = Join-Path $Path $name
        if (Test-Path -LiteralPath $own) { Remove-Item -LiteralPath $own -Recurse -Force -ErrorAction Stop }
    }
    if ($DriverFolder) {
        foreach ($package in Get-ChildItem -LiteralPath $DriverFolder -Directory) {
            $kind = if (Test-ZtNetworkDriver $package.FullName) { 'Network' } else { 'Setup' }
            $target = Join-Path $Path $script:ZtDriverFolders[$kind]
            $null = New-Item -ItemType Directory -Force -Path $target -ErrorAction Stop
            Copy-Item -LiteralPath $package.FullName -Destination $target -Recurse -ErrorAction Stop
        }
    }
    $root = Join-Path $Path '$WinPEDriver$'
    if ((Test-Path -LiteralPath $root) -and -not (Get-ChildItem -LiteralPath $root -Force)) { Remove-Item -LiteralPath $root -Force }
}

function Add-ZtToMedia {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Setup, [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$ActionIds, [string]$DriverFolder)
    $media = Get-ZtMediaInfo $Path
    $xml = New-ZtAnswerFile -Setup $Setup -Media $media
    $null = [xml]$xml # Bricht ab, bevor eine kaputte Datei auf dem Medium landet.
    Write-Zt (Get-ZtText 'media.found' $media.Name $media.Version $media.Architecture)

    # Fremde Antwortdatei sichern, eine eigene von früher einfach ersetzen.
    $answer = Join-Path $Path 'autounattend.xml'
    $backup = Join-Path $Path $script:ZtAnswerBackup
    if ((Test-Path -LiteralPath $answer) -and -not (Test-ZtOwnAnswerFile $answer)) {
        if (Test-Path -LiteralPath $backup) { throw (Get-ZtText 'media.foreign' $script:ZtAnswerBackup) }
        Move-Item -LiteralPath $answer -Destination $backup
        Write-Zt (Get-ZtText 'media.backup' $script:ZtAnswerBackup) -Level warn
    }

    $payload = Join-Path $Path $script:ZtPayloadName
    if (Test-Path -LiteralPath $payload) { Remove-Item -LiteralPath $payload -Recurse -Force -ErrorAction Stop }
    $null = New-Item -ItemType Directory -Path $payload -ErrorAction Stop
    foreach ($item in 'ZeroTouchWin.ps1', 'Start.bat', 'src', 'config', 'lang', 'ui', 'LICENSE', 'THIRD-PARTY-NOTICES.md') {
        Copy-Item -LiteralPath (Join-Path $script:ZtRoot $item) -Destination $payload -Recurse -ErrorAction Stop
    }
    $plan = [pscustomobject]@{ version = 1; askUser = [bool]$Setup.AskUser; user = $Setup.User; setupAccount = ''; officeLanguage = [string]$Setup.OfficeLanguage; actions = @($ActionIds); profiles = @($Setup.Profiles | Where-Object { $_ }) } | ConvertTo-Json -Depth 5
    $utf8 = New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText((Join-Path $payload 'unattend.json'), $plan, $utf8)
    # Mit BOM, sonst liest PowerShell 5.1 Umlaute falsch.
    if (([string]$Setup.Commands).Trim()) { [IO.File]::WriteAllText((Join-Path $payload $script:ZtCommandsName), [string]$Setup.Commands, (New-Object Text.UTF8Encoding $true)) }
    Set-ZtMediaDrivers -Path $Path -DriverFolder $DriverFolder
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
    Set-ZtMediaDrivers -Path $Path
    if ((Test-Path -LiteralPath $backup) -and -not (Test-Path -LiteralPath $answer)) { Move-Item -LiteralPath $backup -Destination $answer }
}

function Invoke-ZtMediaJob {
    param([Parameter(Mandatory)][ValidateSet('usb', 'stick', 'iso', 'clean')][string]$Mode, $Setup, [string[]]$ActionIds, [string]$Path, [string]$OutputIso, [string]$StickKey, [hashtable]$Drivers)
    $ProgressPreference = 'SilentlyContinue'
    try {
        switch ($Mode) {
            'clean' {
                Remove-ZtFromMedia $Path
                Write-Zt (Get-ZtText 'media.removed' $Path) -Level ok -Percent 100
            }
            'usb' {
                Write-Zt (Get-ZtText 'media.check' $Path) -Percent 5
                $folder = Save-ZtDrivers -Drivers $Drivers -Architecture (Get-ZtMediaInfo $Path).Architecture
                Add-ZtToMedia -Path $Path -Setup $Setup -ActionIds $ActionIds -DriverFolder $folder
                Write-Zt (Get-ZtText 'media.usbDone' $Path) -Level ok -Percent 100
            }
            'stick' { New-ZtStick -Source $Path -StickKey $StickKey -Setup $Setup -ActionIds $ActionIds -Drivers $Drivers }
            'iso' { New-ZtIso -Source $Path -Output $OutputIso -Setup $Setup -ActionIds $ActionIds -Drivers $Drivers }
        }
    }
    finally { Remove-Item -LiteralPath (Get-ZtDriverWork) -Recurse -Force -ErrorAction SilentlyContinue }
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
    Write-Zt (Get-ZtText 'iso.toolLoad')
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri $script:ZtOscdimgUrl -OutFile $tool -UseBasicParsing -ErrorAction Stop
    }
    catch { throw (Get-ZtText 'iso.toolFailed' $_.Exception.Message) }
    if (-not (Test-ZtOscdimg $tool)) {
        Remove-Item -LiteralPath $tool -Force
        throw (Get-ZtText 'iso.toolBad')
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

function Get-ZtUsedSpace {
    param([string]$Drive)
    $info = New-Object IO.DriveInfo $Drive
    return [double]($info.TotalSize - $info.TotalFreeSpace)
}

# Was wirklich auf dem Laufwerk angekommen ist. Der belegte Platz springt dagegen, weil Dateien vorab Platz bekommen.
function Get-ZtWrittenBytes {
    param([string]$Drive)
    try { return [double](Get-CimInstance Win32_PerfRawData_PerfDisk_LogicalDisk -Filter "Name='$($Drive.Substring(0, 2))'" -ErrorAction Stop).DiskWriteBytesPersec }
    catch { return }
}

# Ausgangspunkt für den Fortschritt. Beim Stick zählen die geschriebenen Bytes. Auf der Festplatte schreiben auch
# andere Programme, dort zählt wie bei fehlendem Zähler der belegte Platz.
function Get-ZtCopyStart {
    param([string]$Drive, [switch]$Iso)
    $written = if (-not $Iso) { Get-ZtWrittenBytes $Drive }
    if ($written -gt 0) { return @{ Drive = $Drive; Counter = $true; Base = $written } }
    return @{ Drive = $Drive; Counter = $false; Base = Get-ZtUsedSpace $Drive }
}

function Get-ZtCopied {
    param([hashtable]$Start)
    $now = if ($Start.Counter) { Get-ZtWrittenBytes $Start.Drive } else { Get-ZtUsedSpace $Start.Drive }
    return [math]::Max([double]0, [double]$now - $Start.Base)
}

# Startet ein Programm unsichtbar und meldet den Fortschritt. $From und $Span legen fest, welchen Teil
# des Balkens dieser Schritt füllt.
function Invoke-ZtCopy {
    param([string]$File, [string]$Arguments, [hashtable]$Start, [double]$Total, [int]$From = 10, [int]$Span = 85, [switch]$Iso)
    $process = Start-Process -FilePath $File -ArgumentList $Arguments -WindowStyle Hidden -PassThru
    $null = $process.Handle
    $last = -10
    $before = Get-ZtCopied $Start
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while (-not $process.WaitForExit(1000)) {
        if (-not $Iso) { $null = Close-ZtFormatPrompt }
        if ($script:ZtSync -and $script:ZtSync.Cancel) {
            try { $process.Kill(); $process.WaitForExit() } catch { Write-Zt $_.Exception.Message -Level warn }
            if ($Iso) { throw (Get-ZtText 'iso.cancelled') }
            throw (Get-ZtText 'stick.cancelledPartial')
        }
        $done = Get-ZtCopied $Start
        $percent = [math]::Min(99, [int](100 * $done / $Total))
        # Auch ohne neue Prozente regelmäßig melden, sonst wirkt ein langsamer Stick wie ein Absturz.
        if ($percent -lt $last + 5 -and $watch.Elapsed.TotalSeconds -lt 20) { continue }
        $speed = [math]::Max([double]0, $done - $before) / 1MB / $watch.Elapsed.TotalSeconds
        $text = if ($Iso) { Get-ZtText 'iso.progress' $percent }
        elseif ($speed -lt 0.5) { Get-ZtText 'stick.pause' $percent }
        else { Get-ZtText 'stick.progress' $percent ($done / 1GB) ($Total / 1GB) $speed }
        Write-Zt $text -Percent ($From + [int]($Span * $percent / 100))
        $last = $percent; $before = $done; $watch.Restart()
    }
    return $process.ExitCode
}

function Mount-ZtIso {
    param([string]$Path)
    $disk = Mount-DiskImage -ImagePath $Path -PassThru -ErrorAction Stop
    for ($i = 0; $i -lt 20; $i++) {
        $letter = ($disk | Get-Volume -ErrorAction SilentlyContinue).DriveLetter
        if ($letter) { return $letter }
        Start-Sleep -Milliseconds 500
    }
    throw (Get-ZtText 'iso.noLetter')
}

function New-ZtIso {
    param([string]$Source, [string]$Output, $Setup, [string[]]$ActionIds, [hashtable]$Drivers)
    Assert-ZtSetup $Setup
    if ([IO.Path]::GetFullPath($Source) -eq [IO.Path]::GetFullPath($Output)) { throw (Get-ZtText 'iso.overwrite') }
    # Gebraucht werden der entpackte Inhalt und die neue Datei, eventuell auf demselben Laufwerk.
    $size = (Get-Item -LiteralPath $Source -ErrorAction Stop).Length
    $work = Join-Path $script:ZtDataDir "iso_$($script:ZtRunId)"
    foreach ($folder in $script:ZtDataDir, (Split-Path $Output -Parent)) {
        $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($folder))).AvailableFreeSpace
        if ($free -lt 2.2 * $size) { throw (Get-ZtText 'iso.noSpace' ([IO.Path]::GetPathRoot($folder)) ([math]::Ceiling(2.2 * $size / 1GB))) }
    }
    $tool = Get-ZtOscdimg

    $mounted = $false
    try {
        Write-Zt (Get-ZtText 'iso.open') -Percent 5
        $mounted = $true
        $letter = Mount-ZtIso $Source

        $media = Get-ZtMediaInfo "${letter}:\"
        $folder = Save-ZtDrivers -Drivers $Drivers -Architecture $media.Architecture
        Write-Zt (Get-ZtText 'iso.copy') -Percent 15
        $null = New-Item -ItemType Directory -Force -Path $work
        # /A-:R entfernt den Schreibschutz, den alle Dateien von einer ISO haben.
        $drive = [IO.Path]::GetPathRoot($work)
        $code = Invoke-ZtCopy -Iso -File "$env:SystemRoot\System32\robocopy.exe" -Arguments "`"${letter}:\.`" `"$work`" /E /A-:R /R:1 /W:1 /NFL /NDL /NJH /NJS /NP" -Start (Get-ZtCopyStart -Iso $drive) -Total $size -From 15 -Span 40
        if ($code -ge 8) { throw (Get-ZtText 'iso.copyFailed' $code) }
        if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'iso.cancelled') }

        Add-ZtToMedia -Path $work -Setup $Setup -ActionIds $ActionIds -DriverFolder $folder
        Write-Zt (Get-ZtText 'iso.build') -Percent 60
        $drive = [IO.Path]::GetPathRoot([IO.Path]::GetFullPath($Output))
        $built = $false
        try {
            $code = Invoke-ZtCopy -Iso -File $tool -Arguments (Get-ZtIsoArguments -Folder $work -Output $Output -Architecture $media.Architecture) -Start (Get-ZtCopyStart -Iso $drive) -Total $size -From 60 -Span 38
            if ($code -ne 0) { throw (Get-ZtText 'iso.toolError' $code) }
            $built = $true
        }
        finally { if (-not $built) { Remove-Item -LiteralPath $Output -Force -ErrorAction SilentlyContinue } }
        Write-Zt (Get-ZtText 'iso.done' $Output) -Level ok -Percent 100
    }
    finally {
        if ($mounted) { $null = Dismount-DiskImage -ImagePath $Source -ErrorAction SilentlyContinue }
        if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
