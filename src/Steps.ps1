# Die einzelnen Schrittarten. Jede Funktion gibt 'ok' oder 'unchanged' zurück und
# wirft bei Fehlern eine Ausnahme. Vor jeder umkehrbaren Änderung steht Add-ZtBackup.

# Diese Pakete werden nie entfernt, auch wenn sie versehentlich in der Konfiguration landen.
$script:ZtProtectedApps = @(
    'Microsoft.WindowsStore', 'Microsoft.StorePurchaseApp', 'Microsoft.DesktopAppInstaller',
    'Microsoft.SecHealthUI', 'Microsoft.WindowsTerminal', 'Microsoft.XboxIdentityProvider',
    'Microsoft.Xbox.TCUI', 'Microsoft.GetHelp', 'Microsoft.MicrosoftEdge', 'Microsoft.MicrosoftEdge.Stable',
    'MicrosoftWindows.Client.CBS', 'Microsoft.Windows.ShellExperienceHost', 'Microsoft.Windows.StartMenuExperienceHost'
)

function Invoke-ZtStep {
    param([Parameter(Mandatory)]$Step)
    switch ($Step.type) {
        'registry' { return Invoke-ZtRegistryStep $Step }
        'service' { return Invoke-ZtServiceStep $Step }
        'task' { return Invoke-ZtTaskStep $Step }
        'appx' { return Invoke-ZtAppxStep $Step }
        'winget' { return Invoke-ZtWingetStep $Step }
        'onedrive' { return Invoke-ZtOneDriveStep }
        'hibernate' { return Invoke-ZtHibernateStep }
        'temp' { return Invoke-ZtTempStep }
        'wallpaper' { return Invoke-ZtWallpaperStep }
        'flowlauncher' { return Invoke-ZtFlowLauncherStep }
        'vendor' { return Invoke-ZtVendorStep $Step }
        'office' { return Invoke-ZtOfficeStep }
        default { throw (Get-ZtText 'error.stepType' $Step.type) }
    }
}

function Invoke-ZtRegistryStep {
    param($Step)
    $before = Get-ZtRegValue -Path $Step.path -Name $Step.name
    if (Test-ZtRegEqual -Current $before -Kind $Step.kind -Value $Step.value) { return 'unchanged' }

    Add-ZtBackup ([pscustomobject]@{
        type        = 'registry'
        path        = $Step.path
        name        = $Step.name
        before      = $before
        after       = [pscustomobject]@{ Kind = $Step.kind; Value = $Step.value }
        createdKeys = @(Get-ZtMissingRegKeys $Step.path)
    })
    Set-ZtRegValue -Path $Step.path -Name $Step.name -Kind $Step.kind -Value $Step.value

    $now = Get-ZtRegValue -Path $Step.path -Name $Step.name
    if (-not (Test-ZtRegEqual -Current $now -Kind $Step.kind -Value $Step.value)) {
        throw (Get-ZtText 'error.regRejected' $Step.path $Step.name)
    }
    return 'ok'
}

function Invoke-ZtServiceStep {
    param($Step)
    $service = Get-Service -Name $Step.name -ErrorAction SilentlyContinue
    if (-not $service) { return 'unchanged' }
    $before = [string]$service.StartType
    if ($before -eq $Step.startup) { return 'unchanged' }

    Add-ZtBackup ([pscustomobject]@{ type = 'service'; name = $Step.name; before = $before; after = $Step.startup })
    Set-Service -Name $Step.name -StartupType $Step.startup -ErrorAction Stop
    if ($Step.startup -eq 'Disabled') {
        # Läuft der Dienst noch weiter, ist er spätestens nach dem Neustart aus.
        Stop-Service -Name $Step.name -Force -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
    }
    return 'ok'
}

function Invoke-ZtTaskStep {
    param($Step)
    $task = Get-ScheduledTask -TaskPath $Step.path -TaskName $Step.name -ErrorAction SilentlyContinue
    if (-not $task -or [string]$task.State -eq 'Disabled') { return 'unchanged' }

    Add-ZtBackup ([pscustomobject]@{ type = 'task'; path = $Step.path; name = $Step.name })
    $null = Disable-ScheduledTask -TaskPath $Step.path -TaskName $Step.name -ErrorAction Stop
    return 'ok'
}

# Vollständiger Paketname oder der Teil nach dem Herausgeber, nie nur ein Bruchstück.
function Test-ZtAppxName {
    param([string]$PackageName, [string]$Wanted)
    return $PackageName -match ('(?:^|\.)' + [regex]::Escape($Wanted) + '$')
}

# Ablauf nach Win11Debloat (Remove-AppxApp): erst installierte, dann bereitgestellte Pakete.
function Invoke-ZtAppxStep {
    param($Step)
    foreach ($protected in $script:ZtProtectedApps) {
        if (Test-ZtAppxName -PackageName $protected -Wanted $Step.name) { throw (Get-ZtText 'error.protectedApp' $Step.name) }
    }

    # Die Abfragen dauern mehrere Sekunden, deshalb nur einmal pro Lauf.
    if ($null -eq $script:ZtAppx) {
        $script:ZtAppx = @{
            Installed   = @(Get-AppxPackage -AllUsers -ErrorAction Stop)
            Provisioned = @(Get-AppxProvisionedPackage -Online -ErrorAction Stop)
        }
    }
    $installed = @($script:ZtAppx.Installed | Where-Object { Test-ZtAppxName -PackageName $_.Name -Wanted $Step.name })
    $provisioned = @($script:ZtAppx.Provisioned | Where-Object { Test-ZtAppxName -PackageName $_.DisplayName -Wanted $Step.name })
    if ($installed.Count -eq 0 -and $provisioned.Count -eq 0) { return 'unchanged' }

    $errors = @()
    foreach ($package in $installed) {
        try { $null = Remove-AppxPackage -Package $package.PackageFullName -AllUsers -ErrorAction Stop }
        catch { $errors += $_.Exception.Message }
    }
    foreach ($package in $provisioned) {
        try { $null = Remove-AppxProvisionedPackage -Online -AllUsers -PackageName $package.PackageName -ErrorAction Stop }
        catch { $errors += $_.Exception.Message }
    }

    # Windows meldet teils Fehler, obwohl die App weg ist. Entscheidend ist der Zustand danach.
    $left = @(Get-AppxPackage -ErrorAction Stop | Where-Object { Test-ZtAppxName -PackageName $_.Name -Wanted $Step.name })
    if ($provisioned.Count -gt 0) {
        $left += @(Get-AppxProvisionedPackage -Online -ErrorAction Stop | Where-Object { Test-ZtAppxName -PackageName $_.DisplayName -Wanted $Step.name })
    }
    if ($left.Count -gt 0) { throw (Get-ZtText 'error.appLeft' $Step.name ($errors -join ' ')) }
    foreach ($message in $errors) { Write-Zt "$($Step.name): $message" -Level warn }

    Add-ZtBackup ([pscustomobject]@{ type = 'appx'; name = $Step.name })
    return 'ok'
}

function Get-ZtWingetPath {
    $command = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $command) {
        # Kurz nach der ersten Anmeldung ist winget vorhanden, aber oft noch nicht registriert.
        try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { Write-Zt (Get-ZtText 'winget.register' $_.Exception.Message) -Level warn }
        $command = Get-Command winget.exe -ErrorAction SilentlyContinue
    }
    if (-not $command) { throw (Get-ZtText 'winget.missing') }
    return $command.Source
}

function Invoke-ZtWinget {
    param([string]$Id, [int]$TimeoutMinutes = 20)
    $arguments = "install --id $Id --exact --source winget --silent --accept-source-agreements --accept-package-agreements --disable-interactivity"
    $process = Start-Process -FilePath (Get-ZtWingetPath) -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $null = $process.Handle # Ohne diesen Zugriff bleibt ExitCode in PowerShell 5.1 leer.
    if (-not $process.WaitForExit($TimeoutMinutes * 60000)) {
        try { $process.Kill() } catch { Write-Zt (Get-ZtText 'winget.noStop' $_.Exception.Message) -Level warn }
        throw (Get-ZtText 'winget.timeout' $TimeoutMinutes $Id)
    }
    return $process.ExitCode
}

function Invoke-ZtWingetStep {
    param($Step)
    if ($Step.id -notmatch '^[A-Za-z0-9.+_-]+$') { throw (Get-ZtText 'winget.badId' $Step.id) }
    $code = Invoke-ZtWinget -Id $Step.id
    switch ($code) {
        0 { return 'ok' }
        -1978334967 { return 'ok' }        # 0x8A150109: fertig nach Neustart
        -1978335189 { return 'unchanged' } # 0x8A15002B: kein Update nötig
        -1978335135 { return 'unchanged' } # 0x8A150061: bereits installiert
        default { throw (Get-ZtText 'winget.error' $code $Step.id) }
    }
}

# Läuft vor der Installation von Flow Launcher, denn der liest die Datei nur beim Start.
# Zahlen statt Namen: So speichert Flow Launcher die Auswahl selbst (1 = Everything).
function Invoke-ZtFlowLauncherStep {
    $folder = Join-Path $env:APPDATA 'FlowLauncher\Settings\Plugins\Flow.Launcher.Plugin.Explorer'
    $file = Join-Path $folder 'Settings.json'
    if (Test-Path -LiteralPath $file) { return 'unchanged' } # Vorhandene Einstellungen gehören dem Nutzer.
    $null = New-Item -ItemType Directory -Force -Path $folder -ErrorAction Stop
    [IO.File]::WriteAllText($file, '{"IndexSearchEngine":1,"PathEnumerationEngine":1}', (New-Object Text.UTF8Encoding $false))
    return 'ok'
}

# --- Programme der Grafikkartenhersteller ------------------------------------------

# Beide gibt es nicht in winget. Die Adresse steht deshalb auf der Downloadseite des Herstellers,
# und gestartet wird nur, was der Hersteller selbst signiert hat.
$script:ZtVendors = @{
    nvidia = @{
        Name = 'NVIDIA App'; Installed = '^NVIDIA App\b'; Page = 'https://www.nvidia.com/en-us/software/nvidia-app/'; Signer = 'O=NVIDIA Corporation'
        Link = 'https://us\.download\.nvidia\.com/nvapp/client/[\d.]+/{0}/NVIDIA_app_v[\d.]+_{0}\.exe'; Arguments = '-s -noreboot -noeula -nofinish'
    }
    amd    = @{
        Name = 'AMD Software'; Installed = '^AMD (Software|Chipset Software)'; Page = 'https://www.amd.com/en/support/download/drivers.html'; Signer = 'O="?Advanced Micro Devices'
        Link = 'https://drivers\.amd\.com/drivers/installer/[\w./-]+minimalsetup[\w.-]+_web\.exe'; Arguments = '-INSTALL'
    }
}

# Funktioniert auch ohne Treiber: Dann meldet Windows das Gerät nur über seine PCI-Klasse (03 = Grafik).
function Test-ZtVendorHardware {
    param([string]$Vendor)
    $devices = @(Get-CimInstance Win32_PnPEntity -ErrorAction Stop | Where-Object { $_.PNPDeviceID -like 'PCI\*' })
    $graphics = @($devices | Where-Object { $_.PNPClass -eq 'Display' -or @($_.CompatibleID) -match '^PCI\\CC_03' })
    if ($Vendor -eq 'nvidia') { return @($graphics | Where-Object { $_.PNPDeviceID -like 'PCI\VEN_10DE*' }).Count -gt 0 }
    # AMD: Radeon oder ein Ryzen-Mainboard. In einer VM meldet sich zwar die CPU, aber kein Chipsatz.
    return @($graphics | Where-Object { $_.PNPDeviceID -like 'PCI\VEN_1002*' }).Count -gt 0 -or @($devices | Where-Object { $_.PNPDeviceID -like 'PCI\VEN_1022*' }).Count -gt 0
}

function Test-ZtVendorInstalled {
    param([string]$Vendor)
    $entries = @(Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue)
    return @($entries | Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -match $script:ZtVendors[$Vendor].Installed }).Count -gt 0
}

function Save-ZtVendorSetup {
    param([string]$Vendor)
    $ProgressPreference = 'SilentlyContinue'
    $info = $script:ZtVendors[$Vendor]
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $page = [string](Invoke-WebRequest -Uri $info.Page -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop).Content
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    $link = [regex]::Match($page, $info.Link.Replace('{0}', $arch)).Value
    if (-not $link) { throw (Get-ZtText 'vendor.noLink' $info.Name $info.Page) }
    $file = Join-Path $script:ZtDataDir ([IO.Path]::GetFileName(([Uri]$link).LocalPath))
    # AMD gibt die Datei nur heraus, wenn man von der eigenen Downloadseite kommt.
    Invoke-WebRequest -Uri $link -OutFile $file -Headers @{ Referer = $info.Page } -UseBasicParsing -TimeoutSec 1800 -ErrorAction Stop
    $signature = Get-AuthenticodeSignature -LiteralPath $file
    if ([string]$signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch $info.Signer) {
        Remove-Item -LiteralPath $file -Force
        throw (Get-ZtText 'vendor.unsigned' $info.Name)
    }
    return $file
}

$script:ZtVendorPause = 20
function Get-ZtVendorManualPath { param([string]$Name) return Join-Path ([Environment]::GetFolderPath('CommonDesktopDirectory')) "$Name Setup.exe" }

function Invoke-ZtVendorStep {
    param($Step, [int]$TimeoutMinutes = 15)
    $info = $script:ZtVendors[[string]$Step.vendor]
    if (-not (Test-ZtVendorHardware $Step.vendor) -or (Test-ZtVendorInstalled $Step.vendor)) { return 'unchanged' }
    # Das Programm liegt schon auf dem Desktop: Ab hier entscheidet der Nutzer.
    $manual = Get-ZtVendorManualPath $info.Name
    if (Test-Path -LiteralPath $manual) { return 'unchanged' }

    $file = Save-ZtVendorSetup $Step.vendor
    $end = (Get-Date).AddMinutes($TimeoutMinutes)
    $process = Start-Process -FilePath $file -ArgumentList $info.Arguments -PassThru
    $null = $process.WaitForExit($TimeoutMinutes * 60000)
    # Das AMD-Programm entpackt sich und übergibt an ein zweites, das einen Moment zum Starten braucht.
    if ($Step.vendor -eq 'amd') { Start-Sleep -Seconds $script:ZtVendorPause }
    while ((Get-Date) -lt $end -and (Get-Process AMDSoftwareInstaller, ATISetup, InstallManagerApp -ErrorAction SilentlyContinue)) { Start-Sleep -Seconds 5 }
    if (Test-ZtVendorInstalled $Step.vendor) {
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        return 'ok'
    }
    Copy-Item -LiteralPath $file -Destination $manual -ErrorAction Stop
    Write-Zt (Get-ZtText 'vendor.manual' $info.Name) -Level warn
    return 'ok'
}

# --- Microsoft Office -----------------------------------------------------------

# Der Online-Installer von Microsoft für Microsoft 365 Apps. Er installiert ohne Rückfragen, zeigt aber ein Fenster.
$script:ZtOfficeUrl = 'https://c2rsetup.officeapps.live.com/c2r/download.aspx?ProductreleaseID=O365AppsBasicRetail&platform=x64&language={0}&version=O16GA'
$script:ZtOfficePoll = 10
# Sprachen, in denen es Office gibt. Leer bedeutet: wie Windows an dem PC, auf dem installiert wird.
$script:ZtOfficeLanguages = -split 'ar-sa bg-bg cs-cz da-dk de-de el-gr en-gb en-us es-es es-mx et-ee fi-fi fr-ca fr-fr he-il hi-in hr-hr hu-hu id-id it-it ja-jp kk-kz ko-kr lt-lt lv-lv ms-my nb-no nl-nl pl-pl pt-br pt-pt ro-ro ru-ru sk-sk sl-si sr-latn-rs sv-se th-th tr-tr uk-ua vi-vn zh-cn zh-tw'
$script:ZtOfficeLanguage = ''

# Gewählte Sprache, sonst die von Windows. Gibt es die Region nicht, eine andere derselben Sprache (de-AT wird de-de).
function Resolve-ZtOfficeLanguage {
    param([string]$Chosen, [string]$System = [Globalization.CultureInfo]::CurrentUICulture.Name)
    foreach ($code in $Chosen, $System) {
        if ($code -and $script:ZtOfficeLanguages -contains $code) { return $code.ToLower() }
    }
    $prefix = ($System -split '-')[0]
    # Bei mehreren Regionen die übliche zuerst.
    foreach ($code in "$prefix-$prefix", 'en-us', 'pt-br', 'sv-se', 'zh-cn') {
        if (($code -split '-')[0] -eq $prefix -and $script:ZtOfficeLanguages -contains $code) { return $code }
    }
    $same = @($script:ZtOfficeLanguages | Where-Object { ($_ -split '-')[0] -eq $prefix })
    if ($same.Count) { return $same[0] }
    return 'en-us'
}

# Füllt eine Sprachauswahl. Vorausgewählt ist „wie Windows“.
function Initialize-ZtOfficeBox {
    param($Box, [string]$AutoText, [string]$Chosen)
    Add-ZtComboItem -Box $Box -Text $AutoText -Tag ''
    $languages = $script:ZtOfficeLanguages | ForEach-Object { [pscustomobject]@{ Code = $_; Name = [Globalization.CultureInfo]::GetCultureInfo($_).NativeName } } | Sort-Object Name
    foreach ($language in $languages) { Add-ZtComboItem -Box $Box -Text $language.Name -Tag $language.Code }
    Select-ZtOfficeBox $Box $Chosen
}

function Select-ZtOfficeBox {
    param($Box, [string]$Code)
    $Box.SelectedIndex = 0
    foreach ($item in $Box.Items) { if ($item.Tag -eq $Code) { $Box.SelectedItem = $item } }
}

$script:ZtOfficeConfig = 'HKLM\SOFTWARE\Microsoft\Office\ClickToRun\Configuration'

# Fertig ist Office erst, wenn Word da ist und ClickToRun nichts mehr ausführt. Die Programme liegen schon vorher auf der Platte.
function Test-ZtOfficeInstalled {
    $path = Get-ZtRegValue -Path $script:ZtOfficeConfig -Name 'InstallationPath'
    if (-not $path.Exists -or -not (Test-Path -LiteralPath (Join-Path $path.Value 'root\Office16\WINWORD.EXE'))) { return $false }
    $running = Get-ZtRegValue -Path 'HKLM\SOFTWARE\Microsoft\Office\ClickToRun' -Name 'ExecutingScenario'
    return -not ($running.Exists -and $running.Value)
}

# Lässt sich der Installer in der Sprache nicht laden, kommt der englische.
function Save-ZtOfficeSetup {
    param([string]$Language = (Resolve-ZtOfficeLanguage $script:ZtOfficeLanguage))
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $file = Join-Path $script:ZtDataDir 'OfficeSetup.exe'
    foreach ($code in @($Language.ToLower(), 'en-us') | Select-Object -Unique) {
        # Bei unbekannter Sprache kommt ein Fehler oder eine Datei ohne Signatur.
        try {
            Invoke-WebRequest -Uri ($script:ZtOfficeUrl -f $code) -OutFile $file -UseBasicParsing -TimeoutSec 600 -ErrorAction Stop
            $signature = Get-AuthenticodeSignature -LiteralPath $file
            if ([string]$signature.Status -eq 'Valid' -and $signature.SignerCertificate.Subject -match 'O=Microsoft Corporation') { return $file }
            $problem = Get-ZtText 'vendor.unsigned' 'Microsoft Office'
        }
        catch { $problem = $_.Exception.Message }
        Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
        Write-Zt "Office ($code): $problem" -Level warn
    }
    throw $problem
}

function Invoke-ZtOfficeStep {
    param([double]$TimeoutMinutes = 45)
    # Auch ein vorinstalliertes Office bleibt, wie es ist.
    if (Test-ZtOfficeInstalled) { return 'unchanged' }
    $file = Save-ZtOfficeSetup
    $process = Start-Process -FilePath $file -PassThru
    $null = $process.Handle
    $watch = [Diagnostics.Stopwatch]::StartNew()
    # Nicht auf das Ende des Programms warten: Sein Fenster bleibt am Schluss offen.
    while (-not (Test-ZtOfficeInstalled)) {
        if ($watch.Elapsed.TotalMinutes -ge $TimeoutMinutes) { throw (Get-ZtText 'office.timeout' $TimeoutMinutes) }
        if ($script:ZtSync -and $script:ZtSync.Cancel) { throw (Get-ZtText 'office.cancelled') }
        Start-Sleep -Seconds $script:ZtOfficePoll
    }
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
    return 'ok'
}

# --- OneDrive ---------------------------------------------------------------

function Test-ZtOneDriveInUse {
    return [bool](Get-ChildItem 'HKCU:\Software\Microsoft\OneDrive\Accounts' -ErrorAction SilentlyContinue |
        Where-Object { $_.GetValue('UserFolder') })
}

function Test-ZtOneDriveInstalled {
    foreach ($file in "$env:LOCALAPPDATA\Microsoft\OneDrive\OneDrive.exe", "$env:ProgramFiles\Microsoft OneDrive\OneDrive.exe", "${env:ProgramFiles(x86)}\Microsoft OneDrive\OneDrive.exe") {
        if (Test-Path -LiteralPath $file) { return $true }
    }
    return $false
}

# Deinstallationsbefehle, wie sie OneDrive selbst in Windows einträgt.
function Get-ZtOneDriveUninstaller {
    foreach ($root in 'HKCU:\Software', 'HKLM:\SOFTWARE', 'HKLM:\SOFTWARE\WOW6432Node') {
        $entry = Get-ItemProperty "$root\Microsoft\Windows\CurrentVersion\Uninstall\OneDriveSetup.exe" -ErrorAction SilentlyContinue
        if ($entry -and $entry.UninstallString -match '^\s*"?([^"]+?\.exe)"?\s*(.*)$') {
            [pscustomobject]@{ File = $Matches[1]; Arguments = $Matches[2].Trim() }
        }
    }
}

function Invoke-ZtOneDriveStep {
    if (Test-ZtOneDriveInUse) {
        throw (Get-ZtText 'onedrive.inUse')
    }
    # Windows richtet OneDrive erst bei der ersten Anmeldung ein. Ohne diesen Eintrag käme es wieder.
    $run = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Run'
    $planned = (Get-ZtRegValue -Path $run -Name 'OneDriveSetup').Exists
    if ($planned) { Remove-ZtRegValue -Path $run -Name 'OneDriveSetup' }
    Get-Process OneDriveSetup -ErrorAction SilentlyContinue | Wait-Process -Timeout 180 -ErrorAction SilentlyContinue
    if (-not (Test-ZtOneDriveInstalled)) { return $(if ($planned) { 'ok' } else { 'unchanged' }) }

    Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    foreach ($uninstaller in @(Get-ZtOneDriveUninstaller)) {
        # Das Programm liegt teils im Benutzerordner und läuft hier mit Adminrechten.
        $signature = Get-AuthenticodeSignature -LiteralPath $uninstaller.File -ErrorAction Stop
        if ([string]$signature.Status -ne 'Valid' -or $signature.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') {
            throw (Get-ZtText 'onedrive.unsigned' $uninstaller.File)
        }
        $process = Start-Process -FilePath $uninstaller.File -ArgumentList $uninstaller.Arguments -WindowStyle Hidden -PassThru
        if (-not $process.WaitForExit(300000)) { throw (Get-ZtText 'onedrive.timeout') }
    }
    for ($i = 0; $i -lt 30 -and (Test-ZtOneDriveInstalled); $i++) { Start-Sleep -Seconds 1 }
    if (Test-ZtOneDriveInstalled) { throw (Get-ZtText 'onedrive.failed') }
    return 'ok'
}

# --- System -----------------------------------------------------------------

function Test-ZtBattery { return [bool](Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue) }

function Set-ZtHibernate {
    param([bool]$On)
    $null = & "$env:SystemRoot\System32\powercfg.exe" /hibernate $(if ($On) { 'on' } else { 'off' })
    if ($LASTEXITCODE -ne 0) { throw (Get-ZtText 'hibernate.error' $LASTEXITCODE) }
}

function Invoke-ZtHibernateStep {
    if (Test-ZtBattery) { Write-Zt "    $(Get-ZtText 'hibernate.battery')"; return 'unchanged' }
    $before = Get-ZtRegValue -Path 'HKLM\SYSTEM\CurrentControlSet\Control\Power' -Name 'HibernateEnabled'
    # Fehlt der Wert, unterstützt das Gerät den Ruhezustand nicht, etwa eine VM.
    if (-not $before.Exists -or $before.Value -eq 0) { return 'unchanged' }
    Add-ZtBackup ([pscustomobject]@{ type = 'hibernate'; name = (Get-ZtText 'hibernate.name') })
    Set-ZtHibernate $false
    return 'ok'
}

function Get-ZtTempFolders { return @([IO.Path]::GetTempPath(), "$env:SystemRoot\Temp") }

function Invoke-ZtTempStep {
    $limit = (Get-Date).AddHours(-24)
    $removed = 0
    foreach ($folder in Get-ZtTempFolders) {
        foreach ($item in @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)) {
            # Verknüpfte Ordner zeigen woanders hin, deren Inhalt gehört nicht zu Temp.
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($item.LastWriteTime -gt $limit) { continue }
            if ($item.PSIsContainer -and (Get-ChildItem -LiteralPath $item.FullName -Recurse -Force -ErrorAction SilentlyContinue |
                    Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.LastWriteTime -gt $limit } | Select-Object -First 1)) { continue }
            # .NET folgt Verknüpfungen beim Löschen nicht, Remove-Item in PowerShell 5.1 unter Umständen schon.
            try {
                if (-not $item.PSIsContainer) { [IO.File]::Delete($item.FullName) }
                else {
                    # .NET Framework löst enthaltene Verknüpfungen, meldet dabei aber einen Fehler. Danach klappt es.
                    try { [IO.Directory]::Delete($item.FullName, $true) }
                    catch [IO.IOException] { [IO.Directory]::Delete($item.FullName, $true) }
                }
                $removed++
            }
            catch { continue } # In Benutzung oder geschützt: bleibt einfach liegen.
        }
    }
    Write-Zt "    $(Get-ZtText 'temp.removed' $removed)"
    return $(if ($removed) { 'ok' } else { 'unchanged' })
}

function Set-ZtWallpaper {
    param([string]$File)
    if (-not ('Zt.Desktop' -as [type])) {
        Add-Type -Namespace Zt -Name Desktop -MemberDefinition '[DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] public static extern bool SystemParametersInfo(uint action, uint param, string value, uint flags);'
    }
    if (-not [Zt.Desktop]::SystemParametersInfo(20, 0, $File, 3)) { throw (Get-ZtText 'wallpaper.failed') }
}

# Nur wenn der Desktop gerade Blickpunkt zeigt. Ein eigenes Bild bleibt.
function Invoke-ZtWallpaperStep {
    $path = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Explorer\Wallpapers'
    $before = Get-ZtRegValue -Path $path -Name 'BackgroundType'
    if (-not $before.Exists -or $before.Value -ne 3) { return 'unchanged' }
    $light = Get-ZtRegValue -Path 'HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name 'SystemUsesLightTheme'
    $file = "$env:SystemRoot\Web\Wallpaper\Windows\$(if ($light.Exists -and $light.Value -eq 0) { 'img19.jpg' } else { 'img0.jpg' })"
    if (-not (Test-Path -LiteralPath $file)) { $file = "$env:SystemRoot\Web\Wallpaper\Windows\img0.jpg" }
    Set-ZtWallpaper $file
    # Bewusst nach dem Setzen gesichert: Erst dann gibt es etwas zurückzunehmen.
    Add-ZtBackup ([pscustomobject]@{
        type = 'registry'; path = $path; name = 'BackgroundType'; before = $before
        after = [pscustomobject]@{ Kind = 'DWord'; Value = 0 }; createdKeys = @()
    })
    Set-ZtRegValue -Path $path -Name 'BackgroundType' -Kind DWord -Value 0
    return 'ok'
}
