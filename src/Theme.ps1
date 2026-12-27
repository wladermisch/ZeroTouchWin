# Dunkles und helles Design der eigenen Fenster. Dunkel ist Standard, die Wahl wird gemerkt.
# Die Fenster verwenden nur diese Namen, keine festen Farben.

$script:ZtThemes = @{
    dark  = @{
        Window = '#16191D'; Panel = '#1F2328'; Control = '#2A2F36'; Line = '#363C44'; Edge = '#7C8793'
        Text = '#E8EBEF'; Muted = '#A3ADB9'; Accent = '#0B6BCB'; OnAccent = '#FFFFFF'; AccentSoft = '#17324E'; AccentLine = '#4C9FEA'
        Ok = '#6CCB8B'; Error = '#FF8A80'
    }
    light = @{
        Window = '#F4F6F8'; Panel = '#FFFFFF'; Control = '#FFFFFF'; Line = '#C5CCD5'; Edge = '#7A8490'
        Text = '#1B1F24'; Muted = '#5A6472'; Accent = '#0B6BCB'; OnAccent = '#FFFFFF'; AccentSoft = '#E8F1FB'; AccentLine = '#0B6BCB'
        Ok = '#18733B'; Error = '#B42318'
    }
}

function Get-ZtTheme {
    $file = Join-Path $script:ZtDataDir 'design.txt'
    if ((Test-Path -LiteralPath $file) -and ([string](Get-Content -LiteralPath $file -TotalCount 1)).Trim() -eq 'light') { return 'light' }
    return 'dark'
}

function Save-ZtTheme {
    param([ValidateSet('dark', 'light')][string]$Theme)
    [IO.File]::WriteAllText((Join-Path $script:ZtDataDir 'design.txt'), $Theme)
}

function Set-ZtTheme {
    param($Window, [ValidateSet('dark', 'light')][string]$Theme)
    foreach ($name in $script:ZtThemes[$Theme].Keys) {
        $brush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($script:ZtThemes[$Theme][$name]))
        # Ohne die Hülle von PowerShell, sonst lehnt WPF den Wert ab.
        $Window.Resources[$name] = $brush.PSObject.BaseObject
    }
    $Window.Tag = $Theme
    Set-ZtTitleBar $Window
}

# Die Titelleiste zeichnet Windows selbst (DWMWA_USE_IMMERSIVE_DARK_MODE = 20).
function Set-ZtTitleBar {
    param($Window)
    $handle = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle
    if ($handle -eq [IntPtr]::Zero) { return }
    if (-not ('Zt.Dwm' -as [type])) {
        Add-Type -Namespace Zt -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);'
    }
    $dark = [int]($Window.Tag -eq 'dark')
    $null = [Zt.Dwm]::DwmSetWindowAttribute($handle, 20, [ref]$dark, 4)
}

# Textfarbe über den Namen, damit sie beim Umschalten mitwechselt.
function Set-ZtTextColor {
    param($Block, [string]$Name)
    $Block.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, $Name)
}

function Initialize-ZtMessage {
    param($Owner, [string]$Text, [string]$Title = 'ZeroTouchWin', [string]$Yes, [string]$No = (Get-ZtText 'common.cancel'), [switch]$Danger)
    $script:ZtMsg = Import-ZtWindow 'Message'
    $msg = $script:ZtMsg
    $script:ZtMsgResult = $false
    if ($Owner -and $Owner.IsVisible) {
        $msg.Window.Owner = $Owner
        Set-ZtTheme $msg.Window ([string]$Owner.Tag)
    }
    $msg.Window.Title = $Title
    $msg.MessageText.Text = $Text
    # Enter und Esc lösen nie etwas Gefährliches aus.
    if ($Yes) {
        $msg.YesButton.Content = $Yes
        $msg.NoButton.Content = $No
        $script:ZtMsgFocus = if ($Danger) { $msg.NoButton } else { $msg.YesButton }
    }
    else {
        $msg.YesButton.Visibility = 'Collapsed'
        $msg.NoButton.Content = 'OK'
        $script:ZtMsgFocus = $msg.NoButton
    }
    $script:ZtMsgFocus.IsDefault = $true
    $msg.YesButton.Add_Click({ $script:ZtMsgResult = $true; $script:ZtMsg.Window.Close() })
    $msg.NoButton.Add_Click({ $script:ZtMsg.Window.Close() })
    $msg.Window.Add_ContentRendered({ $null = $script:ZtMsgFocus.Focus() })
}

# Hinweis (nur Text) oder Frage (mit -Yes). Gibt nur bei bewusster Zustimmung $true zurück.
function Show-ZtMessage {
    param($Owner, [string]$Text, [string]$Title = 'ZeroTouchWin', [string]$Yes, [string]$No = (Get-ZtText 'common.cancel'), [switch]$Danger)
    Initialize-ZtMessage @PSBoundParameters
    $null = $script:ZtMsg.Window.ShowDialog()
    return [bool]$script:ZtMsgResult
}
