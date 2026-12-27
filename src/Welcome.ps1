# Willkommensfenster am neuen PC für die Person, die ihn später benutzt. Bewusst kurz gehalten.

function Initialize-ZtWelcome {
    param([string[]]$ActionIds)
    $script:ZtWelcome = Import-ZtWindow 'Welcome'
    $welcome = $script:ZtWelcome
    $script:ZtWelcomeResult = $null
    $script:ZtWelcomeIds = $ActionIds
    $programs = @(Get-ZtActions | Where-Object { $_.id -like 'prog-*' -and $ActionIds -contains $_.id })
    if ($programs.Count) {
        $welcome.Checks = Add-ZtActionList -Panel $welcome.ProgramList -Actions $programs -Compact
        foreach ($check in $welcome.Checks.Values) { $check.IsChecked = $true }
    }
    else { $welcome.ProgramPanel.Visibility = 'Collapsed' }
    # Das Fenster zeigt gleich, wie das gewählte Design aussieht.
    Set-ZtTheme $welcome.Window 'light'
    $welcome.DarkRadio.Add_Checked({ Set-ZtTheme $script:ZtWelcome.Window 'dark' })
    $welcome.LightRadio.Add_Checked({ Set-ZtTheme $script:ZtWelcome.Window 'light' })
    # Vorbelegt mit dem, was beim Erstellen des Sticks gewählt wurde.
    if ($ActionIds -contains 'ui-dunkel') { $welcome.DarkRadio.IsChecked = $true }
    if ($ActionIds -contains 'ui-links') { $welcome.LeftRadio.IsChecked = $true }
    $welcome.DoneButton.Add_Click({
        try {
            $script:ZtWelcomeResult = Read-ZtWelcome
            $script:ZtWelcome.Window.Close()
        }
        catch { $script:ZtWelcome.ErrorText.Text = $_.Exception.Message }
    })
    $welcome.Window.Add_ContentRendered({ $null = $script:ZtWelcome.NameBox.Focus() })
}

function Read-ZtWelcome {
    $welcome = $script:ZtWelcome
    $name = $welcome.NameBox.Text.Trim()
    if (-not $name) { throw 'Bitte gib deinen Namen ein.' }
    Assert-ZtUserName $name
    if ($name -eq $env:COMPUTERNAME) { throw 'So heißt schon der PC. Bitte wähle einen anderen Namen.' }
    if (Test-ZtUserExists $name) { throw 'Diesen Namen gibt es auf dem PC schon. Bitte wähle einen anderen.' }
    $ids = @($script:ZtWelcomeIds | Where-Object { $_ -notlike 'prog-*' -and $_ -notin 'ui-dunkel', 'ui-links' })
    if ($welcome.DarkRadio.IsChecked) { $ids += 'ui-dunkel' }
    if ($welcome.LeftRadio.IsChecked) { $ids += 'ui-links' }
    $ids += @($welcome.Checks.Keys | Where-Object { $welcome.Checks[$_].IsChecked })
    return [pscustomobject]@{ User = $name; Actions = $ids }
}

function Show-ZtWelcome {
    param([string[]]$ActionIds)
    # Ohne Namen geht es nicht weiter, deshalb kommt das Fenster nach dem Schließen wieder.
    do {
        Initialize-ZtWelcome -ActionIds $ActionIds
        $null = $script:ZtWelcome.Window.ShowDialog()
    } until ($script:ZtWelcomeResult)
    return $script:ZtWelcomeResult
}

function Test-ZtUserExists {
    param([string]$Name)
    return [bool](Get-LocalUser -Name $Name -ErrorAction SilentlyContinue)
}

# Neues Administratorkonto ohne Passwort. Das Passwort verlangt Windows am Ende der Einrichtung.
function New-ZtUserAccount {
    param([string]$Name)
    $user = New-LocalUser -Name $Name -FullName $Name -NoPassword -ErrorAction Stop
    foreach ($sid in 'S-1-5-32-544', 'S-1-5-32-545') { # Administratoren und Benutzer, unabhängig von der Sprache
        Add-LocalGroupMember -SID $sid -Member $user -ErrorAction Stop
    }
}

function Set-ZtAutoLogon {
    param([string]$User)
    $winlogon = 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
    Remove-ZtRegValue -Path $winlogon -Name 'AutoLogonCount'
    foreach ($pair in @('DefaultUserName', $User), @('DefaultDomainName', $env:COMPUTERNAME), @('DefaultPassword', ''), @('AutoAdminLogon', '1')) {
        Set-ZtRegValue -Path $winlogon -Name $pair[0] -Kind String -Value $pair[1]
    }
    # Sonst zeigt Windows dem neuen Konto noch einmal die Datenschutzfragen. Complete-ZtAccount nimmt das zurück.
    Set-ZtRegValue -Path 'HKLM\SOFTWARE\Policies\Microsoft\Windows\OOBE' -Name 'DisablePrivacyExperience' -Kind DWord -Value 1
}

# Das Hilfskonto wird erst gesperrt und später aus dem neuen Konto heraus samt Profil gelöscht.
function Disable-ZtSetupAccount {
    param([string]$Name)
    Disable-LocalUser -Name $Name -ErrorAction Stop
}

function Remove-ZtSetupAccount {
    param([string]$Name)
    if (-not $Name -or $Name -ne $script:ZtSetupAccount -or $Name -eq $env:USERNAME) { return }
    $user = Get-LocalUser -Name $Name -ErrorAction SilentlyContinue
    if (-not $user) { return }
    try {
        $sid = $user.SID.Value
        Get-CimInstance Win32_UserProfile -Filter "SID='$sid'" -ErrorAction Stop | Remove-CimInstance -ErrorAction Stop
        Remove-LocalUser -Name $Name -ErrorAction Stop
        Write-Zt 'Hilfskonto entfernt.' -Level ok
    }
    catch { Write-Zt "Das gesperrte Hilfskonto $Name ließ sich nicht ganz entfernen: $($_.Exception.Message)" -Level warn }
}
