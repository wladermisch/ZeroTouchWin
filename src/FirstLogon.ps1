# Läuft auf dem neu installierten PC: einmal bei der ersten Anmeldung und danach als
# geplante Aufgabe, bis alles erledigt ist.

$script:ZtTaskName = 'ZeroTouchWin Nachlauf'
$script:ZtMaxResumes = 5

function Test-ZtInternet {
    return [bool](Get-NetConnectionProfile -ErrorAction SilentlyContinue |
        Where-Object { $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet' })
}

function Wait-ZtInternet {
    param([int]$Minutes)
    $end = (Get-Date).AddMinutes($Minutes)
    if (-not (Test-ZtInternet)) { Write-Zt "Kein Internet. Warte bis zu $Minutes Minuten, bitte LAN-Kabel anschließen oder WLAN verbinden ..." -Level warn }
    while (-not (Test-ZtInternet)) {
        if ((Get-Date) -ge $end) { return $false }
        Start-Sleep -Seconds 5
    }
    return $true
}

function Get-ZtPendingPath { return Join-Path $script:ZtRoot 'pending.json' }

function Set-ZtPending {
    param([string[]]$ActionIds, [int]$Attempt, [bool]$AccountOpen = $false)
    $json = [pscustomobject]@{ attempt = $Attempt; accountOpen = $AccountOpen; actions = @($ActionIds) } | ConvertTo-Json
    [IO.File]::WriteAllText((Get-ZtPendingPath), $json, (New-Object Text.UTF8Encoding $false))
}

function Test-ZtResumeTask { return [bool](Get-ScheduledTask -TaskName $script:ZtTaskName -ErrorAction SilentlyContinue) }

function Register-ZtResume {
    param([string]$User = [Security.Principal.WindowsIdentity]::GetCurrent().Name)
    $action = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -File `"$(Join-Path $script:ZtRoot 'ZeroTouchWin.ps1')`" -Resume"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3)
    $null = Register-ScheduledTask -TaskName $script:ZtTaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force -ErrorAction Stop
}

function Unregister-ZtResume {
    Unregister-ScheduledTask -TaskName $script:ZtTaskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath (Get-ZtPendingPath) -Force -ErrorAction SilentlyContinue
}

# Führt Programme nur mit Internet aus und gibt die IDs zurück, die noch fehlen.
function Invoke-ZtPrograms {
    param([string[]]$ActionIds, [int]$WaitMinutes)
    if (-not $ActionIds) { return @() }
    if (-not (Wait-ZtInternet -Minutes $WaitMinutes)) {
        Write-Zt 'Weiterhin kein Internet. Die Programme folgen bei der nächsten Anmeldung.' -Level warn
        return $ActionIds
    }
    $result = Invoke-ZtRun -ActionIds $ActionIds -NoRestorePoint
    return @($result.Results | Where-Object { $_.Status -eq 'failed' } | ForEach-Object { $_.Id })
}

# Fragt Name und Wünsche ab, legt das Konto an und startet neu. Alles Weitere läuft danach
# im neuen Konto, damit Einstellungen und Programme auch wirklich dort landen.
function Invoke-ZtUserSetup {
    param($Plan)
    if (-not (Test-ZtResumeTask)) { Register-ZtResume }
    Write-Zt 'Warte auf Angaben im Willkommensfenster ...'
    $answer = Show-ZtWelcome -ActionIds @($Plan.actions)
    New-ZtUserAccount -Name $answer.User
    $json = [pscustomobject]@{ version = 1; askUser = $false; user = $answer.User; setupAccount = $env:USERNAME; actions = @($answer.Actions) } | ConvertTo-Json
    [IO.File]::WriteAllText((Join-Path $script:ZtRoot 'unattend.json'), $json, (New-Object Text.UTF8Encoding $false))
    Register-ZtResume -User "$env:COMPUTERNAME\$($answer.User)"
    Set-ZtAutoLogon -User $answer.User
    Disable-ZtSetupAccount -Name $env:USERNAME
    Write-Zt "Konto $($answer.User) ist angelegt. Kurzer Neustart, danach geht es von selbst weiter." -Level ok
    Restart-ZtComputer -Seconds 5
}

function Invoke-ZtFirstLogon {
    $plan = Read-ZtJson (Join-Path $script:ZtRoot 'unattend.json')
    if ($plan.askUser) { Invoke-ZtUserSetup $plan; return }
    Remove-ZtSetupAccount -Name $plan.setupAccount
    $ids = @($plan.actions)
    $programs = @($ids | Where-Object { $_ -like 'prog-*' })
    $settings = @($ids | Where-Object { $_ -notlike 'prog-*' })
    # Windows lädt manche Werbe-Apps erst nach der ersten Anmeldung nach, deshalb ein zweiter Durchgang.
    $apps = @($ids | Where-Object { $_ -like 'app-*' })

    # Zuerst vormerken: Stürzt der PC ab oder startet neu, geht es bei der nächsten Anmeldung weiter.
    Set-ZtPending -ActionIds $ids -Attempt 0 -AccountOpen $true
    if (-not (Test-ZtResumeTask)) { Register-ZtResume }
    if ($settings.Count) { $null = Invoke-ZtRun -ActionIds $settings -NoRestorePoint }
    $missing = @(Invoke-ZtPrograms -ActionIds $programs -WaitMinutes 5)

    $rest = @($apps) + @($missing)
    if ($rest.Count) { Set-ZtPending -ActionIds $rest -Attempt 0 } else { Unregister-ZtResume }
    Complete-ZtAccount
    Write-Zt 'Einrichtung abgeschlossen. Der PC startet in 30 Sekunden neu. Danach legst du dein Passwort fest.' -Level ok
    Restart-ZtComputer
}

function Invoke-ZtResume {
    # Ohne vorgemerkte Schritte hat die eigentliche Einrichtung noch gar nicht begonnen.
    if (-not (Test-Path -LiteralPath (Get-ZtPendingPath))) { Invoke-ZtFirstLogon; return }
    $pending = Read-ZtJson (Get-ZtPendingPath)
    $attempt = [int]$pending.attempt + 1
    $ids = @($pending.actions)
    # Zähler vorher speichern, sonst liefe ein Absturz endlos weiter.
    Set-ZtPending -ActionIds $ids -Attempt $attempt -AccountOpen ([bool]$pending.accountOpen)

    $settings = @($ids | Where-Object { $_ -notlike 'prog-*' })
    if ($settings.Count) { $null = Invoke-ZtRun -ActionIds $settings -NoRestorePoint }
    $missing = @(Invoke-ZtPrograms -ActionIds @($ids | Where-Object { $_ -like 'prog-*' }) -WaitMinutes 10)

    if ($pending.accountOpen) { Complete-ZtAccount }

    if ($missing.Count -eq 0) {
        Unregister-ZtResume
        Write-Zt 'Alles erledigt. Viel Spaß mit dem neuen PC.' -Level ok
    }
    elseif ($attempt -ge $script:ZtMaxResumes) {
        Unregister-ZtResume
        Write-Zt "Diese Programme ließen sich nicht installieren: $($missing -join ', '). Du kannst sie über Start.bat in $($script:ZtRoot) erneut wählen." -Level error
    }
    else {
        Set-ZtPending -ActionIds $missing -Attempt $attempt
        Write-Zt "Noch offen: $($missing -join ', '). Nächster Versuch bei der nächsten Anmeldung." -Level warn
    }
}

# Das Konto entsteht ohne Passwort. Bei der nächsten Anmeldung verlangt Windows ein neues,
# so steht nie ein Passwort lesbar auf dem Stick.
function Complete-ZtAccount {
    $winlogon = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    Set-ZtRegValue -Path $winlogon -Name 'AutoAdminLogon' -Kind String -Value '0'
    Remove-ZtRegValue -Path $winlogon -Name 'AutoLogonCount'
    Remove-ZtRegValue -Path $winlogon -Name 'DefaultPassword'
    Remove-ZtRegValue -Path 'HKLM\SOFTWARE\Policies\Microsoft\Windows\OOBE' -Name 'DisablePrivacyExperience'
    # Von der Antwortdatei angelegte Konten müssten ihr Passwort sonst alle 42 Tage ändern.
    $null = & "$env:SystemRoot\System32\net.exe" accounts /maxpwage:unlimited
    if ($LASTEXITCODE -ne 0) { Write-Zt 'Der Ablauf des Passworts ließ sich nicht abschalten.' -Level warn }
    $null = & "$env:SystemRoot\System32\net.exe" user $env:USERNAME /logonpasswordchg:yes
    if ($LASTEXITCODE -ne 0) { Write-Zt 'Bitte lege in den Einstellungen selbst ein Passwort fest.' -Level warn }
}

function Restart-ZtComputer {
    param([int]$Seconds = 30)
    $null = & "$env:SystemRoot\System32\shutdown.exe" /r /t $Seconds
}
