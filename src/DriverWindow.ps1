# Fenster zur Auswahl der Treiber, die auf den Stick oder in die ISO kommen.

function Get-ZtDefaultDrivers {
    return @{ Hardware = @(Get-ZtHardware | Where-Object { -not $_.optional } | ForEach-Object { $_.id }); Ids = @(); Folders = @(); ThisPc = $false }
}

# Gespeicherte Auswahl wieder einlesen. Übernommen wird nur, was es noch gibt.
function ConvertTo-ZtDriverChoice {
    param($Saved)
    $default = Get-ZtDefaultDrivers
    if (-not $Saved) { return $default }
    $all = @(Get-ZtHardware | ForEach-Object { $_.id })
    $hardware = @($all | Where-Object { @($Saved.hardware) -contains $_ })
    # Gruppen, die erst eine neuere Version mitbringt, kannte die alte Auswahl noch nicht.
    if ($Saved.known) { $hardware += @($default.Hardware | Where-Object { @($Saved.known) -notcontains $_ }) }
    return @{
        Hardware = $hardware; Ids = @(Get-ZtHardwareIds (@($Saved.ids) -join ' ')); ThisPc = $Saved.thisPc -eq $true
        Folders = @(@($Saved.folders) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) })
    }
}

function Get-ZtDriverSummary {
    param([hashtable]$Drivers)
    $parts = @()
    if (@($Drivers.Hardware).Count) { $parts += Get-ZtText 'drivers.count' @($Drivers.Hardware).Count (@(Get-ZtHardware).Count) }
    if (@($Drivers.Ids).Count) { $parts += Get-ZtText 'drivers.countIds' @($Drivers.Ids).Count }
    if ($Drivers.ThisPc) { $parts += Get-ZtText 'drivers.countPc' }
    if (@($Drivers.Folders).Count) { $parts += Get-ZtText 'drivers.countFolder' @($Drivers.Folders).Count }
    if (-not $parts.Count) { return Get-ZtText 'drivers.countNone' }
    return $parts -join ', '
}

function Initialize-ZtDriverWindow {
    param([hashtable]$Drivers)
    $script:ZtDrv = Import-ZtWindow 'Drivers'
    $drv = $script:ZtDrv
    $script:ZtDriverResult = $null
    $script:ZtDriverChoice = @($Drivers.Folders)
    $kinds = @{ storage = Get-ZtText 'drivers.storage'; wifi = Get-ZtText 'drivers.wifi'; lan = Get-ZtText 'drivers.lan' }
    $notes = @{ storage = Get-ZtText 'drivers.storageNote'; wifi = ''; lan = '' }
    $items = foreach ($hardware in Get-ZtHardware) {
        [pscustomobject]@{
            id = $hardware.id; title = $hardware.name; category = $kinds[$hardware.kind]; steps = @([pscustomobject]@{ id = $hardware.ids -join ' ' })
            description = $(if ($hardware.optional) { Get-ZtText 'drivers.raidNote' } else { $notes[$hardware.kind] })
            tip = Get-ZtText 'drivers.itemTip' ($hardware.ids -join "`n")
        }
    }
    $drv.Checks = Add-ZtActionList -Panel $drv.HardwareList -Actions $items
    foreach ($key in $drv.Checks.Keys) { $drv.Checks[$key].IsChecked = (@($Drivers.Hardware) -contains $key) }
    $drv.PcCheck.IsChecked = [bool]$Drivers.ThisPc
    $drv.IdBox.Text = @($Drivers.Ids) -join ', '
    Initialize-ZtSearch -Box $drv.SearchBox -Panel $drv.HardwareList
    $drv.AllButton.Add_Click({ $default = (Get-ZtDefaultDrivers).Hardware; foreach ($key in $script:ZtDrv.Checks.Keys) { $script:ZtDrv.Checks[$key].IsChecked = $default -contains $key } })
    $drv.NoneButton.Add_Click({ foreach ($check in $script:ZtDrv.Checks.Values) { $check.IsChecked = $false } })
    # Windows PowerShell hat keinen brauchbaren Ordnerdialog, deshalb wählt man die INF-Datei im Ordner.
    $drv.FolderButton.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Title = Get-ZtText 'drivers.folderTitle'
        $dialog.Filter = "$(Get-ZtText 'drivers.infFile') (*.inf)|*.inf"
        if (-not $dialog.ShowDialog($script:ZtDrv.Window)) { return }
        try { Add-ZtDriverChoice (Split-Path $dialog.FileName -Parent) } catch { $script:ZtDrv.ErrorText.Text = $_.Exception.Message }
    })
    $drv.FolderClearButton.Add_Click({ $script:ZtDriverChoice = @(); Update-ZtDriverFolders })
    $drv.OkButton.Add_Click({
        try {
            $script:ZtDriverResult = Read-ZtDriverWindow
            $script:ZtDrv.Window.Close()
        }
        catch { $script:ZtDrv.ErrorText.Text = $_.Exception.Message }
    })
    Update-ZtDriverFolders
}

function Add-ZtDriverChoice {
    param([string]$Folder)
    $script:ZtDrv.ErrorText.Text = ''
    Assert-ZtDriverFolder $Folder
    if ($script:ZtDriverChoice -notcontains $Folder) { $script:ZtDriverChoice = @($script:ZtDriverChoice) + $Folder }
    Update-ZtDriverFolders
}

function Update-ZtDriverFolders {
    $drv = $script:ZtDrv
    $drv.FolderText.Text = if ($script:ZtDriverChoice.Count) { $script:ZtDriverChoice -join '; ' } else { Get-ZtText 'drivers.folderNone' }
    $drv.FolderClearButton.Visibility = if ($script:ZtDriverChoice.Count) { 'Visible' } else { 'Collapsed' }
}

function Read-ZtDriverWindow {
    $drv = $script:ZtDrv
    $text = $drv.IdBox.Text.Trim()
    $ids = Get-ZtHardwareIds $text
    if ($text -and -not $ids.Count) { throw (Get-ZtText 'drivers.badId') }
    return @{
        Hardware = @(Get-ZtHardware | ForEach-Object { $_.id } | Where-Object { $script:ZtDrv.Checks[$_].IsChecked })
        Ids = $ids; Folders = @($script:ZtDriverChoice); ThisPc = [bool]$drv.PcCheck.IsChecked
    }
}

function Show-ZtDriverWindow {
    param($Owner, [hashtable]$Drivers)
    Initialize-ZtDriverWindow $Drivers
    $script:ZtDrv.Window.Owner = $Owner
    $null = $script:ZtDrv.Window.ShowDialog()
    return $script:ZtDriverResult
}
