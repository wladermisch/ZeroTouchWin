# Tests ohne Zusatzmodule. Unter Windows wird die echte Registry benutzt (nur ein eigener
# Testschlüssel in HKCU), auf anderen Systemen eine Nachbildung im Speicher.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$onWindows = $env:OS -eq 'Windows_NT'
$script:passed = 0
$script:failures = @()

function Test-That {
    param([string]$Name, [scriptblock]$Body)
    try { & $Body; $script:passed++; Write-Host "  ok    $Name" }
    catch { $script:failures += $Name; Write-Host "  FEHLT $Name`n        $($_.Exception.Message)" -ForegroundColor Red }
}
function Assert { param($Condition, [string]$Text = 'Bedingung nicht erfüllt') if (-not $Condition) { throw $Text } }
function Assert-Throws { param([scriptblock]$Body, [string]$Text) $threw = $false; try { $null = & $Body } catch { $threw = $true }; Assert $threw $Text }

foreach ($file in 'Core', 'Language', 'Steps', 'Engine', 'Commands', 'Media', 'Drivers', 'Stick', 'FirstLogon', 'Theme', 'Gui', 'Settings', 'IsoCheck', 'Download', 'DriverWindow', 'Wizard', 'Welcome', 'Update', 'Cleanup') { . (Join-Path $root "src/$file.ps1") }
$data = Join-Path ([IO.Path]::GetTempPath()) "ZeroTouchWinTest_$([guid]::NewGuid().ToString('N'))"
$script:sync = @{ Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'; Cancel = $false }
Initialize-Zt -Root $root -DataDir $data -Sync $script:sync -Language 'de'

# --- Nachbildungen ---
if (-not $onWindows) {
    $script:reg = @{}
    function Test-ZtRegKey { param($Path) return $script:reg.ContainsKey($Path) }
    function Get-ZtRegValue {
        param($Path, $Name)
        if ($script:reg.ContainsKey($Path) -and $script:reg[$Path].ContainsKey($Name)) {
            $v = $script:reg[$Path][$Name]
            return [pscustomobject]@{ Exists = $true; Kind = $v.Kind; Value = $v.Value }
        }
        return [pscustomobject]@{ Exists = $false; Kind = $null; Value = $null }
    }
    function Set-ZtRegValue {
        param($Path, $Name, $Kind, $Value)
        $p = $Path
        while (($p -split '\\').Count -gt 1) {
            if (-not $script:reg.ContainsKey($p)) { $script:reg[$p] = @{} }
            $p = $p.Substring(0, $p.LastIndexOf('\'))
        }
        $script:reg[$Path][$Name] = @{ Kind = $Kind; Value = (ConvertTo-ZtRegData -Kind $Kind -Value $Value) }
    }
    function Remove-ZtRegValue { param($Path, $Name) if ($script:reg.ContainsKey($Path)) { $script:reg[$Path].Remove($Name) } }
    function Remove-ZtRegKeyIfEmpty {
        param($Path)
        $children = @($script:reg.Keys | Where-Object { $_.StartsWith("$Path\") })
        if ($script:reg.ContainsKey($Path) -and $script:reg[$Path].Count -eq 0 -and $children.Count -eq 0) { $script:reg.Remove($Path) }
    }
}
$script:installed = @(); $script:provisioned = @(); $script:service = @{ StartType = 'Automatic' }
$script:task = @{ State = 'Ready' }; $script:stuck = $false
function Get-AppxPackage { param([switch]$AllUsers, $ErrorAction) $script:installed }
function Get-AppxProvisionedPackage { param([switch]$Online, $ErrorAction) $script:provisioned }
function Remove-AppxPackage { param($Package, [switch]$AllUsers, $ErrorAction) if ($script:stuck) { throw 'gesperrt' }; $script:installed = @($script:installed | Where-Object { $_.PackageFullName -ne $Package }) }
function Remove-AppxProvisionedPackage { param([switch]$Online, [switch]$AllUsers, $PackageName, $ErrorAction) $script:provisioned = @($script:provisioned | Where-Object { $_.PackageName -ne $PackageName }) }
function Get-Service { param($Name, $ErrorAction) [pscustomobject]$script:service }
function Set-Service { param($Name, $StartupType, $ErrorAction) $script:service.StartType = $StartupType }
function Stop-Service { param($Name, [switch]$Force, $ErrorAction, $WarningAction) }
function Get-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) [pscustomobject]$script:task }
function Disable-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) $script:task.State = 'Disabled' }
function Enable-ScheduledTask { param($TaskPath, $TaskName, $ErrorAction) $script:task.State = 'Ready' }

$catalog = @(Get-ZtActions)
$testActions = $null
$script:runCounter = 0
function Use-Actions { param($Actions) $script:testActions = $Actions; $script:runCounter++; $script:ZtRunId = '9999-{0:D4}' -f $script:runCounter }
function Get-ZtActions { if ($script:testActions) { return @($script:testActions) } return $catalog }
function New-Action { param($Id, $Steps) [pscustomobject]@{ id = $Id; category = 'T'; title = $Id; description = ''; steps = @($Steps) } }
$key = "HKCU\Software\ZeroTouchWinTest_$PID"

Write-Host 'Dateien'
Test-That 'Alle Skripte sind fehlerfrei lesbar und haben ein BOM (nötig für Umlaute in PowerShell 5.1)' {
    foreach ($f in Get-ChildItem $root -Recurse -Filter *.ps1) {
        $errors = $null; $tokens = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        Assert ($errors.Count -eq 0) "$($f.Name): $($errors -join '; ')"
        $modern = @($tokens | Where-Object { [string]$_.Kind -in 'QuestionQuestion', 'QuestionQuestionEquals', 'QuestionMark', 'AndAnd', 'OrOr', 'QuestionDot' })
        Assert ($modern.Count -eq 0) "$($f.Name): Syntax, die PowerShell 5.1 nicht kennt"
        # PowerShell behandelt typografische Anführungszeichen wie ", sie beenden also einen "..."-Text.
        $cut = @($tokens | Where-Object { [string]$_.Kind -eq 'StringExpandable' -and $_.Text -match '^[\u201C-\u201E]|[\u201C-\u201E]$' })
        Assert ($cut.Count -eq 0) "$($f.Name): typografisches Anführungszeichen beendet Text: $($cut.Text)"
        $b = [IO.File]::ReadAllBytes($f.FullName)
        # Der Startbefehl geht als Text direkt in iex, dort würde ein BOM stören.
        if ($f.Name -eq 'start.ps1') { Assert (@($b | Where-Object { $_ -gt 126 }).Count -eq 0) 'start.ps1: nur ASCII'; continue }
        Assert ($b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) "$($f.Name): BOM fehlt"
    }
}
Test-That 'Start.bat startet das Programm, keine Datei des Pakets ist leer' {
    $bat = Get-Content (Join-Path $root 'Start.bat') -Raw
    Assert ($bat -match '-STA .*-File "%~dp0ZeroTouchWin\.ps1"' -and $bat -match 'if not exist "%~dp0src\\Core\.ps1"') 'Start.bat'
    foreach ($item in 'ZeroTouchWin.ps1', 'Start.bat', 'src', 'config', 'lang', 'ui', 'README.md', 'LICENSE') {
        foreach ($f in Get-ChildItem (Join-Path $root $item) -Recurse -File) { Assert ($f.Length -gt 50) "$($f.Name) ist leer" }
    }
}
Test-That 'Startbefehl: startet nur mit passender Prüfsumme und räumt auf' {
    $text = [IO.File]::ReadAllText((Join-Path $root 'docs/start.ps1'))
    $oldLocal = $env:LOCALAPPDATA; $oldModules = $env:PSModulePath
    $env:LOCALAPPDATA = Join-Path $data 'startbefehl'
    $source = Join-Path $data 'startpaket/ZeroTouchWin'
    $null = New-Item -ItemType Directory -Force (Join-Path $source 'src'), $env:LOCALAPPDATA
    'bat' | Set-Content (Join-Path $source 'Start.bat'); 'core' | Set-Content (Join-Path $source 'src/Core.ps1')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $script:startZip = Join-Path $data 'startpaket.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $data 'startpaket'), $script:startZip)
    function Invoke-RestMethod { [pscustomobject]@{ assets = @([pscustomobject]@{ name = 'ZeroTouchWin-9.9.9.zip'; digest = $script:startDigest; browser_download_url = 'x' }) } }
    function Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec) $script:startTemp = $OutFile; Copy-Item $script:startZip $OutFile }
    function Start-Process { param($FilePath, $WindowStyle) $script:startFile = $FilePath }
    function Write-Host { param($Object, $ForegroundColor) $script:startText += "$Object`n" }
    try {
        $good = 'sha256:' + (Get-FileHash $script:startZip -Algorithm SHA256).Hash.ToLowerInvariant()
        foreach ($bad in "sha256:$('0' * 64)", '', $null) {
            $script:startDigest = $bad; $script:startFile = ''; $script:startTemp = ''; $script:startText = ''
            Invoke-Expression $text
            Assert (-not $script:startFile -and $script:startText -match 'SHA256' -and -not (Test-Path (Join-Path $env:LOCALAPPDATA 'ZeroTouchWin'))) "Falsche Prüfsumme '$bad'"
            Assert (-not $script:startTemp -or -not (Test-Path $script:startTemp)) 'Datei blieb liegen'
        }
        # Zweimal, weil der Ordner beim nächsten Aufruf schon da ist.
        foreach ($round in 1, 2) {
            $script:startDigest = $good; $script:startFile = ''; $script:startText = ''
            Invoke-Expression $text
            Assert ($script:startFile -match 'Start\.bat$' -and (Test-Path (Join-Path (Split-Path $script:startFile.Replace('\', '/')) 'src/Core.ps1'))) $script:startText
            Assert (-not (Test-Path $script:startTemp)) 'Datei blieb liegen'
        }
        Assert ($env:PSModulePath -eq $oldModules) 'Modulpfad verändert'
    }
    finally { $env:LOCALAPPDATA = $oldLocal; $env:PSModulePath = $oldModules }
}
Test-That 'Aufräumen: nur eigene Reste, Protokolle und Einstellungen bleiben' {
    $base = Join-Path $data "auf'räumen/ZeroTouchWin"
    $own = Join-Path $base 'App/ZeroTouchWin-1.0.0-neu'
    $null = New-Item -ItemType Directory -Force (Join-Path $own 'ZeroTouchWin/src'), (Join-Path $base 'App/alt'), (Join-Path $base 'App/frisch'), (Join-Path $base 'webview2/profil'), (Join-Path $base 'treiber_1'), (Join-Path $base 'iso_1')
    (Get-Item (Join-Path $base 'App/alt')).CreationTime = (Get-Date).AddHours(-3)
    $keep = 'log_1.txt', 'report_1.html', 'backup_1.json', 'profile.json', 'assistent.json', 'iso-hashes.json', 'design.txt'
    foreach ($name in $keep + 'oscdimg.exe') { 'x' | Set-Content (Join-Path $base $name) }
    Assert ((Get-ZtOwnFolder (Join-Path $own 'ZeroTouchWin')) -eq $own) 'Startbefehl'
    $oldPrograms = $env:ProgramFiles
    try {
        $env:ProgramFiles = Join-Path $data 'Programme'
        $installed = Join-Path $env:ProgramFiles 'ZeroTouchWin'
        foreach ($foreign in 'C:\Users\x\Downloads\ZeroTouchWin', 'D:\App\ZeroTouchWin', $root) { Assert (-not (Get-ZtOwnFolder $foreign $true)) $foreign }
        Assert (-not (Get-ZtOwnFolder $installed $false)) 'Einrichtung läuft noch'
        Assert ((Get-ZtOwnFolder $installed $true) -eq $installed) 'Einrichtung fertig'
    }
    finally { $env:ProgramFiles = $oldPrograms }
    $names = @(Get-ZtLeftovers $base | ForEach-Object { Split-Path $_ -Leaf } | Sort-Object)
    if ($env:OS -eq 'Windows_NT') {
        Assert (($names -join ',') -eq 'alt,iso_1,oscdimg.exe,treiber_1,webview2') ($names -join ',')
        # Der echte Helfer: Er wartet auf das Ende eines Prozesses und löscht erst dann.
        $wait = Start-Process powershell.exe -ArgumentList '-NoProfile -Command Start-Sleep 6' -WindowStyle Hidden -PassThru
        function Start-Process { param($FilePath, $WindowStyle, $WorkingDirectory, $ArgumentList) Microsoft.PowerShell.Management\Start-Process $FilePath -WindowStyle Hidden -WorkingDirectory $WorkingDirectory -ArgumentList $ArgumentList.Replace("-Id $PID ", "-Id $($wait.Id) ") }
        Start-ZtCleanup -Root (Join-Path $own 'ZeroTouchWin') -DataDir $base
        Start-Sleep 2; Assert (Test-Path $own) 'Zu früh gelöscht'
        foreach ($i in 1..30) { Start-Sleep 1; if (-not (Test-Path $own) -and -not (Test-Path (Join-Path $base 'webview2'))) { break } }
        Start-Sleep 2
        $rest = @(Get-ChildItem $base -Force | ForEach-Object { $_.Name } | Sort-Object)
        Assert (($rest -join ',') -eq ((@($keep) + 'App' | Sort-Object) -join ',')) ($rest -join ',')
        Assert ((@(Get-ChildItem (Join-Path $base 'App')).Name -join ',') -eq 'frisch') 'Ein frischer Ordner muss bleiben'
    }
}
Test-That 'Design: nur benannte Farben, beide Paletten vollständig und gut lesbar' {
    $names = @($script:ZtThemes.dark.Keys | Sort-Object)
    Assert (($names -join ',') -eq (@($script:ZtThemes.light.Keys | Sort-Object) -join ',')) 'Paletten verschieden'
    foreach ($f in Get-ChildItem (Join-Path $root 'ui')) {
        $text = Get-Content $f.FullName -Raw -Encoding UTF8
        Assert ($text -notmatch '"#[0-9A-Fa-f]{3,8}"') "$($f.Name): feste Farbe"
        foreach ($m in [regex]::Matches($text, 'DynamicResource (\w+)')) { Assert ($names -contains $m.Groups[1].Value) "$($f.Name): $($m.Groups[1].Value)" }
    }
    $lum = {
        param($hex)
        $c = 1, 3, 5 | ForEach-Object { $v = [Convert]::ToInt32($hex.Substring($_, 2), 16) / 255; if ($v -le 0.04045) { $v / 12.92 } else { [math]::Pow(($v + 0.055) / 1.055, 2.4) } }
        0.2126 * $c[0] + 0.7152 * $c[1] + 0.0722 * $c[2]
    }
    foreach ($theme in 'dark', 'light') {
        $p = $script:ZtThemes[$theme]
        $pairs = @(foreach ($t in 'Text', 'Muted', 'Error', 'Ok') { foreach ($b in 'Window', 'Panel') { , @($t, $b, 4.5) } }) + @(@('Text', 'Control', 4.5), @('Text', 'AccentSoft', 4.5), @('OnAccent', 'Accent', 4.5), @('Edge', 'Panel', 3), @('Edge', 'Control', 3))
        foreach ($pair in $pairs) {
            $a = & $lum $p[$pair[0]]; $b = & $lum $p[$pair[1]]
            $ratio = ([math]::Max($a, $b) + 0.05) / ([math]::Min($a, $b) + 0.05)
            Assert ($ratio -ge $pair[2]) "$theme $($pair[0]) auf $($pair[1]): $([math]::Round($ratio, 2))"
        }
    }
}
Test-That 'Design: dunkel ist Standard, die Wahl wird gemerkt' {
    Assert ((Get-ZtTheme) -eq 'dark')
    Save-ZtTheme 'light'; Assert ((Get-ZtTheme) -eq 'light')
    'kaputt' | Set-Content (Join-Path $data 'design.txt'); Assert ((Get-ZtTheme) -eq 'dark')
    Remove-Item (Join-Path $data 'design.txt')
}
Test-That 'Jedes in der Oberfläche benutzte Element steht im XAML' {
    $files = @{ 'MainWindow' = @('Gui', '(?:\$ui|:ZtUi)'); 'Wizard' = @('Wizard', '(?:\$wiz|:ZtWiz)'); 'Welcome' = @('Welcome', '(?:\$welcome|:ZtWelcome)'); 'Download' = @('Download', '(?:\$dl|:ZtDl)'); 'Drivers' = @('DriverWindow', '(?:\$drv|:ZtDrv)'); 'Message' = @('Theme', '(?:\$msg|:ZtMsg)'); 'Commands' = @('Commands', '(?:\$cmd|:ZtCmd)') }
    foreach ($window in $files.Keys) {
        [xml]$xaml = (Get-Content (Join-Path $root "ui/$window.xaml") -Raw -Encoding UTF8).Replace('<!--STYLES-->', (Get-Content (Join-Path $root 'ui/Styles.xml') -Raw -Encoding UTF8))
        $names = @($xaml.SelectNodes('//*[@Name]') | ForEach-Object { $_.GetAttribute('Name') })
        $code = Get-Content (Join-Path $root "src/$($files[$window][0]).ps1") -Raw -Encoding UTF8
        foreach ($m in [regex]::Matches($code, "$($files[$window][1])\.(\w+)")) {
            $n = $m.Groups[1].Value
            Assert ($n -in 'Window', 'Checks' -or $names -contains $n) "Fehlt in $window.xaml: $n"
        }
    }
}

Write-Host 'Sprachen'
$english = Read-ZtLanguageFile (Join-Path $root 'lang/en.json')
$german = Read-ZtLanguageFile (Join-Path $root 'lang/de.json')
function Get-Placeholders { param($Text) (@([regex]::Matches($Text, '\{(\d+)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique) -join ',') }
Test-That 'Jeder benutzte Text steht im Englischen, keiner ist überflüssig' {
    $used = @{ 'language.name' = 1 }
    foreach ($f in @(Get-Item (Join-Path $root 'ZeroTouchWin.ps1')) + @(Get-ChildItem (Join-Path $root 'src')) + @(Get-ChildItem (Join-Path $root 'ui') -Filter *.xaml)) {
        $text = Get-Content $f.FullName -Raw -Encoding UTF8
        foreach ($m in [regex]::Matches($text, "(?:Get-ZtText|& \`$text) '([\w.-]+)'|=`"@([\w.-]+)`"|'(tip\.undo\w+)'")) { $used[$m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value] = 1 }
    }
    foreach ($i in 1..6) { $used["wizard.title$i"] = 1 }
    foreach ($p in Get-ZtPresets) { $used["preset.$($p.id).title"] = 1; $used["preset.$($p.id).text"] = 1 }
    foreach ($a in (Read-ZtJson (Join-Path $root 'config/actions.json')).actions) {
        $used["category.$($a.category)"] = 1; $used["action.$($a.id).text"] = 1
        if (-not $a.name) { $used["action.$($a.id).title"] = 1; $used["action.$($a.id).tip"] = 1 }
    }
    $missing = @($used.Keys | Where-Object { -not $english[$_] })
    Assert ($missing.Count -eq 0) "Fehlt in en.json: $($missing -join ', ')"
    $extra = @($english.Keys | Where-Object { -not $used[$_] })
    Assert ($extra.Count -eq 0) "Unbenutzt in en.json: $($extra -join ', ')"
}
Test-That 'Übersetzungen: gültig, mit Namen, nur bekannte Schlüssel, gleiche Platzhalter' {
    foreach ($f in Get-ChildItem (Join-Path $root 'lang')) {
        Assert ($f.Name -match '^[a-z]{2,3}(-[A-Za-z0-9]+)*\.json$') "$($f.Name): Name wie fr.json oder pt-BR.json"
        $texts = Read-ZtLanguageFile $f.FullName
        Assert $texts['language.name'] "$($f.Name): language.name fehlt"
        foreach ($k in $texts.Keys) {
            Assert $english.ContainsKey($k) "$($f.Name): unbekannter Schlüssel $k"
            Assert ((Get-Placeholders $texts[$k]) -eq (Get-Placeholders $english[$k])) "$($f.Name): Platzhalter in $k"
        }
        # Unvollständig ist erlaubt, es erscheint dann der englische Text.
        $open = @($english.Keys | Where-Object { -not $texts[$_] }).Count
        if ($open) { Write-Host "        $($f.Name): $open Texte noch nicht übersetzt" }
    }
    Assert (@($english.Keys | Where-Object { -not $german[$_] }).Count -eq 0) 'Deutsch ist unvollständig'
}
Test-That 'Im Programmcode stehen keine festen deutschen Texte' {
    foreach ($f in @(Get-Item (Join-Path $root 'ZeroTouchWin.ps1')) + @(Get-ChildItem (Join-Path $root 'src'))) {
        $tokens = $null; $errors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        foreach ($t in $tokens | Where-Object { [string]$_.Kind -like 'String*' }) { Assert ($t.Text -notmatch '[äöüßÄÖÜ]') "$($f.Name):$($t.Extent.StartLineNumber) $($t.Text)" }
    }
    foreach ($f in Get-ChildItem (Join-Path $root 'ui') -Filter *.xaml) {
        foreach ($m in [regex]::Matches((Get-Content $f.FullName -Raw -Encoding UTF8), '\s(?:Text|Content|Title|ToolTip)="([^"]*)"')) { Assert ($m.Groups[1].Value -match '^(@|\{|ZeroTouchWin$)') "$($f.Name): $($m.Groups[1].Value)" }
    }
}
Test-That 'Windows-Sprache wird erkannt, Unbekanntes wird Englisch, Lücken füllt Englisch' {
    foreach ($case in @('de-DE', 'de'), @('de-CH', 'de'), @('en-GB', 'en'), @('xx-YY', 'en'), @('', 'en')) { Assert ((Find-ZtLanguage -Culture $case[0]) -eq $case[1]) $case[0] }
    $other = Join-Path $data 'sprachen'; $null = New-Item -ItemType Directory -Force "$other/lang"
    Copy-Item (Join-Path $root 'lang/en.json') "$other/lang"
    '{"language.name":"Test","common.cancel":"Halt","run.done":"kaputt {7}"}' | Set-Content "$other/lang/pt-BR.json"
    '{kein json' | Set-Content "$other/lang/fr.json"
    Assert ((@(Get-ZtLanguages $other | ForEach-Object { $_.Code }) -join ',') -eq 'en,pt-BR') 'Beschädigte Datei'
    Assert ((Find-ZtLanguage -Root $other -Culture 'pt-BR') -eq 'pt-BR' -and (Find-ZtLanguage -Root $other -Culture 'fr-FR') -eq 'en')
    try {
        Set-ZtLanguage -Code 'pt-BR' -Root $other
        Assert ((Get-ZtText 'common.cancel') -eq 'Halt' -and (Get-ZtText 'common.close') -eq 'Close') 'Rückfall'
        Assert ((Get-ZtText 'run.done' 1 2 3) -eq 'Finished: 1 changed, 2 failed, 3 already set.') 'Falscher Platzhalter'
        Save-ZtLanguage 'en'; Set-ZtLanguage; Assert ($script:ZtLanguage -eq 'en') 'Gemerkte Wahl'
        Save-ZtLanguage 'weg'; Set-ZtLanguage; Assert ($script:ZtLanguage -eq (Find-ZtLanguage)) 'Gemerkte Sprache gibt es nicht mehr'
    }
    finally { Remove-Item (Join-Path $data 'language.txt') -ErrorAction SilentlyContinue; Set-ZtLanguage 'de' }
    foreach ($case in @('de-AT', 'de-AT'), @('de-BE', 'de-DE'), @('en-JM', 'en-US'), @('fr-FR', 'fr-FR'), @('sw-KE', 'en-US')) { Assert ((Get-ZtDefaultRegion $case[0]) -eq $case[1]) $case[0] }
}

Write-Host 'Konfiguration'
Test-That 'IDs sind eindeutig, alle Schritte sind vollständig' {
    Assert ((@($catalog.id) | Select-Object -Unique).Count -eq $catalog.Count) 'Doppelte ID'
    foreach ($a in $catalog) {
        Assert ($a.title -and $a.category -and $a.description -and $a.tip -and @($a.steps).Count) $a.id
        foreach ($s in $a.steps) {
            switch ($s.type) {
                'registry' { $null = Split-ZtRegPath $s.path; $null = ConvertTo-ZtRegData $s.kind $s.value; Assert ($null -ne $s.name) $a.id }
                'service' { Assert ($s.name -and $s.startup) $a.id }
                'task' { Assert ($s.name -and $s.path.EndsWith('\')) $a.id }
                'appx' { Assert $s.name $a.id }
                'winget' { Assert ($s.id -match '^[A-Za-z0-9.+_-]+$') $a.id }
                'vendor' { Assert ($script:ZtVendors[[string]$s.vendor] -and (Get-ZtStepText $s)) $a.id }
                { $_ -in 'onedrive', 'hibernate', 'temp', 'wallpaper', 'flowlauncher', 'office' } { Assert (Get-ZtStepText $s) $a.id }
                default { throw "Unbekannte Schrittart in $($a.id)" }
            }
        }
    }
}
Test-That 'Profile bauen aufeinander auf' {
    $sets = @{}; foreach ($p in Get-ZtPresets) { $sets[$p.id] = @($p.actions) }
    foreach ($id in $sets.minimal) { Assert ($sets.empfohlen -contains $id) $id }
    foreach ($id in $sets.empfohlen) { Assert ($sets.gruendlich -contains $id) $id }
    foreach ($id in 'driver-nvidia', 'driver-amd') { Assert ($sets.minimal -contains $id) $id }
}
Test-That 'Profile verweisen nur auf vorhandene Aktionen' {
    foreach ($p in Get-ZtPresets) { foreach ($id in $p.actions) { Assert ($catalog.id -contains $id) "$($p.id): $id" } }
}
Test-That 'Keine Aktion schaltet Defender oder Windows Update ab oder entfernt geschützte Apps wie Edge' {
    foreach ($s in $catalog.steps) {
        if ($s.type -eq 'registry') { Assert ($s.path -notmatch 'Defender|WindowsUpdate') $s.path }
        if ($s.type -eq 'service') { Assert ($s.name -notin 'WinDefend', 'wuauserv', 'UsoSvc', 'BITS', 'SecurityHealthService', 'mpssvc') $s.name }
        if ($s.type -eq 'appx') { foreach ($p in $script:ZtProtectedApps) { Assert (-not (Test-ZtAppxName $p $s.name)) $s.name } }
    }
}

Write-Host 'Schritte'
Test-That 'App-Namen treffen nur ganze Namen' {
    Assert (Test-ZtAppxName 'Microsoft.BingNews' 'Microsoft.BingNews')
    Assert (Test-ZtAppxName '7EE7776C.LinkedInforWindows' 'LinkedInforWindows')
    Assert (-not (Test-ZtAppxName 'Microsoft.BingNewsExtra' 'Microsoft.BingNews'))
    Assert (-not (Test-ZtAppxName 'MicrosoftXBingNews' 'Microsoft.BingNews'))
}
Test-That 'Apps werden installiert und bereitgestellt entfernt, andere bleiben' {
    $script:installed = @([pscustomobject]@{ Name = 'A.Junk'; PackageFullName = 'A.Junk_1' }, [pscustomobject]@{ Name = 'A.Gut'; PackageFullName = 'A.Gut_1' })
    $script:provisioned = @([pscustomobject]@{ DisplayName = 'A.Junk'; PackageName = 'A.Junk_1' })
    Use-Actions (New-Action 'app' ([pscustomobject]@{ type = 'appx'; name = 'A.Junk' }))
    $r = Invoke-ZtRun -ActionIds 'app' -NoRestorePoint
    Assert ($r.Changed -eq 1 -and $script:installed.Count -eq 1 -and $script:installed[0].Name -eq 'A.Gut' -and $script:provisioned.Count -eq 0)
    $r = Invoke-ZtRun -ActionIds 'app' -NoRestorePoint
    Assert ($r.Changed -eq 0 -and $r.Failed -eq 0) 'Zweiter Lauf muss ohne Wirkung sein'
}
Test-That 'Nicht entfernbare App zählt als Fehler und stoppt den Rest nicht' {
    $script:stuck = $true
    $script:installed = @([pscustomobject]@{ Name = 'A.Junk'; PackageFullName = 'A.Junk_1' })
    Use-Actions @((New-Action 'a' ([pscustomobject]@{ type = 'appx'; name = 'A.Junk' })), (New-Action 'b' ([pscustomobject]@{ type = 'task'; path = '\x\'; name = 't' })))
    $script:task.State = 'Ready'
    $r = Invoke-ZtRun -ActionIds 'a', 'b' -NoRestorePoint
    $script:stuck = $false
    Assert ($r.Failed -eq 1 -and $r.Changed -eq 1)
}
Test-That 'Geschützte Apps werden verweigert' {
    $threw = $false
    try { Invoke-ZtAppxStep ([pscustomobject]@{ name = 'Microsoft.WindowsStore' }) } catch { $threw = $true }
    Assert $threw
}
Test-That 'winget-Codes werden richtig gedeutet' {
    function Invoke-ZtWinget { param($Id) $script:code }
    $step = [pscustomobject]@{ id = 'X.Y' }
    foreach ($case in @(0, 'ok'), @(-1978334967, 'ok'), @(-1978335189, 'unchanged'), @(-1978335135, 'unchanged')) {
        $script:code = $case[0]; Assert ((Invoke-ZtWingetStep $step) -eq $case[1]) $case[0]
    }
    $script:code = -1978334960; $message = ''
    try { Invoke-ZtWingetStep $step } catch { $message = $_.Exception.Message }
    Assert ($message -match '0x8A150110') $message
}

Write-Host 'Lauf und Rückgängig'
$steps = @(
    [pscustomobject]@{ type = 'registry'; path = "$key\Alt"; name = 'Zahl'; kind = 'DWord'; value = 0 }
    [pscustomobject]@{ type = 'registry'; path = "$key\Neu\Tief"; name = ''; kind = 'String'; value = '' }
    [pscustomobject]@{ type = 'registry'; path = "$key\Alt"; name = 'Pfad'; kind = 'String'; value = 'x' }
    [pscustomobject]@{ type = 'service'; name = 'Dienst'; startup = 'Disabled' }
    [pscustomobject]@{ type = 'task'; path = '\x\'; name = 't' }
)
function Reset-State {
    Set-ZtRegValue "$key\Alt" 'Zahl' 'DWord' 7
    Set-ZtRegValue "$key\Alt" 'Pfad' 'ExpandString' '%SystemRoot%\a'
    $script:service.StartType = 'Automatic'; $script:task.State = 'Ready'
    Use-Actions (New-Action 'alles' $steps)
}
Test-That 'Vorschau verändert nichts' {
    Reset-State
    $null = Invoke-ZtRun -ActionIds 'alles' -DryRun
    Assert ((Get-ZtRegValue "$key\Alt" 'Zahl').Value -eq 7)
    Assert ($script:service.StartType -eq 'Automatic' -and $script:task.State -eq 'Ready')
    Assert (-not (Test-Path $script:ZtBackupPath)) 'Vorschau darf keine Sicherung anlegen'
}
Test-That 'Lauf ändert, Rückgängig stellt Wert, Typ und Schlüssel wieder her' {
    Reset-State
    $r = Invoke-ZtRun -ActionIds 'alles' -NoRestorePoint
    Assert ($r.Failed -eq 0 -and $r.Changed -eq 1) 'Lauf'
    Assert ((Get-ZtRegValue "$key\Alt" 'Zahl').Value -eq 0 -and (Test-ZtRegKey "$key\Neu\Tief"))
    Assert ($script:service.StartType -eq 'Disabled' -and $script:task.State -eq 'Disabled')
    Assert (Test-Path $r.Report) 'Bericht'
    $u = Invoke-ZtUndo
    Assert ($u.Failed -eq 0) 'Undo'
    Assert ((Get-ZtRegValue "$key\Alt" 'Zahl').Value -eq 7)
    $p = Get-ZtRegValue "$key\Alt" 'Pfad'
    Assert ($p.Kind -eq 'ExpandString' -and $p.Value -eq '%SystemRoot%\a') 'Typ'
    Assert (-not (Test-ZtRegKey "$key\Neu")) 'Neue Schlüssel müssen verschwinden'
    Assert ($script:service.StartType -eq 'Automatic' -and $script:task.State -eq 'Ready')
}
Test-That 'Rückgängig überschreibt keine späteren Änderungen des Nutzers' {
    Reset-State
    $null = Invoke-ZtRun -ActionIds 'alles' -NoRestorePoint
    Set-ZtRegValue "$key\Alt" 'Zahl' 'DWord' 42
    $null = Invoke-ZtUndo
    Assert ((Get-ZtRegValue "$key\Alt" 'Zahl').Value -eq 42)
}
Test-That 'Ohne Wiederherstellungspunkt bricht der Lauf vor der ersten Änderung ab' {
    function New-ZtRestorePoint { throw 'aus' }
    Reset-State; $threw = $false
    try { $null = Invoke-ZtRun -ActionIds 'alles' } catch { $threw = $true }
    Assert ($threw -and (Get-ZtRegValue "$key\Alt" 'Zahl').Value -eq 7)
}
Test-That 'Abbrechen stoppt vor der nächsten Aktion' {
    Reset-State; $script:sync.Cancel = $true
    $r = Invoke-ZtRun -ActionIds 'alles' -NoRestorePoint
    $script:sync.Cancel = $false
    Assert (@($r.Results).Count -eq 0 -and (Get-ZtRegValue "$key\Alt" 'Zahl').Value -eq 7)
}
Test-That 'Vorschau des ganzen Katalogs läuft durch' {
    Use-Actions $null
    $r = Invoke-ZtRun -ActionIds @($catalog.id) -DryRun
    Assert (@($r.Results).Count -eq $catalog.Count)
}

Test-That 'Der Hintergrundlauf der Oberfläche liefert Ereignisse und Ergebnis' {
    $box = New-Object psobject
    foreach ($m in 'Clear', 'ScrollToEnd', 'AppendText') { $box | Add-Member ScriptMethod $m { param($t) } }
    $script:ZtUi = @{ LogBox = $box }
    foreach ($n in 'Progress', 'ReportButton', 'RestartButton', 'CancelButton', 'StartButton', 'UndoButton', 'SidePanel', 'ActionList', 'LanguageBox') {
        $script:ZtUi[$n] = @{ Value = 0; Visibility = ''; IsEnabled = $true; Content = '' }
    }
    $script:ZtTimer = New-Object psobject
    foreach ($m in 'Start', 'Stop') { $script:ZtTimer | Add-Member ScriptMethod $m { } }
    Start-ZtWorker -Mode run -Ids 'app-bing', 'ui-dunkel' -DryRun $true -NoRestorePoint $true
    $end = (Get-Date).AddSeconds(30)
    while (-not $script:ZtJob.Done -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 50 }
    Assert $script:ZtJob.Done 'Zeitüberschreitung'
    Assert (-not $script:ZtJob.Error) $script:ZtJob.Error
    Receive-ZtEvents
    Assert ($script:ZtUi.Progress.Value -eq 100 -and $script:ZtUi.ReportButton.Visibility -eq 'Visible')
    Assert ($script:ZtUi.RestartButton.Visibility -eq 'Collapsed') 'Nach einer Vorschau ist kein Neustart nötig'
}

Test-That 'Zwei Läufe hintereinander behalten beide Berichte' {
    Use-Actions @([pscustomobject]@{ id = 'leer'; category = 'x'; title = 'Leer'; description = ''; steps = @() })
    $first = Invoke-ZtRun -ActionIds 'leer' -NoRestorePoint
    $second = Invoke-ZtRun -ActionIds 'leer' -NoRestorePoint
    Assert ($first.Report -ne $second.Report -and (Test-Path $first.Report) -and (Test-Path $second.Report)) 'Bericht überschrieben'
    Use-Actions $null
}

Write-Host 'Eigene Befehle'
function Get-Log { $item = $null; while ($script:sync.Events.TryDequeue([ref]$item)) { $item.Message } }
Test-That 'Laufen zuletzt im eigenen Prozess, Ausgabe und Fehlercode landen im Lauf' {
    $null = @(Get-Log)
    Use-Actions @(New-Action 'a' @(@{ type = 'registry'; path = $key; name = 'Cmd'; kind = 'DWord'; value = 1 }))
    $result = Invoke-ZtRun -ActionIds 'a' -Commands "Write-Host 'Grüße aus dem Befehl'`nif (`$true) {`n  'zweite Zeile'`n}" -NoRestorePoint
    $log = @(Get-Log)
    Assert ($result.Failed -eq 0) ($log -join '; ')
    Assert ($result.Results[-1].Id -eq 'commands' -and $result.Results[-1].Status -eq 'ok')
    Assert (@($log | Where-Object { $_ -match 'Grüße aus dem Befehl' }).Count -eq 1) ($log -join '; ')
    Assert (@($log | Where-Object { $_ -match 'zweite Zeile' }).Count -eq 1)
    foreach ($bad in 'exit 7', 'throw "kaputt"', 'if (') {
        $result = Invoke-ZtRun -ActionIds @() -Commands $bad -NoRestorePoint
        Assert ($result.Failed -eq 1) "Fehler nicht erkannt: $bad"
    }
    Assert (-not @(Get-ChildItem -LiteralPath $data -Filter 'commands_*.ps1').Count) 'Hilfsdatei blieb liegen'
}
Test-That 'Vorschau führt nichts aus, zu lange Befehle werden beendet' {
    Use-Actions @()
    $marker = Join-Path $data 'gelaufen.txt'
    $result = Invoke-ZtRun -ActionIds @() -Commands "Set-Content -LiteralPath '$marker' -Value 1" -DryRun
    Assert ($result.Results[0].Status -eq 'preview' -and -not (Test-Path -LiteralPath $marker))
    Assert-Throws { Invoke-ZtCommands 'Start-Sleep -Seconds 60' -TimeoutMinutes 0.05 } 'Kein Abbruch nach Zeitablauf'
}
Test-That 'Ausgabe geht nicht verloren, wenn ein gestartetes Programm sie offen hält' {
    $null = @(Get-Log)
    $self = (Get-Process -Id $PID).Path.Replace("'", "''")
    Invoke-ZtCommands "'davor'`n`$p = Start-Process -FilePath '$self' -ArgumentList '-NoProfile -Command Start-Sleep 8' -NoNewWindow -PassThru`n'danach'"
    $log = @(Get-Log) -join '; '
    Assert ($log -match 'davor' -and $log -match 'danach') $log
}
Test-That 'Leere Auswahl kommt als $null an und läuft trotzdem' {
    Use-Actions @()
    $result = Invoke-ZtRun -ActionIds $null -Commands "'x'" -NoRestorePoint
    Assert ($result.Failed -eq 0 -and $result.Results.Count -eq 1)
    Export-ZtSettings -Path (Join-Path $data 'leer.json') -ActionIds $null
    Assert (@((Read-ZtJson (Join-Path $data 'leer.json')).actions).Count -eq 0)
}
Test-That 'Schreibfehler fallen schon beim Eingeben auf' {
    Assert (-not (Test-ZtCommandSyntax "Get-Date`nif (`$true) { 'a' }"))
    Assert ((Test-ZtCommandSyntax "Get-Date`nif (") -match '2')
}

Write-Host 'Neue Schritte, Einstellungen, ISO-Prüfung'
Test-That 'OneDrive bleibt, solange ein Konto verbunden ist' {
    function Test-ZtOneDriveInUse { $true }
    Assert-Throws { Invoke-ZtOneDriveStep } 'Mit Konto entfernt'
    function Test-ZtOneDriveInUse { $false }
    function Test-ZtOneDriveInstalled { $false }
    Set-ZtRegValue -Path $key -Name 'x' -Kind DWord -Value 1
    function Get-ZtRegValue { param($Path, $Name) [pscustomobject]@{ Exists = $true; Kind = 'String'; Value = 'x' } }
    function Remove-ZtRegValue { param($Path, $Name) $script:removedRun = $Name }
    Assert ((Invoke-ZtOneDriveStep) -eq 'ok' -and $script:removedRun -eq 'OneDriveSetup') 'Geplante Einrichtung nicht gestoppt'
}
Test-That 'Ruhezustand: aus und zurück, Geräte mit Akku und VMs bleiben unverändert' {
    $script:hib = 1; $script:akku = $false; $script:hibExists = $true
    function Test-ZtBattery { $script:akku }
    function Set-ZtHibernate { param([bool]$On) $script:hib = [int]$On }
    function Get-ZtRegValue { param($Path, $Name) [pscustomobject]@{ Exists = $script:hibExists; Kind = 'DWord'; Value = $script:hib } }
    Use-Actions @(New-Action 'h' @([pscustomobject]@{ type = 'hibernate' }))
    $null = Invoke-ZtRun -ActionIds 'h' -NoRestorePoint
    Assert ($script:hib -eq 0) 'nicht abgeschaltet'
    $null = Invoke-ZtUndo
    Assert ($script:hib -eq 1) 'nicht zurückgesetzt'
    $script:akku = $true
    Assert ((Invoke-ZtHibernateStep) -eq 'unchanged' -and $script:hib -eq 1) 'Akku'
    $script:akku = $false; $script:hibExists = $false
    Assert ((Invoke-ZtHibernateStep) -eq 'unchanged') 'VM'
    Use-Actions $null
}
Test-That 'Temp: löscht nur Altes und folgt keinen Verknüpfungen' {
    $temp = Join-Path $data 'temp'; $outside = Join-Path $data 'wichtig'
    foreach ($d in "$temp/alt", "$temp/gemischt", $outside) { $null = New-Item -ItemType Directory -Force $d }
    foreach ($f in "$temp/alt/a.txt", "$temp/alt.txt", "$temp/neu.txt", "$temp/gemischt/neu.txt", "$outside/bleibt.txt") { 'x' | Set-Content $f }
    $linkType = if ($onWindows) { 'Junction' } else { 'SymbolicLink' }
    $null = New-Item -ItemType $linkType -Path "$temp/alt/link" -Target $outside
    $null = New-Item -ItemType $linkType -Path "$temp/link" -Target $outside
    $old = (Get-Date).AddDays(-3)
    foreach ($f in "$outside/bleibt.txt", "$temp/alt/a.txt", "$temp/alt.txt") { (Get-Item $f).LastWriteTime = $old }
    foreach ($d in $outside, "$temp/alt", "$temp/gemischt") { [IO.Directory]::SetLastWriteTime($d, $old) }
    function Get-ZtTempFolders { $temp }
    $null = Invoke-ZtTempStep
    Assert (Test-Path "$outside/bleibt.txt") 'Datei außerhalb von Temp gelöscht!'
    Assert (-not (Test-Path "$temp/alt.txt")) 'Alte Datei noch da'
    Assert (-not (Test-Path "$temp/alt")) 'Alter Ordner noch da'
    Assert ((Test-Path "$temp/neu.txt") -and (Test-Path "$temp/gemischt/neu.txt") -and (Test-Path "$temp/link")) 'Zu viel gelöscht'
}
Test-That 'Flow Launcher sucht über Everything, vorhandene Einstellungen bleiben' {
    $old = $env:APPDATA; $env:APPDATA = Join-Path $data 'appdata'
    try {
        $file = Join-Path $env:APPDATA 'FlowLauncher\Settings\Plugins\Flow.Launcher.Plugin.Explorer\Settings.json'
        if (-not $onWindows) { $file = $file.Replace('\', '/') }
        Assert ((Invoke-ZtFlowLauncherStep) -eq 'ok')
        $s = Read-ZtJson $file
        Assert ($s.IndexSearchEngine -eq 1 -and $s.PathEnumerationEngine -eq 1)
        '{"eigen":1}' | Set-Content $file
        Assert ((Invoke-ZtFlowLauncherStep) -eq 'unchanged' -and (Read-ZtJson $file).eigen -eq 1) 'Überschrieben'
    }
    finally { $env:APPDATA = $old }
}
Test-That 'Einstellungen speichern und laden, fremde Dateien ablehnen' {
    $file = Join-Path $data 'einstellungen.json'
    $s = [pscustomobject]@{ AskUser = $true; User = 'Geheim'; Computer = 'PC-Geheim'; Edition = 'pro'; Region = 'de-DE' }
    Export-ZtSettings -Path $file -ActionIds 'prog-vlc', 'ui-dunkel' -Setup $s
    Assert ((Get-Content $file -Raw) -notmatch 'Geheim') 'Namen gehören nicht in die Datei'
    $r = Import-ZtSettings $file
    Assert ((@($r.Actions | Sort-Object) -join ',') -eq 'prog-vlc,ui-dunkel' -and $r.AskUser -eq $true -and $r.Edition -eq 'pro' -and $r.Region -eq 'de-DE' -and $r.Unknown.Count -eq 0)
    Export-ZtSettings -Path $file -ActionIds @()
    Assert (@((Import-ZtSettings $file).Actions).Count -eq 0) 'leer'
    '{"format":"ZeroTouchWin-Einstellungen","version":1,"actions":["ui-dunkel","boese"],"setup":{"edition":"x","region":"y"}}' | Set-Content $file
    $r = Import-ZtSettings $file
    Assert ((@($r.Actions) -join ',') -eq 'ui-dunkel' -and (@($r.Unknown) -join ',') -eq 'boese' -and -not $r.Edition -and -not $r.Region)
    foreach ($bad in '{"actions":[]}', 'kein json', '[]') { $bad | Set-Content $file; Assert-Throws { Import-ZtSettings $file } $bad }
}
Test-That 'Treiberauswahl wird gemerkt, Unbekanntes und fehlende Ordner fallen weg, neue Gruppen kommen dazu' {
    $file = Join-Path $data 'treiberwahl.json'
    Export-ZtSettings -Path $file -ActionIds @() -Drivers @{ Hardware = @('realtek-lan'); Ids = @('PCI\VEN_1234&DEV_ABCD'); Folders = @('C:\geheim'); ThisPc = $true }
    Assert ((Get-Content $file -Raw) -notmatch 'geheim') 'Eigene Ordner gehören nicht in die Datei'
    $r = (Import-ZtSettings $file).Drivers
    Assert (($r.Hardware -join ',') -eq 'realtek-lan' -and ($r.Ids -join ',') -eq 'PCI\VEN_1234&DEV_ABCD' -and -not $r.ThisPc) 'Datei'
    Remove-Item $file
    $all = @(Get-ZtHardware | ForEach-Object { $_.id })
    $r = ConvertTo-ZtDriverChoice ([pscustomobject]@{ hardware = 'realtek-lan', 'boese'; ids = @('quatsch'); folders = @($data, (Join-Path $data 'weg')); thisPc = $true; known = @($all | Where-Object { $_ -ne 'intel-vmd' }) })
    Assert ((@($r.Hardware | Sort-Object) -join ',') -eq 'intel-vmd,realtek-lan' -and $r.Ids.Count -eq 0 -and ($r.Folders -join ',') -eq $data -and $r.ThisPc) ($r.Hardware -join ',')
    Assert (@((ConvertTo-ZtDriverChoice $null).Hardware).Count -gt 5) 'Ohne gespeicherte Auswahl'
}
Test-That 'Profile: speichern, lesen, Unbekanntes fällt weg' {
    Save-ZtProfiles @([pscustomobject]@{ Name = 'Büro'; Use = $true; Actions = @('prog-vlc', 'boese') }, [pscustomobject]@{ Name = 'Spiele'; Use = $false; Actions = @('ui-dunkel') })
    $r = @(Get-ZtProfiles)
    Assert ($r.Count -eq 2 -and $r[0].Name -eq 'Büro' -and $r[0].Use -and -not $r[1].Use -and ($r[0].Actions -join ',') -eq 'prog-vlc') ($r | Out-String)
    Save-ZtProfiles @(); Assert (@(Get-ZtProfiles).Count -eq 0) 'Leere Liste'
    Remove-Item (Join-Path $data 'profile.json')
}
Test-That 'Neue Version: nur höhere Nummern zählen, abschaltbar' {
    foreach ($case in @('v9.0.0', '9.0.0'), @('v0.10.0', '0.10.0'), @('v0.9.0', ''), @('v0.8.9', ''), @('9.0.0', ''), @('v9.0.0; calc', ''), @('', '')) { Assert ((Get-ZtNewerVersion $case[0] '0.9.0') -eq $case[1]) $case[0] }
    Assert (Test-ZtUpdateWanted) 'Standard'
    Save-ZtUpdateWanted $false; Assert (-not (Test-ZtUpdateWanted)) 'Aus'
    Save-ZtUpdateWanted $true; Assert (Test-ZtUpdateWanted) 'An'
    Remove-Item (Join-Path $data 'update.txt')
}
Test-That 'Prüfsummen: Liste vollständig, Berechnung stimmt, neue Werte werden gemerkt' {
    $known = @(Get-ZtKnownIsos)
    Assert ($known.Count -eq 76 -and (@($known.sha256) | Select-Object -Unique).Count -eq 76) $known.Count
    foreach ($k in $known) { Assert ($k.sha256 -cmatch '^[0-9A-F]{64}$' -and $k.language -and $k.release) $k.language }
    $file = Join-Path $data 'test.iso'
    $bytes = New-Object byte[] 9000001; (New-Object Random 1).NextBytes($bytes); [IO.File]::WriteAllBytes($file, $bytes)
    $job = Start-ZtIsoHash $file
    $end = (Get-Date).AddSeconds(30)
    while (-not $job.Done -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 20 }
    Stop-ZtIsoHash $job
    Assert ($job.Hash -eq (Get-FileHash $file).Hash -and $job.Percent -eq 100) "$($job.Hash) $($job.Error)"
    Assert (-not (Find-ZtKnownIso $job.Hash)) 'Unbekannte ISO als Original erkannt'
    Add-ZtKnownIsos @(ConvertFrom-ZtHashTable ('{"release":"27H2","rows":[["German 64-bit","' + $job.Hash.ToLower() + '"],["x","kurz"]]}'))
    $hit = Find-ZtKnownIso $job.Hash
    Assert ($hit.language -eq 'German' -and $hit.release -eq '27H2')
    Remove-Item (Join-Path $data 'iso-hashes.json')
}
Test-That 'Nur https-Adressen von Microsoft gelten als Microsoft' {
    foreach ($u in 'https://www.microsoft.com/x', 'https://software.download.prss.microsoft.com/a.iso', 'https://microsoft.com/') { Assert (Test-ZtMicrosoftUrl $u) $u }
    foreach ($u in 'http://www.microsoft.com/', 'https://microsoft.com.boese.de/', 'https://xmicrosoft.com/', 'https://microsoft.com@boese.de/', '') { Assert (-not (Test-ZtMicrosoftUrl $u)) $u }
}

Write-Host 'Installationsmedium'
$setup = [pscustomobject]@{ User = 'Max Müller'; Computer = 'PC-Max'; Edition = 'pro'; Region = 'de-DE' }
$media = Join-Path $data 'medium'
$script:imageVersion = '10.0.26100.1'
function Get-WindowsImage { param($ImagePath, $Index, $ErrorAction) [pscustomobject]@{ ImageName = 'Windows 11 Home'; Version = $script:imageVersion } }
function New-TestMedia {
    if (Test-Path $media) { Remove-Item $media -Recurse -Force }
    foreach ($f in 'sources/boot.wim', 'sources/install.esd', 'efi/boot/bootx64.efi', 'setup.exe') {
        $null = New-Item -ItemType File -Force -Path (Join-Path $media $f)
    }
    [IO.File]::WriteAllText((Join-Path $media 'sources/lang.ini'), "[Available UI Languages]`r`nde-DE = 3`r`n`r`n[Fallback Languages]`r`nde-DE = en-us`r`n")
}

Test-That 'Medium wird erkannt: Architektur, Sprache, Windows 11' {
    New-TestMedia
    $info = Get-ZtMediaInfo $media
    Assert ($info.Architecture -eq 'amd64' -and $info.Language -eq 'de-DE') "$($info.Architecture) $($info.Language)"
    $script:imageVersion = '10.0.19045.1'
    Assert-Throws { Get-ZtMediaInfo $media } 'Windows 10 muss abgelehnt werden'
    $script:imageVersion = '10.0.26100.1'
    Remove-Item (Join-Path $media 'sources/boot.wim')
    Assert-Throws { Get-ZtMediaInfo $media } 'Leerer Stick muss abgelehnt werden'
}
Test-That 'Antwortdatei: gültiges XML, fragt nach der Partition, enthält kein Passwort' {
    New-TestMedia
    foreach ($edition in $script:ZtEditions.Keys) {
        foreach ($region in $script:ZtRegions.Keys) {
            $s = [pscustomobject]@{ User = "Max's PC"; Computer = ''; Edition = $edition; Region = $region }
            [xml]$x = New-ZtAnswerFile -Setup $s -Media (Get-ZtMediaInfo $media)
            Assert ($x.GetElementsByTagName('DiskConfiguration').Count -eq 0) 'Festplatte darf nie automatisch gewählt werden'
            Assert ($x.GetElementsByTagName('InstallTo').Count -eq 0) 'Zielpartition darf nicht vorgegeben sein'
            Assert ($x.GetElementsByTagName('ProductKey').Count -eq [int]($edition -ne 'auto')) $edition
            Assert ($x.GetElementsByTagName('Username')[0].InnerText -eq "Max's PC") 'Name'
            foreach ($p in $x.GetElementsByTagName('Password')) { Assert ($p.Value -eq '') 'Passwort' }
            # Grenzen von Windows Setup
            foreach ($p in $x.GetElementsByTagName('Path')) { Assert ($p.InnerText.Length -le 259) "Path zu lang: $($p.InnerText.Length)" }
            foreach ($p in $x.GetElementsByTagName('CommandLine')) { Assert ($p.InnerText.Length -le 1024) 'CommandLine zu lang' }
        }
    }
}
Test-That 'Ungültige Namen werden abgelehnt' {
    foreach ($u in '', 'a/b', 'a"b', 'Administrator', ('x' * 21), 'punkt.', 'a%b') {
        $s = $setup.PSObject.Copy(); $s.User = $u; Assert-Throws { Assert-ZtSetup $s } "Benutzer: $u"
    }
    foreach ($c in '12345', '-x', 'x-', 'mit leer', ('x' * 16)) {
        $s = $setup.PSObject.Copy(); $s.Computer = $c; Assert-Throws { Assert-ZtSetup $s } "PC: $c"
    }
    Assert-ZtSetup $setup
}
Test-That 'Stick ergänzen, erneut beschreiben und wieder entfernen' {
    New-TestMedia
    $answer = Join-Path $media 'autounattend.xml'
    [IO.File]::WriteAllText($answer, '<fremd/>')
    [IO.File]::WriteAllText((Join-Path $media 'privat.txt'), 'bleibt')
    $null = Invoke-ZtMediaJob -Mode usb -Path $media -Setup $setup -ActionIds 'app-bing', 'prog-vlc'
    $null = Invoke-ZtMediaJob -Mode usb -Path $media -Setup $setup -ActionIds 'app-bing', 'prog-vlc'
    $plan = Read-ZtJson (Join-Path $media 'ZeroTouchWin/unattend.json')
    Assert (@($plan.actions).Count -eq 2 -and $plan.user -eq 'Max Müller')
    foreach ($f in 'ZeroTouchWin.ps1', 'src/FirstLogon.ps1', 'config/actions.json', 'lang/en.json') { Assert (Test-Path (Join-Path $media "ZeroTouchWin/$f")) $f }
    Assert (Test-ZtOwnAnswerFile $answer)
    $null = Invoke-ZtMediaJob -Mode clean -Path $media
    Assert ((Get-Content $answer -Raw) -match 'fremd') 'Fremde Antwortdatei muss zurückkommen'
    Assert (-not (Test-Path (Join-Path $media 'ZeroTouchWin')) -and (Test-Path (Join-Path $media 'privat.txt')))
}
Test-That 'Medium ohne jede Aktion bekommt trotzdem Plan und Antwortdatei' {
    New-TestMedia
    Add-ZtToMedia -Path $media -Setup $setup -ActionIds $null
    Assert (@((Read-ZtJson (Join-Path $media 'ZeroTouchWin/unattend.json')).actions).Count -eq 0 -and (Test-Path (Join-Path $media 'autounattend.xml')))
}
Test-That 'Eigene Befehle kommen auf das Medium, ohne Befehle verschwindet die Datei wieder' {
    New-TestMedia
    $file = Join-Path $media 'ZeroTouchWin/commands.ps1'
    $own = $setup | Select-Object *, @{ n = 'Commands'; e = { "'Grüße'" } }
    Add-ZtToMedia -Path $media -Setup $own -ActionIds 'app-bing'
    Assert (([IO.File]::ReadAllBytes($file)[0] -eq 0xEF) -and [IO.File]::ReadAllText($file) -eq "'Grüße'")
    Add-ZtToMedia -Path $media -Setup $setup -ActionIds 'app-bing'
    Assert (-not (Test-Path $file))
}
Test-That 'ISO-Aufruf ist für beide Architekturen richtig' {
    $a = Get-ZtIsoArguments -Folder 'C:\w d' -Output 'D:\o.iso' -Architecture 'amd64'
    Assert ($a.Contains('2#p0,e,b"C:\w d\boot\etfsboot.com"#pEF,e,b"C:\w d\efi\microsoft\boot\efisys.bin"')) $a
    $a = Get-ZtIsoArguments -Folder 'C:\w' -Output 'D:\o.iso' -Architecture 'arm64'
    Assert ($a.Contains('-bootdata:1#pEF') -and -not $a.Contains('etfsboot')) $a
}

$ProgressPreference = 'SilentlyContinue' # Mit Balken lädt Windows PowerShell um ein Vielfaches langsamer.
Write-Host 'Regionen und Treiber'
Test-That 'Regionen: Windows kennt jede Kultur, Tastatur und Zeitzone' {
    Assert ($script:ZtRegions.Count -ge 50)
    foreach ($region in $script:ZtRegions.Keys) {
        $r = $script:ZtRegions[$region]
        $culture = [Globalization.CultureInfo]::GetCultureInfo($region)
        Assert ($r.Keyboard -match '^[0-9a-f]{4}:([0-9a-f]{8}|(\{[0-9A-F-]{36}\}){2})(;0409:00000409)?$') "$region $($r.Keyboard)"
        Assert ((Get-ZtRegionTitle $region) -match '[(\uFF08]') $region
        if (-not $onWindows) { continue }
        Assert ($r.Keyboard.Substring(0, 4) -eq $culture.LCID.ToString('x4') -or $culture.LCID -eq 0x1000) "$region LCID $($culture.LCID.ToString('x4'))"
        $null = [TimeZoneInfo]::FindSystemTimeZoneById($r.TimeZone)
        if ($r.Keyboard -match '^....:([0-9a-f]{8})') { Assert (Test-Path "HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts\$($Matches[1])") "$region Tastatur" }
    }
    Assert ((Get-ZtRegionTimeZone 'en-US' 'en-US' 'Pacific Standard Time') -eq 'Pacific Standard Time') 'Zeitzone dieses PCs'
    Assert ((Get-ZtRegionTimeZone 'en-US' 'de-DE' 'W. Europe Standard Time') -eq 'Eastern Standard Time') 'Anderes Land'
    Assert ((Get-ZtRegionTimeZone 'en-US' 'en-US' 'Etc/UTC') -eq 'Eastern Standard Time') 'Unbekannte Zeitzone'
}
Test-That 'Hardwareliste: eindeutig, gültige IDs, bekannte Arten' {
    $all = @(Get-ZtHardware)
    Assert (@($all.id | Select-Object -Unique).Count -eq $all.Count) 'Doppelte Kennung'
    $ids = @($all | ForEach-Object { $_.ids })
    Assert (@($ids | Select-Object -Unique).Count -eq $ids.Count) 'Doppelte Hardware-ID'
    foreach ($h in $all) { Assert ($h.kind -in 'storage', 'wifi', 'lan' -and $h.name) $h.id; foreach ($id in $h.ids) { Assert ((Get-ZtHardwareIds $id) -ceq $id) $id } }
    Assert ((Get-ZtHardwareIds "a pci\ven_8086&dev_2725&subsys_00248086&rev_1a, USB\VID_0BDA&PID_B812") -join ' ' -ceq 'PCI\VEN_8086&DEV_2725&SUBSYS_00248086 USB\VID_0BDA&PID_B812') 'IDs aus Text'
}
# Nachgebauter Katalog: Paket 1 ist neu, aber nur für ein Notebook. Paket 2 gilt allgemein.
function New-CatalogRow { param($N, $Title, $Product = 'Windows - Client, version 21H2 and later') $g = "0000000$N-0000-0000-0000-000000000000"; "<tr id=`"${g}_R$N`"><td></td><td><a>$Title</a></td><td>$Product</td><td>Drivers</td><td>1/1/2026</td><td>1</td><td><span>1 MB</span> <span>$N</span></td><td></td></tr>" }
$script:catalogRows = (New-CatalogRow 1 'Nur Notebook') + (New-CatalogRow 1 'Nur Notebook') + (New-CatalogRow 2 'Allgemein &amp; breit') + (New-CatalogRow 3 'Alt' 'Windows 10') + (New-CatalogRow 4 'ARM')
$script:catalogIds = @{ 1 = 'pci\ven_8086&amp;dev_0001&amp;subsys_11112222'; 2 = 'pci\ven_8086&amp;dev_0001<br>pci\ven_8086&amp;dev_0002'; 4 = 'pci\ven_8086&amp;dev_0001' }
function Set-CatalogMock {
    $script:infs = @{ 1 = 'PCI\VEN_8086&DEV_0001&SUBSYS_11112222'; 2 = "PCI\VEN_8086&DEV_0001`nPCI\VEN_8086&DEV_0002" }
    $script:loaded = @(); $script:offline = $false; $script:badHash = $false
    function script:Invoke-ZtCatalog {
        param($Page, $Post)
        if ($script:offline) { throw 'kein Internet' }
        if ($Page -like 'Search*') { if ($Page -match 'DEV_FFFF') { return '' } return $script:catalogRows }
        if ($Page -match 'updateid=0000000(\d)') { return "<span id=`"labelArchitecture_Separator`">Architecture:</span> $(if ($Matches[1] -eq '4') { 'ARM64' } else { 'AMD64' })</div>$($script:catalogIds[[int]$Matches[1]])" }
        $n = [regex]::Match($Post.updateIDs, 'updateID":"0000000(\d)').Groups[1].Value
        $bytes = [Text.Encoding]::UTF8.GetBytes($(if ($script:badHash) { 'anders' } else { $n }))
        $hash = [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash($bytes))
        return "downloadInformation[0].files[0].url = 'https://catalog.s.download.windowsupdate.com/$n.cab';`ndownloadInformation[0].files[0].sha256 = '$hash';"
    }
    function script:Invoke-WebRequest { param($Uri, $OutFile, [switch]$UseBasicParsing, $TimeoutSec, $ErrorAction) $script:loaded += [IO.Path]::GetFileNameWithoutExtension($Uri); [IO.File]::WriteAllText($OutFile, [IO.Path]::GetFileNameWithoutExtension($Uri)) }
    function script:Expand-ZtCab { param($File, $Folder) $n = [int][IO.File]::ReadAllText($File); [IO.File]::WriteAllText((Join-Path $Folder 'x.inf'), "[Version]`nClass = $(if ($n -eq 9) { 'Extension' } else { 'Net' })`n$($script:infs[$n])", [Text.Encoding]::Unicode) }
}
$realFunctions = @{}; foreach ($n in 'Invoke-ZtCatalog', 'Expand-ZtCab') { $realFunctions[$n] = (Get-Command $n).ScriptBlock }
Set-CatalogMock
# Die Nachbildung gibt es nur in diesem Runspace, deshalb hier nacheinander.
$threads = $script:ZtDriverThreads; $script:ZtDriverThreads = 1
Test-That 'Treibersuche: allgemeiner Treiber vor Notebook-Sonderfall, richtige Architektur, ein Paket für mehrere Geräte' {
    $found = @(Find-ZtDriver -HardwareId 'PCI\VEN_8086&DEV_0001' -Architecture 'amd64')
    Assert (($found.Title -join '|') -eq 'Allgemein & breit|Nur Notebook') ($found.Title -join '|')
    Assert ((Find-ZtDriver -HardwareId 'PCI\VEN_8086&DEV_0001' -Architecture 'arm64').Title -eq 'ARM') 'ARM'
    $folder = Save-ZtDrivers -Drivers @{ Ids = 'PCI\VEN_8086&DEV_0001', 'PCI\VEN_8086&DEV_0002' } -Architecture 'amd64'
    Assert (($script:loaded -join ',') -eq '2') "Geladen: $($script:loaded -join ',')"
    Assert (@(Get-ChildItem $folder -Recurse -Filter *.inf).Count -eq 1 -and @(Get-ChildItem $folder -Recurse -Filter *.cab).Count -eq 0) 'Inhalt'
    Remove-Item $folder -Recurse
}
Test-That 'Treiber: Pakete, die das Gerät doch nicht kennen, falsche Prüfsummen und fremde Adressen werden verworfen' {
    $script:infs[2] = 'PCI\VEN_9999&DEV_9999'; $script:loaded = @()
    $folder = Save-ZtDrivers -Drivers @{ Ids = @('PCI\VEN_8086&DEV_0001') } -Architecture 'amd64'
    Assert (($script:loaded -join ',') -eq '2,1' -and (Get-ChildItem $folder).Name -eq '00000001') ($script:loaded -join ',')
    Remove-Item $folder -Recurse; Set-CatalogMock
    $script:badHash = $true; Assert-Throws { Save-ZtDrivers -Drivers @{ Ids = @('PCI\VEN_8086&DEV_0001') } -Architecture 'amd64' } 'Falsche Prüfsumme'
    Assert (@(Get-ChildItem (Get-ZtDriverWork) -Recurse -File).Count -eq 0) 'Rest der falschen Datei'
    foreach ($url in 'http://catalog.s.download.windowsupdate.com/a.cab', 'https://evil-windowsupdate.com/a.cab', 'https://download.windowsupdate.com/a.exe') { Assert (-not (ConvertFrom-ZtCatalogDownload "files[0].url = '$url'; files[0].sha256 = 'AA=='")) $url }
    Set-CatalogMock
}
Test-That 'Treiber: ohne Auswahl passiert nichts, ohne Internet Abbruch, einzelne Lücken nur Warnung' {
    Assert (-not (Save-ZtDrivers -Drivers @{ Hardware = @(); Ids = @(); Folders = @(); ThisPc = $false } -Architecture 'amd64') -and -not (Save-ZtDrivers -Drivers $null)) 'Leere Auswahl'
    Assert (Save-ZtDrivers -Drivers @{ Ids = 'PCI\VEN_8086&DEV_0001', 'PCI\VEN_8086&DEV_FFFF' } -Architecture 'amd64') 'Lücke'
    $script:offline = $true; Assert-Throws { Save-ZtDrivers -Drivers @{ Ids = @('PCI\VEN_8086&DEV_0001') } -Architecture 'amd64' } 'Ohne Internet'
    Set-CatalogMock; Remove-Item (Get-ZtDriverWork) -Recurse
}
Test-That 'Treiber landen im Ordner des Setups, fremde Treiber bleiben, Entfernen räumt nur eigene auf' {
    New-TestMedia
    $foreign = Join-Path $media '$WinPEDriver$/fremd'; $null = New-Item -ItemType Directory -Force $foreign; 'x' | Set-Content "$foreign/a.inf"
    $own = Join-Path $data 'eigener treiber'; $null = New-Item -ItemType Directory -Force "$own/unter"; 'x' | Set-Content "$own/unter/b.inf"
    $drivers = @{ Hardware = @(); Ids = @('PCI\VEN_8086&DEV_0001'); Folders = @($own); ThisPc = $false }
    foreach ($i in 1..2) { $null = Invoke-ZtMediaJob -Mode usb -Path $media -Setup $setup -ActionIds 'app-bing' -Drivers $drivers }
    $target = Join-Path $media '$WinPEDriver$'
    Assert (Test-Path (Join-Path $media 'ZeroTouchWin-Treiber/00000002/x.inf')) 'Netzwerktreiber'
    $commands = @(([xml](Get-Content (Join-Path $media 'autounattend.xml') -Raw -Encoding UTF8)).GetElementsByTagName('Path') | ForEach-Object { $_.InnerText })
    Assert ($commands.Count -eq 2 -and $commands[1] -match 'pnputil /add-driver %d:\\ZeroTouchWin-Treiber' -and -not @($commands | Where-Object { $_.Length -gt 259 }).Count) ($commands -join ' | ')
    foreach ($f in 'ZeroTouchWin/eigene_1/unter/b.inf', 'fremd/a.inf') { Assert (Test-Path -LiteralPath (Join-Path $target $f)) $f }
    Assert (-not (Test-Path (Get-ZtDriverWork))) 'Arbeitsordner bleibt liegen'
    $null = Invoke-ZtMediaJob -Mode clean -Path $media
    Assert ((Get-ChildItem -LiteralPath $target).Name -eq 'fremd' -and -not (Test-Path (Join-Path $media 'ZeroTouchWin-Treiber'))) 'Entfernen'
    Remove-Item -LiteralPath "$own/unter/b.inf"; Assert-Throws { Assert-ZtDriverFolder $own } 'Ordner ohne INF'
}
Test-That 'Grafikprogramme: nur bei passender Hardware, nicht doppelt, sonst Setup auf dem Desktop' {
    $script:pnp = @(); $script:vendorThere = $false; $script:started = 0; $script:afterRun = $true
    function Get-CimInstance { param($ClassName, $ErrorAction) $script:pnp }
    function New-Device { param($Id, $Class, $Compatible) [pscustomobject]@{ PNPDeviceID = $Id; PNPClass = $Class; CompatibleID = @($Compatible) } }
    $script:pnp = @(New-Device 'PCI\VEN_10DE&DEV_1\1' $null 'PCI\VEN_10DE', 'PCI\CC_0302'); Assert ((Test-ZtVendorHardware 'nvidia') -and -not (Test-ZtVendorHardware 'amd')) 'NVIDIA ohne Treiber'
    $script:pnp = @(New-Device 'PCI\VEN_10DE&DEV_2\1' 'MEDIA' 'PCI\CC_0403'); Assert (-not (Test-ZtVendorHardware 'nvidia')) 'Nur Ton'
    $script:pnp = @(New-Device 'PCI\VEN_1002&DEV_2\1' 'Display' ''); Assert ((Test-ZtVendorHardware 'amd') -and -not (Test-ZtVendorHardware 'nvidia')) 'Radeon'
    $script:pnp = @(New-Device 'PCI\VEN_1022&DEV_2\1' 'System' ''); Assert (Test-ZtVendorHardware 'amd') 'Ryzen'
    $script:pnp = @(New-Device 'ACPI\AuthenticAMD\1' 'Processor' ''); Assert (-not (Test-ZtVendorHardware 'amd')) 'VM auf AMD'
    $step = [pscustomobject]@{ type = 'vendor'; vendor = 'amd' }
    Assert ((Invoke-ZtStep $step) -eq 'unchanged') 'Ohne Hardware'
    $script:pnp = @(New-Device 'PCI\VEN_1002&DEV_2\1' 'Display' '')
    function Test-ZtVendorInstalled { param($Vendor) $script:vendorThere }
    function Save-ZtVendorSetup { param($Vendor) $f = Join-Path $data 'amd.exe'; 'x' | Set-Content $f; $f }
    function Start-Process { param($FilePath, $ArgumentList, [switch]$PassThru) $script:started++; $script:vendorThere = $script:afterRun; $p = [pscustomobject]@{}; $p | Add-Member ScriptMethod WaitForExit { param($ms) $true }; $p }
    function Get-Process { param($Name, $ErrorAction) }
    function Get-ZtVendorManualPath { param($Name) Join-Path $data "$Name Setup.exe" }
    $script:afterRun = $true; $script:ZtVendorPause = 0
    Assert ((Invoke-ZtStep $step) -eq 'ok' -and (Invoke-ZtStep $step) -eq 'unchanged' -and $script:started -eq 1) 'Installation'
    # Klappt es nicht von allein, bleibt genau ein Versuch und das Setup liegt bereit.
    $script:vendorThere = $false; $script:afterRun = $false
    Assert ((Invoke-ZtStep $step) -eq 'ok' -and (Test-Path (Get-ZtVendorManualPath 'AMD Software')) -and (Invoke-ZtStep $step) -eq 'unchanged' -and $script:started -eq 2) 'Desktop'
}
Test-That 'Office: vorhandenes bleibt, sonst installieren, warten und Abbruch des Installers erkennen' {
    function Save-ZtOfficeSetup { $script:saved++; return 'OfficeSetup.exe' }
    function Start-Process { param($FilePath, [switch]$PassThru) $script:setupRuns = $true }
    function Get-Process { param($Name, $ErrorAction) if ($script:setupRuns) { 1 } }
    function Test-ZtOfficeBusy { $script:busy }
    $script:ZtOfficePoll = 0; $script:saved = 0; $script:setupRuns = $false
    # Vorhandenes Office, auch während es sich aktualisiert.
    function Test-ZtOfficePresent { $true }
    foreach ($busy in $false, $true) { $script:busy = $busy; Assert ((Invoke-ZtOfficeStep) -eq 'unchanged' -and $script:saved -eq 0) }
    $script:busy = $false; $script:checks = 0
    function Test-ZtOfficePresent { $script:checks++; return $script:checks -gt 3 }
    Assert ((Invoke-ZtOfficeStep) -eq 'ok' -and $script:saved -eq 1)
    function Test-ZtOfficePresent { $false }
    # Installer läuft noch von vorher: kein zweiter Start.
    Assert-Throws { Invoke-ZtOfficeStep -TimeoutMinutes 0 } 'Kein Abbruch nach Zeitablauf'
    Assert ($script:saved -eq 1)
    function Start-Process { param($FilePath, [switch]$PassThru) }
    $script:setupRuns = $false; $script:ZtOfficeIdleMinutes = 0
    Assert-Throws { Invoke-ZtOfficeStep } 'Geschlossener Installer nicht erkannt'
    Assert (Test-ZtNeedsInternet 'prog-office')
    $script:ZtOfficePoll = 10; $script:ZtOfficeIdleMinutes = 5
}
Test-That 'Erste Anmeldung: Treiberprogramme warten wie Programme auf Internet' {
    foreach ($id in 'prog-vlc', 'driver-nvidia') { Assert (Test-ZtNeedsInternet $id) $id }
    foreach ($id in 'app-bing', 'ui-dunkel') { Assert (-not (Test-ZtNeedsInternet $id)) $id }
}
foreach ($n in $realFunctions.Keys) { Set-Item "function:script:$n" $realFunctions[$n] }
Remove-Item function:Invoke-WebRequest
if ($onWindows) {
    Test-That 'Echt: Treiber aus dem Katalog von Microsoft laden und entpacken' {
        $script:ZtDriverThreads = $threads
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $folder = Save-ZtDrivers -Drivers @{ Hardware = 'intel-vmd', 'realtek-lan', 'intel-i225'; Ids = @(); Folders = @(); ThisPc = $false } -Architecture 'amd64'
        Write-Host "        $([int]$watch.Elapsed.TotalSeconds) Sekunden"
        Assert (-not (Test-Path (Join-Path $folder 'gruppen'))) 'Zwischenordner nicht aufgeräumt'
        $names = @(Get-ChildItem $folder -Recurse -Filter *.inf | ForEach-Object { $_.Name })
        Assert ($names -contains 'iaStorVD.inf' -and @($names -like 'rt*').Count -and $names -contains 'e2fn.inf') ($names -join ', ')
        # Genau der Befehl aus der Antwortdatei, mit einem Ordner auf Laufwerk D wie bei einem Stick.
        $xml = [xml](New-ZtAnswerFile -Setup $setup -Media ([pscustomobject]@{ Architecture = 'amd64'; Language = 'de-DE' }))
        $command = $xml.GetElementsByTagName('Path')[1].InnerText
        New-TestMedia; Set-ZtMediaDrivers -Path $media -DriverFolder $folder
        Assert (@(Get-ChildItem -LiteralPath (Join-Path $media '$WinPEDriver$') -Recurse -Filter 'iaStorVD.inf').Count) 'Speicher gehört ins Setup'
        Copy-Item (Join-Path $media 'ZeroTouchWin-Treiber') 'D:\ZeroTouchWin-Treiber' -Recurse
        try {
            $p = Start-Process cmd.exe -ArgumentList ($command -replace '^cmd\.exe ', '') -WindowStyle Hidden -PassThru -Wait
            Assert ($p.ExitCode -eq 0 -and ((& pnputil.exe /enum-drivers) -join "`n") -match 'e2fn\.inf') "Code $($p.ExitCode), e2fn.inf nicht installiert"
        }
        finally { Remove-Item 'D:\ZeroTouchWin-Treiber' -Recurse -Force }
        foreach ($cat in Get-ChildItem $folder -Recurse -Filter *.cat) { Assert ([string](Get-AuthenticodeSignature $cat.FullName).Status -eq 'Valid') "Signatur $($cat.Name)" }
        Remove-Item $folder -Recurse -Force
    }
    Test-That 'Echt: Treiber dieses PCs werden exportiert' {
        # Nur exportieren. Den Treiber der eigenen Netzwerkkarte neu zu installieren, kappt dem Testserver die Verbindung.
        $folder = Join-Path $data 'pc-treiber'; $null = New-Item -ItemType Directory $folder
        $count = Export-ZtPcDrivers $folder
        foreach ($d in Get-ChildItem $folder -Directory) { Assert (Get-ChildItem $d.FullName -Recurse -Filter *.inf) $d.Name }
        Assert (@(Get-ChildItem $folder -Directory).Count -eq $count) "$count Treiber"
    }
    Test-That 'Echt: Office-Installer von Microsoft ist signiert, auch bei unbekannter Sprache' {
        foreach ($language in 'de-DE', 'en-US', 'xx-XX') {
            $item = $null; while ($script:sync.Events.TryDequeue([ref]$item)) { }
            $f = Save-ZtOfficeSetup -Language $language
            $warnings = @(while ($script:sync.Events.TryDequeue([ref]$item)) { $item.Message })
            Write-Host "        $language $([int]((Get-Item $f).Length / 1MB)) MB $($warnings -join '; ')"
            Assert ((Get-Item $f).Length -gt 1MB -and ($language -eq 'xx-XX' -or -not $warnings)) "$language $($warnings -join '; ')"
            Remove-Item $f
        }
    }
    Test-That 'Echt: AMD und NVIDIA liefern signierte Programme' {
        foreach ($vendor in 'amd', 'nvidia') { $f = Save-ZtVendorSetup $vendor; Write-Host "        $(Split-Path $f -Leaf), $([int]((Get-Item $f).Length / 1MB)) MB"; Remove-Item $f }
    }
}

Write-Host 'Erste Anmeldung'
$script:ran = @(); $script:online = $true; $script:broken = @(); $script:taskOn = $false; $script:account = 0; $script:restarts = 0
$realRun = ${function:Invoke-ZtRun}
$realRoot = $script:ZtRoot
$script:ZtRoot = Join-Path $data 'ziel'
$null = New-Item -ItemType Directory $script:ZtRoot
function Invoke-ZtRun {
    param($ActionIds, $Commands, [switch]$DryRun, [switch]$NoRestorePoint)
    $script:ran += $ActionIds
    if ($Commands) { $script:ran += "befehle:$($Commands.Trim())" }
    [pscustomobject]@{ Results = @($ActionIds | ForEach-Object { [pscustomobject]@{ Id = $_; Status = $(if ($script:broken -contains $_) { 'failed' } else { 'ok' }) } }) }
}
function Wait-ZtInternet { param($Minutes) return $script:online }
function Register-ZtResume { param($User) $script:taskOn = $true; $script:taskUser = $User }
function Test-ZtResumeTask { return $script:taskOn }
function Unregister-ScheduledTask { param($TaskName, $Confirm, $ErrorAction) $script:taskOn = $false }
function Complete-ZtAccount { $script:account++ }
function Restart-ZtComputer { param($Seconds) $script:restarts++ }
function Start-FirstLogon {
    $script:ran = @(); $script:account = 0; $script:restarts = 0; $script:taskOn = $false
    Remove-Item (Get-ZtPendingPath) -ErrorAction SilentlyContinue
    '{"version":1,"user":"x","actions":["app-bing","ui-dunkel","prog-vlc","prog-7zip"]}' | Set-Content (Join-Path $script:ZtRoot 'unattend.json')
    Invoke-ZtFirstLogon
}
Test-That 'Mit Internet: alles läuft, danach nur noch ein zweiter App-Durchgang' {
    Start-FirstLogon
    Assert ($script:ran.Count -eq 4 -and $script:account -eq 1 -and $script:restarts -eq 1 -and $script:taskOn)
    Assert ((@((Read-ZtJson (Get-ZtPendingPath)).actions) -join ',') -eq 'app-bing')
    $script:ran = @(); Invoke-ZtResume
    Assert (($script:ran -join ',') -eq 'app-bing' -and -not $script:taskOn -and -not (Test-Path (Get-ZtPendingPath)))
    Assert ($script:account -eq 1) 'Konto darf nur einmal abgeschlossen werden'
}
Test-That 'Ohne Internet: Einstellungen laufen, Programme werden nachgeholt' {
    $script:online = $false; Start-FirstLogon
    Assert (($script:ran -join ',') -eq 'app-bing,ui-dunkel' -and $script:taskOn)
    Invoke-ZtResume; Assert $script:taskOn 'Aufgabe muss bleiben'
    $script:online = $true; $script:ran = @(); Invoke-ZtResume
    Assert (($script:ran -join ',') -eq 'prog-vlc,prog-7zip' -and -not $script:taskOn)
}
Test-That 'Dauerhaft fehlschlagendes Programm endet nach fünf Versuchen' {
    $script:broken = 'prog-vlc'; Start-FirstLogon
    $n = 0
    while ($script:taskOn -and $n -lt 20) { Invoke-ZtResume; $n++ }
    $script:broken = @()
    Assert ($n -eq 5) "Versuche: $n"
}
Test-That 'Eigene Befehle laufen erst ganz am Ende und nur einmal' {
    $file = Join-Path $script:ZtRoot 'commands.ps1'
    foreach ($broken in $null, 'prog-vlc') {
        $script:broken = $broken; 'Get-Date' | Set-Content $file
        Start-FirstLogon
        Assert ((Test-Path $file) -and $script:ran -notcontains 'befehle:Get-Date') 'Zu früh'
        $script:ran = @(); $n = 0
        while ($script:taskOn -and $n -lt 20) { Invoke-ZtResume; $n++ }
        Assert ($script:ran[-1] -eq 'befehle:Get-Date' -and @($script:ran -like 'befehle:*').Count -eq 1 -and -not (Test-Path $file)) ($script:ran -join ',')
    }
    $script:broken = @(); 'Get-Date' | Set-Content $file; $script:ran = @()
    '{"version":1,"user":"x","actions":["ui-dunkel"]}' | Set-Content (Join-Path $script:ZtRoot 'unattend.json')
    Remove-Item (Get-ZtPendingPath) -ErrorAction SilentlyContinue
    Invoke-ZtFirstLogon
    Assert (($script:ran -join ',') -eq 'ui-dunkel,befehle:Get-Date' -and -not (Test-Path $file)) ($script:ran -join ',')
}
Test-That 'Läufe, die nie fertig werden, enden nach der Grenze' {
    $script:account = 0; $script:taskOn = $true; $script:ran = @()
    Set-ZtPending -ActionIds 'prog-vlc' -Attempt $script:ZtMaxResumes -AccountOpen $true
    Invoke-ZtResume
    Assert (-not $script:taskOn -and -not $script:ran.Count -and $script:account -eq 1 -and -not (Test-Path (Get-ZtPendingPath)))
}
Test-That 'Absturz bei der ersten Anmeldung: Konto wird im Nachlauf abgeschlossen' {
    $script:account = 0
    Set-ZtPending -ActionIds 'app-bing' -Attempt 0 -AccountOpen $true
    Invoke-ZtResume
    Assert ($script:account -eq 1)
}
Test-That 'Fester Name mit mehreren Profilen: nur das gewählte wird eingerichtet, danach keine Frage mehr' {
    function Show-ZtWelcome { param($ActionIds, $Profiles, [switch]$ProfileOnly) $script:asked = "$ProfileOnly $(@($Profiles).name -join '+')"; [pscustomobject]@{ User = ''; Actions = @($Profiles[1].actions) } }
    $plan = [pscustomobject]@{ version = 1; askUser = $false; user = 'x'; setupAccount = ''; actions = @('ui-links'); profiles = @([pscustomobject]@{ name = 'A'; actions = @('app-bing') }, [pscustomobject]@{ name = 'B'; actions = @('ui-dunkel', 'prog-vlc') }) }
    $new = Select-ZtPlanProfile $plan
    Assert ($script:asked -eq 'True A+B') $script:asked
    $saved = Read-ZtJson (Join-Path $script:ZtRoot 'unattend.json')
    Assert (($new.actions -join ',') -eq 'ui-dunkel,prog-vlc' -and ($saved.actions -join ',') -eq 'ui-dunkel,prog-vlc' -and -not $saved.profiles -and $saved.user -eq 'x') 'Plan'
}
Test-That 'Name wird am PC gefragt: erst Konto anlegen, dann im neuen Konto einrichten' {
    $script:steps = @(); $script:ran = @(); $script:account = 0; $script:restarts = 0; $script:taskOn = $false; $script:online = $true
    function Show-ZtWelcome { param($ActionIds, $Profiles, [switch]$ProfileOnly) $script:steps += 'frage'; [pscustomobject]@{ User = 'Anna'; Actions = @('app-bing', 'ui-links', 'prog-vlc') } }
    function New-ZtUserAccount { param($Name) $script:steps += "neu:$Name" }
    function Set-ZtAutoLogon { param($User) $script:steps += "auto:$User" }
    function Disable-ZtSetupAccount { param($Name) $script:steps += 'sperren' }
    function Remove-ZtSetupAccount { param($Name) $script:steps += 'weg' }
    Remove-Item (Get-ZtPendingPath) -ErrorAction SilentlyContinue
    '{"version":1,"askUser":true,"user":"ZtSetup","setupAccount":"","actions":["app-bing","ui-dunkel","prog-vlc","prog-7zip"]}' | Set-Content (Join-Path $script:ZtRoot 'unattend.json')
    Invoke-ZtFirstLogon
    Assert (($script:steps -join ',') -eq 'frage,neu:Anna,auto:Anna,sperren') ($script:steps -join ',')
    Assert ($script:ran.Count -eq 0 -and $script:account -eq 0 -and $script:restarts -eq 1) 'Im Hilfskonto darf nichts eingerichtet werden'
    Assert ($script:taskUser -like '*\Anna') $script:taskUser
    Invoke-ZtResume
    Assert (($script:ran -join ',') -eq 'app-bing,ui-links,prog-vlc') ($script:ran -join ',')
    Assert ($script:steps[-1] -eq 'weg' -and $script:account -eq 1 -and $script:restarts -eq 2)
}
$script:ZtRoot = $realRoot
Set-Item function:Invoke-ZtRun $realRun

Write-Host 'USB-Stick'
Test-That 'Nur echte USB-Sticks stehen zur Wahl, nie Systemplatte oder externe Festplatte' {
    $base = @{ BusType = 'USB'; IsBoot = $false; IsSystem = $false; IsReadOnly = $false; Size = 16GB; FriendlyName = 'Stick '; UniqueId = 'u'; SerialNumber = 's' }
    $script:disks = @(foreach ($change in @{ Number = 0; BusType = 'NVMe'; IsBoot = $true }, @{ Number = 1 }, @{ Number = 2; FriendlyName = 'Externe Platte' }, @{ Number = 3; Size = 4GB }, @{ Number = 4; IsSystem = $true }, @{ Number = 5; IsReadOnly = $true }, @{ Number = 6; BusType = 'SATA' }) {
        $d = $base.Clone(); foreach ($k in $change.Keys) { $d[$k] = $change[$k] }; [pscustomobject]$d
    })
    function Get-Disk { param($ErrorAction) $script:disks }
    function Get-Partition { param($DiskNumber, $ErrorAction) [pscustomobject]@{ DriveLetter = 'X' } }
    function Get-Volume { param($DriveLetter, $ErrorAction) [pscustomobject]@{ FileSystemLabel = 'FOTOS' } }
    function Get-CimInstance { param($ClassName, $ErrorAction) foreach ($i in 0..6) { [pscustomobject]@{ Index = $i; MediaType = $(if ($i -eq 2) { 'External hard disk media' } elseif ($i -eq 0) { 'Fixed hard disk media' } else { 'Removable Media' }) } } }
    $sticks = @(Get-ZtSticks)
    Assert ($sticks.Count -eq 1 -and $sticks[0].Number -eq 1) (@($sticks.Number) -join ',')
    Assert ($sticks[0].Title -eq 'Stick, 16 GB (X: FOTOS)') $sticks[0].Title
    $key = $sticks[0].Key
    Assert ((Get-ZtStick $key).Number -eq 1)
    $script:disks[1].SerialNumber = 'anderer'
    Assert-Throws { Get-ZtStick $key } 'Getauschter Stick wurde akzeptiert'
    Assert-Throws { Get-ZtStick '' } 'Leere Auswahl wurde akzeptiert'
}

if ($onWindows -and (Test-ZtAdmin)) {
    Write-Host 'ISO bauen (nur Windows mit Adminrechten und Internet)'
    Test-That 'Aus einer ISO entsteht eine neue ISO mit Antwortdatei, das Original bleibt gleich' {
        # Kleine Attrappe: Der Aufbau stimmt, starten lässt sie sich nicht.
        New-TestMedia
        foreach ($f in 'boot/etfsboot.com', 'efi/microsoft/boot/efisys.bin') {
            $null = New-Item -ItemType File -Force -Path (Join-Path $media $f)
            [IO.File]::WriteAllBytes((Join-Path $media $f), (New-Object byte[] 4096))
        }
        $folder = Join-Path $data 'mit Leerzeichen'
        $null = New-Item -ItemType Directory $folder
        $original = Join-Path $folder 'original.iso'
        $new = Join-Path $folder 'neu.iso'
        $tool = Get-ZtOscdimg
        $p = Start-Process $tool -ArgumentList (Get-ZtIsoArguments -Folder $media -Output $original -Architecture 'amd64') -WindowStyle Hidden -PassThru
        $null = $p.Handle; $p.WaitForExit()
        Assert ($p.ExitCode -eq 0) "oscdimg $($p.ExitCode)"
        $hash = (Get-FileHash $original).Hash

        $null = Invoke-ZtMediaJob -Mode iso -Path $original -OutputIso $new -Setup $setup -ActionIds 'app-bing', 'prog-vlc'

        Assert ((Get-FileHash $original).Hash -eq $hash) 'Original verändert'
        Assert (-not (Get-DiskImage -ImagePath $original).Attached) 'Original noch eingehängt'
        Assert (@(Get-ChildItem $data -Filter 'iso_*').Count -eq 0) 'Arbeitsordner nicht aufgeräumt'
        $disk = Mount-DiskImage -ImagePath $new -PassThru
        try {
            $drive = "$(($disk | Get-Volume).DriveLetter):\"
            Assert (Test-ZtOwnAnswerFile "${drive}autounattend.xml") 'Antwortdatei'
            foreach ($f in 'sources\boot.wim', 'ZeroTouchWin\unattend.json', 'ZeroTouchWin\src\FirstLogon.ps1') { Assert (Test-Path "$drive$f") $f }
        }
        finally { $null = Dismount-DiskImage -ImagePath $new }
    }
    Test-That 'Stick aus ISO: virtueller Datenträger wird gelöscht, beschrieben und die große install.wim geteilt' {
        New-TestMedia
        Remove-Item (Join-Path $media 'sources/install.esd')
        $content = Join-Path $data 'wim-inhalt'; $null = New-Item -ItemType Directory $content
        $random = New-Object Random 7
        foreach ($i in 1..10) { $b = New-Object byte[] 3MB; $random.NextBytes($b); [IO.File]::WriteAllBytes("$content\$i.bin", $b) }
        $null = Dism\New-WindowsImage -CapturePath $content -ImagePath (Join-Path $media 'sources\install.wim') -Name 'Test'
        foreach ($f in 'boot/etfsboot.com', 'efi/microsoft/boot/efisys.bin') {
            $null = New-Item -ItemType File -Force -Path (Join-Path $media $f)
            [IO.File]::WriteAllBytes((Join-Path $media $f), (New-Object byte[] 4096))
        }
        $iso = Join-Path $data 'stick.iso'
        $p = Start-Process (Get-ZtOscdimg) -ArgumentList (Get-ZtIsoArguments -Folder $media -Output $iso -Architecture 'amd64') -WindowStyle Hidden -PassThru
        $null = $p.Handle; $p.WaitForExit()
        $vhd = Join-Path $data 'stick.vhdx'
        "create vdisk file=`"$vhd`" maximum=700 type=expandable`r`nselect vdisk file=`"$vhd`"`r`nattach vdisk" | Set-Content "$data\dp.txt" -Encoding ASCII
        $out = & diskpart.exe /s "$data\dp.txt"
        Assert ($LASTEXITCODE -eq 0) ($out -join ' ')
        $limits = $script:ZtWimLimit, $script:ZtSplitMB
        try {
            $number = [int](Get-DiskImage -ImagePath $vhd).Number
            # Vorher Daten im GPT-Format darauf, wie bei einem benutzten Stick.
            Initialize-Disk -Number $number -PartitionStyle GPT
            $null = New-Partition -DiskNumber $number -UseMaximumSize | Format-Volume -FileSystem NTFS -Confirm:$false
            $script:fake = [pscustomobject]@{ Number = $number; Size = [double](Get-Disk -Number $number).Size; Title = 'Test'; Key = 'k' }
            function Get-ZtSticks { $script:fake }
            $script:ZtWimLimit = 10MB; $script:ZtSplitMB = 10
            $script:fake.Size = 1MB
            Assert-Throws { Invoke-ZtMediaJob -Mode stick -Path $iso -StickKey 'k' -Setup $setup -ActionIds 'app-bing' } 'Zu kleiner Stick'
            Assert ([string](Get-Disk -Number $number).PartitionStyle -eq 'GPT') 'Trotz Fehler gelöscht'
            $script:fake.Size = 700MB
            $shellService = [string](Get-Service ShellHWDetection).Status
            $null = Invoke-ZtMediaJob -Mode stick -Path $iso -StickKey 'k' -Setup $setup -ActionIds 'app-bing', 'prog-vlc'
            $letter = (Get-Partition -DiskNumber $number | Where-Object { $_.DriveLetter }).DriveLetter
            Assert ([string](Get-Disk -Number $number).PartitionStyle -eq 'MBR' -and (Get-Volume -DriveLetter $letter).FileSystem -eq 'FAT32') 'Format'
            Assert (-not (Test-Path "${letter}:\zerotouchwin.tmp")) 'Schutzdatei noch da'
            Assert ([string](Get-Service ShellHWDetection).Status -eq $shellService) 'Dienst nicht zurückgestellt'
            foreach ($f in 'efi\boot\bootx64.efi', 'sources\boot.wim', 'autounattend.xml', 'ZeroTouchWin\unattend.json') { Assert (Test-Path "${letter}:\$f") $f }
            $parts = @(Get-ChildItem "${letter}:\sources\install*.swm")
            Assert ($parts.Count -ge 3 -and -not (Test-Path "${letter}:\sources\install.wim")) "$($parts.Count) Teile"
            $restored = Join-Path $data 'wim-zurueck'; $null = New-Item -ItemType Directory $restored
            $null = Dism\Expand-WindowsImage -ImagePath "${letter}:\sources\install.swm" -SplitImageFilePattern "${letter}:\sources\install*.swm" -Index 1 -ApplyPath $restored
            foreach ($i in 1..10) { Assert ((Get-FileHash "$restored\$i.bin").Hash -eq (Get-FileHash "$content\$i.bin").Hash) "Inhalt $i" }
            Assert (-not (Get-DiskImage -ImagePath $iso).Attached) 'ISO noch eingehängt'

            # Dieselbe Windows-Funktion, die auch hinter dem Knopf "Datenträger formatieren" steckt.
            Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ZtTestFormat {
    delegate byte Callback(int command, int modifier, IntPtr argument);
    [DllImport("fmifs.dll", CharSet = CharSet.Unicode)]
    static extern void FormatEx(string drive, int media, string system, string label, int quick, int cluster, Callback callback);
    public static string Log = "";
    public static bool Run(string drive) {
        bool done = false; Log = "";
        Callback callback = (command, modifier, argument) => { Log += command + " "; if (command == 11) done = Marshal.ReadByte(argument) != 0; return 1; };
        FormatEx(drive, 12, "FAT32", "TEST", 1, 0, callback);
        GC.KeepAlive(callback);
        return done;
    }
}
'@
            $guard = Protect-ZtStick "${letter}:\"
            try {
                Assert (-not [ZtTestFormat]::Run("${letter}:\")) 'Trotz Schutz formatiert'
                Assert (Test-Path "${letter}:\sources\boot.wim") 'Dateien weg'
                Write-Host "        Formatieren abgewiesen, Meldungen: $([ZtTestFormat]::Log)"
            }
            finally { $guard.Dispose() }
            # Der Zähler muss zeigen, was wirklich geschrieben wurde.
            $start = Get-ZtCopyStart "${letter}:\"
            [IO.File]::WriteAllBytes("${letter}:\zaehler.bin", (New-Object byte[] 50MB)); Write-VolumeCache -DriveLetter $letter
            Assert ($start.Counter -and [math]::Abs((Get-ZtCopied $start) / 1MB - 50) -lt 10) "Zähler: $((Get-ZtCopied $start) / 1MB) MB"
            Assert ([ZtTestFormat]::Run("${letter}:\") -and -not (Test-Path "${letter}:\sources\boot.wim")) "Gegenprobe ohne Schutz: $([ZtTestFormat]::Log)"

            # Echte Rückfrage von Windows an einem leeren Laufwerk.
            Clear-Disk -Number $number -RemoveData -Confirm:$false
            if ([string](Get-Disk -Number $number).PartitionStyle -eq 'RAW') { Initialize-Disk -Number $number -PartitionStyle MBR }
            $letter = (New-Partition -DiskNumber $number -UseMaximumSize -AssignDriveLetter).DriveLetter
            Start-Process explorer.exe "${letter}:\"
            $end = (Get-Date).AddSeconds(25); $closed = 0
            while (-not $closed -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 500; $closed = Close-ZtFormatPrompt }
            Start-Sleep -Seconds 2
            Write-Host "        Rückfragen geschlossen: $closed, danach noch offen: $(Close-ZtFormatPrompt)"
        }
        finally {
            $script:ZtWimLimit, $script:ZtSplitMB = $limits
            $null = Dismount-DiskImage -ImagePath $vhd
        }
    }
}

if ($onWindows) {
    Write-Host 'Fenster (nur Windows)'
    Test-That 'Kopieren meldet den Fortschritt und lässt sich abbrechen' {
        $before = $script:ZtSync
        try {
            $script:ZtSync = @{ Cancel = $true; Events = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]' }
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $message = try { $null = Invoke-ZtCopy -Iso -File "$env:SystemRoot\System32\ping.exe" -Arguments '-n 30 127.0.0.1' -Start (Get-ZtCopyStart -Iso "$env:SystemDrive\") -Total 1GB; '' } catch { $_.Exception.Message }
            Assert ($message -eq (Get-ZtText 'iso.cancelled') -and $watch.Elapsed.TotalSeconds -lt 10) "$message $($watch.Elapsed)"
            $script:ZtSync.Cancel = $false
            Assert ((Invoke-ZtCopy -Iso -File "$env:SystemRoot\System32\ping.exe" -Arguments '-n 3 127.0.0.1' -Start (Get-ZtCopyStart -Iso "$env:SystemDrive\") -Total 1GB) -eq 0) 'Rückgabecode'
            Assert ($script:ZtSync.Events.Count -ge 1) 'Kein Fortschritt'
        }
        finally { $script:ZtSync = $before }
    }
    Test-That 'Sticksuche läuft im Hintergrund und liefert ihr Ergebnis' {
        Initialize-ZtWizard
        Assert ($script:ZtStickScan -and $script:ZtWiz.StickHint.Text -eq (Get-ZtText 'wizard.stickSearch')) 'Nicht gestartet'
        $end = (Get-Date).AddSeconds(60)
        while ($script:ZtStickScan -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 50; Receive-ZtStickScan }
        Assert ($script:ZtWiz.StickHint.Text -in (Get-ZtText 'wizard.stickNone'), (Get-ZtText 'wizard.stickHint')) $script:ZtWiz.StickHint.Text
    }
    # Ab hier ohne echte Laufwerke.
    function Start-ZtStickScan { }
    Test-That 'Fenster lädt, Profile setzen die Auswahl' {
        Initialize-ZtWindow
        foreach ($p in Get-ZtPresets) { Select-ZtPreset $p.id; Assert ((Get-ZtSelection).Count -eq @($p.actions).Count) $p.id }
    }
    Test-That 'Suchfeld filtert, Häkchen und Überschriften stimmen danach wieder' {
        Initialize-ZtWindow
        $ui = $script:ZtUi
        $before = @(Get-ZtSelection).Count
        $shown = { @($ui.Checks.Keys | Where-Object { $ui.Checks[$_].Visibility -eq 'Visible' } | Sort-Object) -join ',' }
        $ui.SearchBox.Text = 'winRAR'; Assert ((& $shown) -eq 'prog-winrar') (& $shown)
        Assert (@($ui.ActionList.Children | Where-Object { $_ -isnot [Windows.Controls.CheckBox] -and $_.Visibility -eq 'Visible' }).Count -eq 1) 'Überschriften'
        $ui.SearchBox.Text = 'pdf adobe'; Assert ((& $shown) -eq 'prog-acrobat') (& $shown)
        Assert ((Get-ZtSelection).Count -eq $before) 'Auswahl verändert'
        $ui.SearchBox.Text = 'gibtesnicht'; Assert ((& $shown) -eq '' -and $ui.NoMatchText.Visibility -eq 'Visible')
        $ui.SearchBox.Text = ''; Assert (@((& $shown) -split ',').Count -eq $ui.Checks.Count -and $ui.NoMatchText.Visibility -eq 'Collapsed')
    }
    Test-That 'Alle Optionen haben einen Tooltip' {
        Initialize-ZtWindow; Initialize-ZtWizard; Initialize-ZtWelcome -ActionIds 'prog-vlc'
        foreach ($ui in $script:ZtUi, $script:ZtWiz, $script:ZtWelcome) {
            foreach ($k in $ui.Checks.Keys) { Assert $ui.Checks[$k].ToolTip $k }
            foreach ($k in $ui.Keys | Where-Object { $_ -match '(Button|Check|Radio|Box)$' -and $_ -notin 'LogBox', 'IsoBox', 'NextButton', 'BackButton', 'DoneButton' }) { Assert $ui[$k].ToolTip $k }
        }
    }
    Test-That 'Sprache umschalten baut das Fenster neu auf und behält die Auswahl' {
        try {
            Initialize-ZtWindow
            Assert ($script:ZtUi.ClearButton.Content -eq 'Auswahl leeren') $script:ZtUi.ClearButton.Content
            foreach ($c in $script:ZtUi.Checks.Values) { $c.IsChecked = $false }
            $script:ZtUi.Checks['prog-vlc'].IsChecked = $true
            $script:ZtUi.LanguageBox.SelectedItem = $script:ZtUi.LanguageBox.Items | Where-Object { $_.Tag -eq 'en' }
            Assert $script:ZtReopen 'Kein Neuaufbau'
            Initialize-ZtWindow; Restore-ZtSelection $script:ZtReopen
            Assert ($script:ZtUi.ClearButton.Content -eq 'Clear selection' -and ((Get-ZtSelection) -join ',') -eq 'prog-vlc' -and $script:ZtUi.LanguageBox.SelectedItem.Tag -eq 'en')
        }
        finally { Remove-Item (Join-Path $data 'language.txt') -ErrorAction SilentlyContinue; Set-ZtLanguage 'de'; $script:ZtReopen = $null }
    }
    Test-That 'Design: Umschalten färbt das offene Fenster um' {
        Initialize-ZtWindow
        $ui = $script:ZtUi
        Assert ([string]$ui.Window.Background -eq '#FF16191D') ([string]$ui.Window.Background)
        Switch-ZtTheme
        Assert ([string]$ui.Window.Background -eq '#FFF4F6F8' -and (Get-ZtTheme) -eq 'light' -and $ui.ThemeButton.Content -eq 'Dunkles Design')
        Switch-ZtTheme
        Assert ([string]$ui.Window.Background -eq '#FF16191D' -and (Get-ZtTheme) -eq 'dark')
        Initialize-ZtWelcome -ActionIds 'ui-dunkel'
        Assert ($script:ZtWelcome.Window.Tag -eq 'dark') 'Vorgabe dunkel'
        $script:ZtWelcome.LightRadio.IsChecked = $true
        Assert ($script:ZtWelcome.Window.Tag -eq 'light') 'Vorschau hell'
    }
    Test-That 'Rückfragen: nur der Ja-Knopf stimmt zu, bei Gefahr ist Abbrechen vorbelegt' {
        $press = {
            param($button)
            $button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
        }
        Initialize-ZtMessage -Text 'x' -Yes 'Löschen' -Danger
        Assert ($script:ZtMsg.NoButton.IsDefault -and $script:ZtMsg.NoButton.IsCancel -and -not $script:ZtMsg.YesButton.IsDefault) 'Vorbelegung'
        & $press $script:ZtMsg.NoButton; Assert (-not $script:ZtMsgResult) 'Nein'
        Initialize-ZtMessage -Text 'x' -Yes 'Löschen' -Danger
        & $press $script:ZtMsg.YesButton; Assert $script:ZtMsgResult 'Ja'
        # Echt geöffnet und über die Titelleiste geschlossen gilt als Nein.
        $timer = New-Object Windows.Threading.DispatcherTimer
        $timer.Interval = [TimeSpan]::FromMilliseconds(300)
        $timer.Add_Tick({ param($sender) $sender.Stop(); $script:ZtMsg.Window.Close() })
        $timer.Start()
        $answer = Show-ZtMessage -Text 'x' -Yes 'Löschen'
        Assert ($answer -is [bool] -and -not $answer) 'Schließen'
    }
    Test-That 'Assistent: prüft jede Seite, merkt sich die Auswahl' {
        Initialize-ZtWizard
        $wiz = $script:ZtWiz
        $wiz.IsoRadio.IsChecked = $true
        Step-ZtWizard
        Assert ($script:ZtWizPage -eq 1 -and $wiz.ErrorText.Text) 'Ohne ISO darf es nicht weitergehen'
        # Während der Prüfung geht es weiter, nur das Erstellen wartet.
        $fake = Join-Path $data 'falsch.iso'; 'kein Windows' | Set-Content $fake
        $script:asked = 0
        function Confirm-ZtUnknownIso { $script:asked++; return $script:asked -gt 1 }
        Set-ZtWizardIso $fake
        Assert ($script:ZtWizCheck.Status -eq 'running')
        1..5 | ForEach-Object { Step-ZtWizard }
        Assert ($script:ZtWizPage -eq 6 -and $script:asked -eq 0) 'Während der Prüfung muss es weitergehen'
        Assert (-not $wiz.NextButton.IsEnabled -and [string]$wiz.StatusPanel.Visibility -eq 'Visible' -and $wiz.StatusText.Text) 'Erstellen muss warten'
        Step-ZtWizard
        Assert ($script:ZtWizPage -eq 6 -and -not $script:ZtWizResult -and $wiz.ErrorText.Text) 'Vor Ende der Prüfung erstellt'
        # Falsche ISO: Warnung, Ablehnen führt zu Schritt 1 zurück, Zustimmen geht weiter.
        while ($script:ZtWizCheck.Status -eq 'running') { Start-Sleep -Milliseconds 20; Update-ZtWizardCheck }
        Assert ($script:ZtWizCheck.Status -eq 'unknown' -and $wiz.CheckText.Text -match 'Nicht als Original' -and $wiz.StatusText.Text -match 'NICHT') $wiz.CheckText.Text
        Assert ($wiz.NextButton.IsEnabled -and $wiz.SummaryText.Text -match 'NICHT als Original') 'Zusammenfassung nicht aktualisiert'
        Step-ZtWizard
        Assert ($script:ZtWizPage -eq 1 -and $wiz.ErrorText.Text -and -not $script:ZtWizResult) 'Abgelehnt'
        Step-ZtWizard
        Assert ($script:ZtWizPage -eq 2 -and $script:asked -eq 2) 'Zugestimmt'
        # Schritt 2: Profil
        foreach ($p in @('Minimal', 'minimal'), @('Thorough', 'gruendlich'), @('Recommended', 'empfohlen')) {
            Select-ZtWizardPreset $p[1]
            Assert ($wiz["$($p[0])Radio"].IsChecked -and $wiz.Checks['driver-nvidia'].IsChecked -and $wiz.Checks['driver-amd'].IsChecked) $p[1]
        }
        $wiz.Checks['app-bing'].IsChecked = $false; Update-ZtWizardProfile 'eigene'
        Assert (-not $wiz.RecommendedRadio.IsChecked -and $wiz.PresetHint.Text -eq 'eigene') 'Eigene Auswahl'
        $wiz.Checks['app-bing'].IsChecked = $true; Update-ZtWizardProfile 'eigene'
        Assert $wiz.RecommendedRadio.IsChecked 'Profil nicht wiedererkannt'
        Step-ZtWizard
        $wiz.ComputerBox.Text = 'falsch falsch'; Step-ZtWizard
        Assert ($script:ZtWizPage -eq 3 -and $wiz.ErrorText.Text) 'PC-Name'
        $wiz.ComputerBox.Text = ''; Step-ZtWizard
        $wiz.FixedRadio.IsChecked = $true; Step-ZtWizard
        Assert ($script:ZtWizPage -eq 4 -and $wiz.ErrorText.Text) 'Leerer Name'
        $wiz.AskRadio.IsChecked = $true; Step-ZtWizard
        $wiz.Checks['prog-vlc'].IsChecked = $true; Step-ZtWizard
        Assert ($script:ZtWizPage -eq 6 -and $wiz.SummaryText.Text -match 'VLC' -and $wiz.SummaryText.Text -match 'gefragt') $wiz.SummaryText.Text
        Assert ((Get-ZtWizardSetup).User -eq 'ZtSetup')
        $wiz.EditionBox.SelectedIndex = 2
        Export-ZtWizardChoices
        Initialize-ZtWizard
        Assert ($script:ZtWiz.Checks['prog-vlc'].IsChecked -and $script:ZtWiz.EditionBox.SelectedItem.Tag -eq 'pro' -and $script:ZtWiz.AskRadio.IsChecked) 'Auswahl nicht gemerkt'
        # Auswahl aus 0.6.0 bekommt die Programme von NVIDIA und AMD dazu, eine neuere bleibt, wie sie ist.
        $file = Join-Path $data 'assistent.json'
        foreach ($case in @('', $true), @('"version": 2, ', $false)) {
            [IO.File]::WriteAllText($file, "{ $($case[0])`"askUser`": true, `"actions`": [`"app-bing`"] }")
            Initialize-ZtWizard
            Assert ($script:ZtWiz.Checks['driver-amd'].IsChecked -eq $case[1] -and $script:ZtWiz.Checks['app-bing'].IsChecked) "Übernahme $($case[0])"
        }
        Remove-Item $file
    }
    Test-That 'Eigene Befehle: Fenster prüft die Eingabe, Assistent und Hauptfenster übernehmen sie' {
        Initialize-ZtCommandsWindow -Text 'if (' -Hint 'x'
        $click = { $script:ZtCmd.OkButton.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
        & $click; Assert ($null -eq $script:ZtCmdResult -and $script:ZtCmd.ErrorText.Text) 'Schreibfehler übernommen'
        $script:ZtCmd.CommandBox.Text = "Get-Date`r`nGet-Item ."; & $click
        Assert ($script:ZtCmdResult -eq "Get-Date`r`nGet-Item .")
        Initialize-ZtWizard
        $script:ZtWizCommands = $script:ZtCmdResult
        Assert ((Get-ZtWizardSetup).Commands -eq $script:ZtCmdResult -and (Get-ZtWizardSummary) -match 'Eigene Befehle: 2')
        Export-ZtWizardChoices; Initialize-ZtWizard
        Assert ($script:ZtWizCommands -eq "Get-Date`r`nGet-Item ." -and $script:ZtWiz.CommandsButton.Content -match '2') 'Nicht gemerkt'
        Remove-Item (Join-Path $data 'assistent.json')
        Initialize-ZtWindow
        foreach ($check in $script:ZtUi.Checks.Values) { $check.IsChecked = $false }
        $script:ZtCommands = 'Get-Date'; Update-ZtCount
        Assert $script:ZtUi.StartButton.IsEnabled 'Nur Befehle müssen startbar sein'
        $script:ZtCommands = ''
    }
    Test-That 'Assistent: mehrere Profile speichern, bearbeiten und auf das Medium geben' {
        Initialize-ZtWizard
        $wiz = $script:ZtWiz
        $wiz.IsoRadio.IsChecked = $true; $wiz.IsoBox.Text = 'C:\x.iso'; $script:ZtWizCheck.Status = 'ok'; $script:ZtWizCheck.Text = 'Original'
        $wiz.ProfileCheck.IsChecked = $true; Update-ZtWizardProfiles
        Set-ZtWizardPage 6
        Add-ZtWizardProfile; Assert $wiz.ErrorText.Text 'Ohne Namen'
        Select-ZtWizardPreset 'minimal'; $wiz.ProfileBox.Text = 'Büro'; Add-ZtWizardProfile
        Step-ZtWizard; Assert ($script:ZtWizPage -eq 6 -and $wiz.ErrorText.Text -eq (Get-ZtText 'wizard.needProfiles')) 'Ein Profil reicht nicht'
        Select-ZtWizardPreset 'gruendlich'; $wiz.Checks['prog-vlc'].IsChecked = $true; $wiz.ProfileBox.Text = 'Spiele'; Add-ZtWizardProfile
        Assert ($wiz.ProfileList.Children.Count -eq 2 -and $wiz.SummaryText.Text -match 'Büro, Spiele') $wiz.SummaryText.Text
        Open-ZtWizardProfile 'Büro'
        Assert ($script:ZtWizPage -eq 2 -and $wiz.MinimalRadio.IsChecked -and -not $wiz.Checks['prog-vlc'].IsChecked -and $wiz.ProfileBox.Text -eq 'Büro') 'Bearbeiten'
        Add-ZtWizardProfile; Assert (@($script:ZtWizProfiles).Count -eq 2) 'Gleicher Name muss ersetzen'
        $script:ZtWizDrivers = @{ Hardware = @('realtek-lan'); Ids = @(); Folders = @(); ThisPc = $false }
        $setup = Get-ZtWizardSetup
        New-TestMedia; Add-ZtToMedia -Path $media -Setup $setup -ActionIds (Get-ZtWizardSelection)
        $plan = Read-ZtJson (Join-Path $media 'ZeroTouchWin/unattend.json')
        Assert ((@($plan.profiles).name -join ',') -eq 'Büro,Spiele' -and @($plan.profiles)[1].actions -contains 'prog-vlc') 'Plan auf dem Medium'
        Export-ZtWizardChoices; Initialize-ZtWizard
        Assert ($script:ZtWiz.ProfileCheck.IsChecked -and @($script:ZtWizProfiles).Count -eq 2 -and ($script:ZtWizDrivers.Hardware -join ',') -eq 'realtek-lan') 'Nicht gemerkt'
        $script:ZtWiz.ProfileCheck.IsChecked = $false
        Assert (@((Get-ZtWizardSetup).Profiles).Count -eq 0) 'Ohne Häkchen keine Frage'
        function Show-ZtMessage { $true }
        Remove-ZtWizardProfile 'Büro'; Assert ((@(Get-ZtProfiles).Name -join ',') -eq 'Spiele') 'Löschen'
        Remove-Item (Join-Path $data 'assistent.json'), (Join-Path $data 'profile.json')
    }
    Test-That 'Willkommensfenster mit Profilen: Wahl nötig, Programme und Design folgen dem Profil' {
        $list = @([pscustomobject]@{ name = 'Büro'; actions = @('app-bing') }, [pscustomobject]@{ name = 'Spiele'; actions = @('ui-dunkel', 'ui-links', 'prog-vlc') })
        Initialize-ZtWelcome -ActionIds @() -Profiles $list
        $welcome = $script:ZtWelcome
        $welcome.NameBox.Text = 'Anna'
        Assert-Throws { Read-ZtWelcome } 'Ohne Profil'
        $welcome.ProfileList.Children[1].IsChecked = $true
        Assert ($welcome.Checks.Count -eq 1 -and $welcome.DarkRadio.IsChecked -and $welcome.LeftRadio.IsChecked -and [string]$welcome.ProgramPanel.Visibility -eq 'Visible') 'Spiele'
        $welcome.ProfileList.Children[0].IsChecked = $true
        Assert ($welcome.Checks.Count -eq 0 -and $welcome.LightRadio.IsChecked -and $welcome.CenterRadio.IsChecked -and [string]$welcome.ProgramPanel.Visibility -eq 'Collapsed') 'Büro'
        Assert (((Read-ZtWelcome).Actions -join ',') -eq 'app-bing')
        Initialize-ZtWelcome -ActionIds @() -Profiles $list -ProfileOnly
        Assert-Throws { Read-ZtWelcome } 'Nur Profil, keine Wahl'
        $script:ZtWelcome.ProfileList.Children[1].IsChecked = $true
        Assert (((Read-ZtWelcome).Actions -join ',') -eq 'ui-dunkel,ui-links,prog-vlc' -and [string]$script:ZtWelcome.PersonPanel.Visibility -eq 'Collapsed') 'Nur Profil'
    }
    Test-That 'Hinweis auf neue Version: echte Abfrage bei GitHub, Knopf erscheint nur bei Bedarf' {
        Initialize-ZtWindow
        Show-ZtUpdate ''; Assert ([string]$script:ZtUi.UpdateButton.Visibility -eq 'Collapsed') 'Ohne neue Version'
        Show-ZtUpdate '9.9.9'; Assert ([string]$script:ZtUi.UpdateButton.Visibility -eq 'Visible' -and $script:ZtUi.UpdateButton.Content -match '9\.9\.9') 'Knopf'
        if ($env:GITHUB_ACTIONS) {
            $current = $script:ZtVersion
            try {
                $script:ZtVersion = '0.0.1'
                $check = Start-ZtUpdateCheck; $null = $check.Async.AsyncWaitHandle.WaitOne(30000)
                $found = Receive-ZtUpdateCheck $check
                Write-Host "        Gefunden: $found"
                if (-not $found) { Write-Host "        $(Get-Content $script:ZtLogPath -Tail 1)" }
            }
            finally { $script:ZtVersion = $current }
        }
    }
    Test-That 'Assistent: Stick wird nie ohne Auswahl und Bestätigung gelöscht' {
        Initialize-ZtWizard
        $wiz = $script:ZtWiz
        $wiz.StickRadio.IsChecked = $true
        $stick = [pscustomobject]@{ Number = 9; Title = 'Teststick, 16 GB'; Key = 'k9' }
        Set-ZtStickList @($stick)
        Assert ($wiz.StickBox.Items.Count -eq 1 -and -not $wiz.StickBox.SelectedItem) 'Darf nicht vorausgewählt sein'
        $wiz.IsoBox.Text = 'C:\x.iso'; Step-ZtWizard
        Assert ($script:ZtWizPage -eq 1 -and $wiz.ErrorText.Text -match 'Stick') $wiz.ErrorText.Text
        $wiz.StickBox.SelectedIndex = 0
        Set-ZtStickList @($stick); Assert ($wiz.StickBox.SelectedItem.Tag -eq 'k9') 'Auswahl beim Aktualisieren verloren'
        $script:ZtWizCheck.Status = 'ok'
        # Treiberfenster: Suche, eigene Hardware-ID, Übernahme in den Auftrag
        Initialize-ZtDriverWindow (Get-ZtDefaultDrivers)
        $drv = $script:ZtDrv
        Assert ($drv.Checks['intel-vmd'].IsChecked -and -not $drv.Checks['amd-raid'].IsChecked) 'Vorauswahl'
        $drv.SearchBox.Text = 'ax211'
        Assert ((@($drv.Checks.Keys | Where-Object { [string]$drv.Checks[$_].Visibility -eq 'Visible' }) -join ',') -eq 'intel-wlan') 'Suche AX211'
        $drv.IdBox.Text = 'quatsch'; Assert-Throws { Read-ZtDriverWindow } 'Ungültige Hardware-ID'
        foreach ($check in $drv.Checks.Values) { $check.IsChecked = $false }
        $drv.Checks['realtek-lan'].IsChecked = $true; $drv.IdBox.Text = 'pci\ven_1234&dev_abcd'
        $script:ZtWizDrivers = Read-ZtDriverWindow
        1..5 | ForEach-Object { Step-ZtWizard }
        Assert ($script:ZtWizPage -eq 6 -and $wiz.SummaryText.Text -match 'Teststick.*GELÖSCHT') $wiz.SummaryText.Text
        function Confirm-ZtErase { $false }
        Step-ZtWizard
        Assert (-not $script:ZtWizResult) 'Ohne Bestätigung gestartet'
        function Confirm-ZtErase { $true }
        Step-ZtWizard
        Assert ($script:ZtWizResult.Mode -eq 'stick' -and $script:ZtWizResult.Media.StickKey -eq 'k9' -and $script:ZtWizResult.Media.Path -eq 'C:\x.iso')
        $chosen = $script:ZtWizResult.Media.Drivers
        Assert (($chosen.Hardware -join ',') -eq 'realtek-lan' -and ($chosen.Ids -join ',') -ceq 'PCI\VEN_1234&DEV_ABCD') 'Treiber im Auftrag'
    }
    Test-That 'Willkommensfenster: prüft den Namen und übernimmt die Wünsche' {
        Initialize-ZtWelcome -ActionIds 'app-bing', 'ui-dunkel', 'prog-vlc', 'prog-7zip'
        $welcome = $script:ZtWelcome
        Assert $welcome.DarkRadio.IsChecked 'Vorauswahl'
        Assert-Throws { Read-ZtWelcome } 'Leerer Name'
        $welcome.NameBox.Text = $env:USERNAME
        Assert-Throws { Read-ZtWelcome } 'Vorhandener Name'
        $welcome.NameBox.Text = 'Anna Müller'
        $welcome.LightRadio.IsChecked = $true; $welcome.LeftRadio.IsChecked = $true; $welcome.Checks['prog-7zip'].IsChecked = $false
        $r = Read-ZtWelcome
        Assert ($r.User -eq 'Anna Müller' -and ($r.Actions -join ',') -eq 'app-bing,ui-links,prog-vlc') ($r.Actions -join ',')
    }
    if ($env:GITHUB_ACTIONS) {
        Test-That 'Downloadfenster: Microsofts Seite öffnet sich, Prüfsummen werden gelesen' {
            Initialize-ZtDownload
            $script:ZtDl.Window.Show()
            $end = (Get-Date).AddSeconds(60)
            while (-not $script:ZtDlState.Hashes -and -not $script:ZtDlState.Error -and (Get-Date) -lt $end) {
                $script:ZtDl.Window.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::ContextIdle)
                Start-Sleep -Milliseconds 50
            }
            $learned = if ($script:ZtDlState.Hashes) { @((Read-ZtJson (Join-Path $data 'iso-hashes.json')).isos) } else { @() }
            $title = $script:ZtDlWeb.CoreWebView2.DocumentTitle
            $missing = @($learned | Where-Object { $h = $_.sha256; -not (Read-ZtJson (Join-Path $root 'config/iso-hashes.json')).isos.Where({ $_.sha256 -eq $h }) })
            Write-Host "        Seite: $title, Werte: $($learned.Count), Ausgabe: $(@($learned.release)[0]), nicht in der Liste: $($missing.Count)"
            $script:ZtDl.Window.Close()
            Assert ($title -and -not $script:ZtDlState.Error) $script:ZtDlState.Error
            Assert ($learned.Count -ge 30) 'Keine Prüfsummen gelesen'
        }
        Test-That 'Download läuft bei ausgeblendetem Fenster weiter, danach startet die Prüfung' {
            # Kleiner Server, der die Datei über mehrere Sekunden verteilt.
            $server = [powershell]::Create()
            $null = $server.AddScript({
                $listener = New-Object Net.HttpListener
                $listener.Prefixes.Add('http://localhost:8765/'); $listener.Start()
                try {
                    $response = $listener.GetContext().Response
                    $response.ContentType = 'application/octet-stream'
                    $response.AddHeader('Content-Disposition', 'attachment; filename=test.iso')
                    $response.ContentLength64 = 20MB
                    $block = New-Object byte[] 1MB
                    foreach ($i in 1..20) { $response.OutputStream.Write($block, 0, $block.Length); $response.OutputStream.Flush(); Start-Sleep -Milliseconds 300 }
                    $response.Close()
                }
                finally { $listener.Stop() }
            })
            $async = $server.BeginInvoke()
            $page = $script:ZtDownloadPage
            $script:ZtDownloadPage = 'http://localhost:8765/test.iso'
            function Test-ZtMicrosoftUrl { $true }
            function Read-ZtSavePath { Join-Path $data 'geladen.iso' }
            function Pump { $script:ZtWiz.Window.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::ContextIdle); Start-Sleep -Milliseconds 50 }
            try {
                Initialize-ZtWizard
                $wiz = $script:ZtWiz
                $wiz.IsoRadio.IsChecked = $true
                $wiz.Window.Show()
                # Sicherung, falls das Fenster offen bleibt.
                $guard = New-Object Windows.Threading.DispatcherTimer
                $guard.Interval = [TimeSpan]::FromSeconds(40)
                $guard.Add_Tick({ param($sender) $sender.Stop(); if ($script:ZtDl) { $script:ZtDl.Window.Hide() } })
                $guard.Start()
                Show-ZtDownload -Owner $wiz.Window
                $guard.Stop()
                Assert (Test-ZtDownloadActive) "Kein Download: $($script:ZtDlState.Error)"
                Assert (-not $script:ZtDl.Window.IsVisible) 'Fenster noch offen'
                Set-ZtWizardDownload
                Assert ($script:ZtWizCheck.Status -eq 'downloading' -and -not $wiz.IsoButton.IsEnabled) 'Assistent zeigt keinen Download'
                1..5 | ForEach-Object { Step-ZtWizard }
                Assert ($script:ZtWizPage -eq 6 -and -not $wiz.NextButton.IsEnabled) 'Weiterklicken während des Downloads'
                $end = (Get-Date).AddSeconds(40)
                while ($script:ZtWizCheck.Status -in 'downloading', 'running' -and (Get-Date) -lt $end) { Pump }
                Assert ($script:ZtWizCheck.Status -eq 'unknown') "Stand: $($script:ZtWizCheck.Status) $($wiz.StatusText.Text)"
                Assert ((Get-Item (Join-Path $data 'geladen.iso')).Length -eq 20MB -and $wiz.NextButton.IsEnabled -and $wiz.IsoButton.IsEnabled) 'Datei unvollständig'
            }
            finally {
                $script:ZtDownloadPage = $page
                Stop-ZtDownload
                $script:ZtWiz.Window.Close()
                $null = $server.BeginStop($null, $null)
            }
        }
        Test-That 'Konto anlegen und Hilfskonto löschen (nur auf dem Testserver)' {
            New-ZtUserAccount -Name 'Zt Test'
            Assert (Test-ZtUserExists 'Zt Test')
            Assert (([ADSI]"WinNT://$env:COMPUTERNAME/Zt Test,user").PasswordExpired.Value -eq 0) 'Windows verlangt schon vor dem Ende ein Passwort'
            Assert (@(Get-LocalGroupMember -SID 'S-1-5-32-544' | Where-Object { $_.Name -like '*\Zt Test' }).Count -eq 1) 'Administrator'
            Remove-LocalUser -Name 'Zt Test'
            New-ZtUserAccount -Name $script:ZtSetupAccount
            Disable-ZtSetupAccount -Name $script:ZtSetupAccount
            Remove-ZtSetupAccount -Name $script:ZtSetupAccount
            Assert (-not (Test-ZtUserExists $script:ZtSetupAccount)) 'Hilfskonto noch da'
        }
    }
    Remove-Item "HKCU:\Software\ZeroTouchWinTest_$PID" -Recurse -Force -ErrorAction SilentlyContinue
}
# Die geladenen WebView2-Dateien bleiben bis zum Prozessende gesperrt.
Remove-Item -LiteralPath $data -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "`n$script:passed bestanden, $($script:failures.Count) fehlgeschlagen"
if ($script:failures.Count) { exit 1 }
