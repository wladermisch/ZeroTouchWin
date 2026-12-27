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
        default { throw "Unbekannte Schrittart: $($Step.type)" }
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
        throw "Windows hat den Wert nicht übernommen: $($Step.path)\$($Step.name)"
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
        if (Test-ZtAppxName -PackageName $protected -Wanted $Step.name) { throw "Geschützte App wird nicht entfernt: $($Step.name)" }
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
    if ($left.Count -gt 0) { throw "App ist noch vorhanden: $($Step.name). $($errors -join ' ')" }
    foreach ($message in $errors) { Write-Zt "$($Step.name): $message" -Level warn }

    Add-ZtBackup ([pscustomobject]@{ type = 'appx'; name = $Step.name })
    return 'ok'
}

function Get-ZtWingetPath {
    $command = Get-Command winget.exe -ErrorAction SilentlyContinue
    if (-not $command) {
        # Kurz nach der ersten Anmeldung ist winget vorhanden, aber oft noch nicht registriert.
        try { Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop } catch { Write-Zt "winget-Registrierung: $($_.Exception.Message)" -Level warn }
        $command = Get-Command winget.exe -ErrorAction SilentlyContinue
    }
    if (-not $command) { throw 'winget fehlt. Bitte im Microsoft Store den „App-Installer“ aktualisieren und erneut starten.' }
    return $command.Source
}

function Invoke-ZtWinget {
    param([string]$Id, [int]$TimeoutMinutes = 20)
    $arguments = "install --id $Id --exact --source winget --silent --accept-source-agreements --accept-package-agreements --disable-interactivity"
    $process = Start-Process -FilePath (Get-ZtWingetPath) -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $null = $process.Handle # Ohne diesen Zugriff bleibt ExitCode in PowerShell 5.1 leer.
    if (-not $process.WaitForExit($TimeoutMinutes * 60000)) {
        try { $process.Kill() } catch { Write-Zt "winget ließ sich nicht beenden: $($_.Exception.Message)" -Level warn }
        throw "Installation nach $TimeoutMinutes Minuten abgebrochen: $Id"
    }
    return $process.ExitCode
}

function Invoke-ZtWingetStep {
    param($Step)
    if ($Step.id -notmatch '^[A-Za-z0-9.+_-]+$') { throw "Ungültige winget-ID: $($Step.id)" }
    $code = Invoke-ZtWinget -Id $Step.id
    switch ($code) {
        0 { return 'ok' }
        -1978334967 { return 'ok' }        # 0x8A150109: fertig nach Neustart
        -1978335189 { return 'unchanged' } # 0x8A15002B: kein Update nötig
        -1978335135 { return 'unchanged' } # 0x8A150061: bereits installiert
        default { throw ('winget meldet Fehler 0x{0:X8} bei {1}' -f $code, $Step.id) }
    }
}
