# Willkommensfenster am neuen PC für die Person, die ihn später benutzt. Bewusst kurz gehalten.

function Initialize-ZtWelcome {
    param([string[]]$ActionIds, [object[]]$Profiles = @(), [switch]$ProfileOnly)
    $script:ZtWelcome = Import-ZtWindow 'Welcome'
    $welcome = $script:ZtWelcome
    $script:ZtWelcomeResult = $null
    $script:ZtWelcomeProfiles = $Profiles
    $script:ZtWelcomeProfileOnly = [bool]$ProfileOnly
    $script:ZtWelcomeIds = $null
    # Das Fenster zeigt gleich, wie das gewählte Design aussieht.
    Set-ZtTheme $welcome.Window 'light'
    $welcome.DarkRadio.Add_Checked({ Set-ZtTheme $script:ZtWelcome.Window 'dark' })
    $welcome.LightRadio.Add_Checked({ Set-ZtTheme $script:ZtWelcome.Window 'light' })
    if ($ProfileOnly) { $welcome.PersonPanel.Visibility = 'Collapsed' }
    if ($Profiles.Count) {
        # Nichts ist vorausgewählt, damit niemand aus Versehen das falsche Profil bestätigt.
        foreach ($entry in $Profiles) {
            $radio = New-Object Windows.Controls.RadioButton
            $radio.GroupName = 'Profile'
            $radio.Content = [string]$entry.name
            $radio.Tag = $entry
            $radio.Margin = '0,0,0,8'
            $radio.Add_Checked({ param($sender) Set-ZtWelcomeActions @($sender.Tag.actions) })
            $null = $welcome.ProfileList.Children.Add($radio)
        }
        $welcome.ProgramPanel.Visibility = 'Collapsed'
    }
    else {
        $welcome.ProfilePanel.Visibility = 'Collapsed'
        Set-ZtWelcomeActions $ActionIds
    }
    $welcome.DoneButton.Add_Click({
        try {
            $script:ZtWelcomeResult = Read-ZtWelcome
            $script:ZtWelcome.Window.Close()
        }
        catch { $script:ZtWelcome.ErrorText.Text = $_.Exception.Message }
    })
    $welcome.Window.Add_ContentRendered({ if (-not $script:ZtWelcomeProfileOnly) { $null = $script:ZtWelcome.NameBox.Focus() } })
}

# Stellt Programme, Design und Startknopf auf das ein, was beim Erstellen des Sticks gewählt wurde.
function Set-ZtWelcomeActions {
    param([string[]]$ActionIds)
    $welcome = $script:ZtWelcome
    $script:ZtWelcomeIds = @($ActionIds)
    $welcome.ErrorText.Text = ''
    $welcome.ProgramList.Children.Clear()
    $welcome.Checks = @{}
    $programs = @(Get-ZtActions | Where-Object { $_.id -like 'prog-*' -and $ActionIds -contains $_.id })
    if ($programs.Count) {
        $welcome.Checks = Add-ZtActionList -Panel $welcome.ProgramList -Actions $programs -Compact
        foreach ($check in $welcome.Checks.Values) { $check.IsChecked = $true }
    }
    $welcome.ProgramPanel.Visibility = if ($programs.Count -and -not $script:ZtWelcomeProfileOnly) { 'Visible' } else { 'Collapsed' }
    $welcome[$(if ($ActionIds -contains 'ui-dunkel') { 'DarkRadio' } else { 'LightRadio' })].IsChecked = $true
    $welcome[$(if ($ActionIds -contains 'ui-links') { 'LeftRadio' } else { 'CenterRadio' })].IsChecked = $true
}

function Read-ZtWelcome {
    $welcome = $script:ZtWelcome
    if ($null -eq $script:ZtWelcomeIds) { throw (Get-ZtText 'welcome.noProfile') }
    if ($script:ZtWelcomeProfileOnly) { return [pscustomobject]@{ User = ''; Actions = $script:ZtWelcomeIds } }
    $name = $welcome.NameBox.Text.Trim()
    if (-not $name) { throw (Get-ZtText 'welcome.noName') }
    Assert-ZtUserName $name
    if ($name -eq $env:COMPUTERNAME) { throw (Get-ZtText 'welcome.nameIsPc') }
    if (Test-ZtUserExists $name) { throw (Get-ZtText 'welcome.nameTaken') }
    $ids = @($script:ZtWelcomeIds | Where-Object { $_ -notlike 'prog-*' -and $_ -notin 'ui-dunkel', 'ui-links' })
    if ($welcome.DarkRadio.IsChecked) { $ids += 'ui-dunkel' }
    if ($welcome.LeftRadio.IsChecked) { $ids += 'ui-links' }
    $ids += @($welcome.Checks.Keys | Where-Object { $welcome.Checks[$_].IsChecked })
    return [pscustomobject]@{ User = $name; Actions = $ids }
}

function Show-ZtWelcome {
    param([string[]]$ActionIds, [object[]]$Profiles = @(), [switch]$ProfileOnly)
    # Ohne Namen geht es nicht weiter, deshalb kommt das Fenster nach dem Schließen wieder.
    do {
        Initialize-ZtWelcome -ActionIds $ActionIds -Profiles $Profiles -ProfileOnly:$ProfileOnly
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
    # Windows legt solche Konten mit "Kennwort beim nächsten Anmelden ändern" an. Dann käme die Frage
    # schon beim Neustart mitten in der Einrichtung und am Ende ein zweites Mal.
    $null = & "$env:SystemRoot\System32\net.exe" user $Name /logonpasswordchg:no
    if ($LASTEXITCODE -ne 0) { Write-Zt (Get-ZtText 'first.earlyPassword') -Level warn }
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
        Write-Zt (Get-ZtText 'first.helperGone') -Level ok
    }
    catch { Write-Zt (Get-ZtText 'first.helperLeft' $Name $_.Exception.Message) -Level warn }
}
