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
