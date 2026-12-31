# Läuft auf dem neu installierten PC: einmal bei der ersten Anmeldung und danach als
# geplante Aufgabe, bis alles erledigt ist.

$script:ZtTaskName = 'ZeroTouchWin Nachlauf'
$script:ZtMaxResumes = 5

function Test-ZtInternet {
    return [bool](Get-NetConnectionProfile -ErrorAction SilentlyContinue |
        Where-Object { $_.IPv4Connectivity -eq 'Internet' -or $_.IPv6Connectivity -eq 'Internet' })
}

# Öffnet die WLAN-Liste, damit man am neuen PC nicht danach suchen muss.
function Show-ZtNetworks {
    if (-not (Get-NetAdapter -Physical -ErrorAction SilentlyContinue | Where-Object { [string]$_.PhysicalMediaType -like '*802.11*' })) { return }
    try { Start-Process 'ms-availablenetworks:' -ErrorAction Stop } catch { Write-Zt $_.Exception.Message }
}

function Test-ZtNeedsInternet { param([string]$Id) return $Id -match '^(prog|driver)-' }

function Wait-ZtInternet {
    param([int]$Minutes)
    $end = (Get-Date).AddMinutes($Minutes)
    if (-not (Test-ZtInternet)) {
        Write-Zt (Get-ZtText 'first.wait' $Minutes) -Level warn
        Show-ZtNetworks
    }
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
        Write-Zt (Get-ZtText 'first.offline') -Level warn
        return $ActionIds
    }
    $result = Invoke-ZtRun -ActionIds $ActionIds -NoRestorePoint
    return @($result.Results | Where-Object { $_.Status -eq 'failed' } | ForEach-Object { $_.Id })
}

# Ersetzt den Plan vom Medium, sobald am PC gewählt wurde.
function Save-ZtPlan {
    param($Plan, [string]$User, [string]$SetupAccount, [string[]]$Actions)
    $new = [pscustomobject]@{ version = 1; askUser = $false; user = $User; setupAccount = $SetupAccount; officeLanguage = [string]$Plan.officeLanguage; actions = @($Actions | Where-Object { $_ }) }
    [IO.File]::WriteAllText((Join-Path $script:ZtRoot 'unattend.json'), ($new | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    return $new
}

# Fragt Name und Wünsche ab, legt das Konto an und startet neu. Alles Weitere läuft danach
# im neuen Konto, damit Einstellungen und Programme auch wirklich dort landen.
function Invoke-ZtUserSetup {
    param($Plan)
    if (-not (Test-ZtResumeTask)) { Register-ZtResume }
    Write-Zt (Get-ZtText 'first.welcome')
    $answer = Show-ZtWelcome -ActionIds @($Plan.actions) -Profiles @($Plan.profiles | Where-Object { $_ })
    New-ZtUserAccount -Name $answer.User
    $null = Save-ZtPlan -Plan $Plan -User $answer.User -SetupAccount $env:USERNAME -Actions $answer.Actions
    Register-ZtResume -User "$env:COMPUTERNAME\$($answer.User)"
    Set-ZtAutoLogon -User $answer.User
    Disable-ZtSetupAccount -Name $env:USERNAME
    Write-Zt (Get-ZtText 'first.account' $answer.User) -Level ok
    Restart-ZtComputer -Seconds 5
}

# Fester Name, aber mehrere Profile: Dann erscheint nur die Frage nach dem Profil.
function Select-ZtPlanProfile {
    param($Plan)
    # Startet jemand vorher neu, kommt die Frage bei der nächsten Anmeldung wieder.
    if (-not (Test-ZtResumeTask)) { Register-ZtResume }
    Write-Zt (Get-ZtText 'first.profile')
    $answer = Show-ZtWelcome -ActionIds @() -Profiles @($Plan.profiles) -ProfileOnly
    return Save-ZtPlan -Plan $Plan -User $Plan.user -SetupAccount $Plan.setupAccount -Actions $answer.Actions
}

function Invoke-ZtFirstLogon {
    $plan = Read-ZtJson (Join-Path $script:ZtRoot 'unattend.json')
    $script:ZtOfficeLanguage = [string]$plan.officeLanguage
    if ($plan.askUser) { Invoke-ZtUserSetup $plan; return }
    if (@($plan.profiles | Where-Object { $_ }).Count) { $plan = Select-ZtPlanProfile $plan }
    Remove-ZtSetupAccount -Name $plan.setupAccount
    $ids = @($plan.actions)
    $programs = @($ids | Where-Object { (Test-ZtNeedsInternet $_) })
    $settings = @($ids | Where-Object { -not (Test-ZtNeedsInternet $_) })
    # Windows lädt manche Werbe-Apps erst nach der ersten Anmeldung nach, deshalb ein zweiter Durchgang.
    $apps = @($ids | Where-Object { $_ -like 'app-*' })

    # Zuerst vormerken: Stürzt der PC ab oder startet neu, geht es bei der nächsten Anmeldung weiter.
    Set-ZtPending -ActionIds $ids -Attempt 0 -AccountOpen $true
    if (-not (Test-ZtResumeTask)) { Register-ZtResume }
    if ($settings.Count) { $null = Invoke-ZtRun -ActionIds $settings -NoRestorePoint }
    $missing = @(Invoke-ZtPrograms -ActionIds $programs -WaitMinutes 5)

    $rest = @($apps) + @($missing)
    if ($rest.Count) { Set-ZtPending -ActionIds $rest -Attempt 0 } else { Unregister-ZtResume; $script:ZtSetupFinished = $true }
    Complete-ZtAccount
    if (-not $rest.Count) { Invoke-ZtOwnCommands }
    Write-Zt (Get-ZtText 'first.done') -Level ok
    Restart-ZtComputer
}

function Invoke-ZtResume {
    # Ohne vorgemerkte Schritte hat die eigentliche Einrichtung noch gar nicht begonnen.
    if (-not (Test-Path -LiteralPath (Get-ZtPendingPath))) { Invoke-ZtFirstLogon; return }
    $pending = Read-ZtJson (Get-ZtPendingPath)
    $planFile = Join-Path $script:ZtRoot 'unattend.json'
    if (Test-Path -LiteralPath $planFile) { $script:ZtOfficeLanguage = [string](Read-ZtJson $planFile).officeLanguage }
    $attempt = [int]$pending.attempt + 1
    $ids = @($pending.actions)
    # Zähler vorher speichern, sonst liefe ein Absturz endlos weiter.
    Set-ZtPending -ActionIds $ids -Attempt $attempt -AccountOpen ([bool]$pending.accountOpen)

    # Frühere Läufe kamen nicht bis zum Ende (Neustart, Absturz): nicht endlos wiederholen.
    if ($attempt -gt $script:ZtMaxResumes) {
        if ($pending.accountOpen) { Complete-ZtAccount }
        Stop-ZtResume $ids
        return
    }

    $settings = @($ids | Where-Object { -not (Test-ZtNeedsInternet $_) })
    if ($settings.Count) { $null = Invoke-ZtRun -ActionIds $settings -NoRestorePoint }
    $missing = @(Invoke-ZtPrograms -ActionIds @($ids | Where-Object { (Test-ZtNeedsInternet $_) }) -WaitMinutes 10)

    if ($pending.accountOpen) { Complete-ZtAccount }

    if ($missing.Count -eq 0) {
        Unregister-ZtResume
        # Erst jetzt braucht der PC das Programm nicht mehr, siehe Start-ZtCleanup.
        $script:ZtSetupFinished = $true
        Invoke-ZtOwnCommands
        Write-Zt (Get-ZtText 'first.allDone') -Level ok
    }
    elseif ($attempt -ge $script:ZtMaxResumes) { Stop-ZtResume $missing }
    else {
        Set-ZtPending -ActionIds $missing -Attempt $attempt
        Write-Zt (Get-ZtText 'first.open' ($missing -join ', ')) -Level warn
    }
}

# Die Befehle vom Ersteller des Mediums. Die Datei wird vorher gelöscht, damit sie auch dann nur
# einmal laufen, wenn sie den PC selbst neu starten.
function Invoke-ZtOwnCommands {
    $file = Join-Path $script:ZtRoot $script:ZtCommandsName
    if (-not (Test-Path -LiteralPath $file)) { return }
    $text = [IO.File]::ReadAllText($file)
    Remove-Item -LiteralPath $file -Force
    $result = Invoke-ZtRun -ActionIds @() -Commands $text -NoRestorePoint
    # Sonst ginge der Fehler unter "Alles erledigt" unter, und das Fenster schließt gleich.
    if ($result.Failed) {
        Write-Zt (Get-ZtText 'first.commandsFailed' $result.Report) -Level error
        Start-Sleep -Seconds 60
    }
}

function Stop-ZtResume {
    param([string[]]$Missing)
    Unregister-ZtResume
    Invoke-ZtOwnCommands
    Write-Zt (Get-ZtText 'first.gaveUp' ($Missing -join ', ') $script:ZtRoot) -Level error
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
    if ($LASTEXITCODE -ne 0) { Write-Zt (Get-ZtText 'first.maxAge') -Level warn }
    $null = & "$env:SystemRoot\System32\net.exe" user $env:USERNAME /logonpasswordchg:yes
    if ($LASTEXITCODE -ne 0) { Write-Zt (Get-ZtText 'first.setPassword') -Level warn }
}

function Restart-ZtComputer {
    param([int]$Seconds = 30)
    $null = & "$env:SystemRoot\System32\shutdown.exe" /r /t $Seconds
}
