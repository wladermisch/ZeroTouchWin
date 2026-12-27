# Lädt die Windows-ISO über die offizielle Downloadseite in einem eingebauten Browserfenster.
# Microsoft bietet keine feste Adresse an: Links entstehen erst nach Auswahl von Version und Sprache.

$script:ZtDownloadPage = 'https://www.microsoft.com/software-download/windows11'
# Microsofts Browserbaustein, die Laufzeit dazu gehört zu Windows 11. Prüfsumme des Pakets auf nuget.org.
$script:ZtWebViewUrl = 'https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/1.0.4443.33/microsoft.web.webview2.1.0.4443.33.nupkg'
$script:ZtWebViewHash = 'A570CB0767DB31C525040C4F889AA32CEDBD71FF92D5FC2E0E98B85F9530D44B'

function Import-ZtWebView {
    if ('Microsoft.Web.WebView2.Wpf.WebView2' -as [type]) { return }
    $folder = Join-Path $script:ZtDataDir 'webview2'
    $null = New-Item -ItemType Directory -Force -Path $folder
    $package = Join-Path $folder 'webview2.zip'
    if (-not (Test-Path -LiteralPath $package) -or (Get-FileHash -LiteralPath $package).Hash -ne $script:ZtWebViewHash) {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        try { Invoke-WebRequest -Uri $script:ZtWebViewUrl -OutFile $package -UseBasicParsing -ErrorAction Stop }
        catch { throw (Get-ZtText 'download.noComponent' $_.Exception.Message) }
        if ((Get-FileHash -LiteralPath $package).Hash -ne $script:ZtWebViewHash) {
            Remove-Item -LiteralPath $package -Force
            throw (Get-ZtText 'download.badComponent')
        }
    }
    # Immer frisch aus dem geprüften Paket, damit keine ausgetauschte Datei geladen wird.
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'win-arm64' } else { 'win-x64' }
    $zip = [IO.Compression.ZipFile]::OpenRead($package)
    try {
        foreach ($name in 'lib/net462/Microsoft.Web.WebView2.Core.dll', 'lib/net462/Microsoft.Web.WebView2.Wpf.dll', "runtimes/$arch/native/WebView2Loader.dll") {
            [IO.Compression.ZipFileExtensions]::ExtractToFile($zip.GetEntry($name), (Join-Path $folder (Split-Path $name -Leaf)), $true)
        }
    }
    finally { $zip.Dispose() }
    Add-Type -Path (Join-Path $folder 'Microsoft.Web.WebView2.Core.dll')
    Add-Type -Path (Join-Path $folder 'Microsoft.Web.WebView2.Wpf.dll')
    [Microsoft.Web.WebView2.Core.CoreWebView2Environment]::SetLoaderDllFolderPath($folder)
}

function Test-ZtMicrosoftUrl {
    param([string]$Url)
    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri)) { return $false }
    return $uri.Scheme -eq 'https' -and ($uri.Host -eq 'microsoft.com' -or $uri.Host.EndsWith('.microsoft.com'))
}

# Liest die Tabelle „Überprüfen Sie Ihren Download“ von der geöffneten Seite.
$script:ZtHashScript = @'
(() => ({
  release: ((document.body.innerText.match(/Version\s+(\d\dH\d)/) || [])[1]) || '',
  rows: [...document.querySelectorAll('tr')].map(r => [...r.cells].map(c => c.textContent.trim()))
    .filter(c => c.length === 2 && /^[0-9A-Fa-f]{64}$/.test(c[1]))
}))()
'@

function ConvertFrom-ZtHashTable {
    param([string]$Json)
    if (-not $Json -or $Json -eq 'null') { return }
    $data = $Json | ConvertFrom-Json
    $release = if ([string]$data.release -match '^\d\dH\d$') { [string]$data.release } else { '' }
    foreach ($row in $data.rows) {
        if ([string]$row[1] -notmatch '^[0-9A-Fa-f]{64}$') { continue }
        [pscustomobject]@{ language = ([string]$row[0] -replace '\s*64-bit$', ''); release = $release; sha256 = ([string]$row[1]).ToUpper() }
    }
}

function Initialize-ZtDownload {
    Import-ZtWebView
    $script:ZtDl = Import-ZtWindow 'Download'
    $dl = $script:ZtDl
    $script:ZtDlState = @{ Operation = $null; Script = $null; Path = ''; Result = ''; Hashes = 0; Error = '' }

    $web = New-Object Microsoft.Web.WebView2.Wpf.WebView2
    $web.CreationProperties = New-Object Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties
    $web.CreationProperties.UserDataFolder = Join-Path $script:ZtDataDir 'webview2\profil'
    $script:ZtDlWeb = $web
    $dl.WebHost.Child = $web
    $web.Add_CoreWebView2InitializationCompleted({
        param($sender, $e)
        if (-not $e.IsSuccess) { Set-ZtDownloadError (Get-ZtText 'download.noStart' $e.InitializationException.Message); return }
        $core = $script:ZtDlWeb.CoreWebView2
        # Wirkt nur, soweit die Seite selbst ein dunkles Design anbietet.
        $core.Profile.PreferredColorScheme = if ($script:ZtDl.Window.Tag -eq 'dark') { 'Dark' } else { 'Light' }
        $core.Add_DownloadStarting({ param($sender, $e) Start-ZtIsoDownload $e })
        # Links in neuen Fenstern bleiben in diesem hier.
        $core.Add_NewWindowRequested({
            param($sender, $e)
            $e.Handled = $true
            if (Test-ZtMicrosoftUrl $e.Uri) { $script:ZtDlWeb.CoreWebView2.Navigate($e.Uri) }
        })
    })
    # Nur Seiten von Microsoft, damit man sich nicht auf andere Angebote verirrt.
    $web.Add_NavigationStarting({
        param($sender, $e)
        if ($e.Uri -ne 'about:blank' -and -not (Test-ZtMicrosoftUrl $e.Uri)) { $e.Cancel = $true }
    })
    $web.Add_NavigationCompleted({
        param($sender, $e)
        if (-not $e.IsSuccess) { Set-ZtDownloadError (Get-ZtText 'download.noPage' $e.WebErrorStatus); return }
        if (Test-ZtMicrosoftUrl ([string]$script:ZtDlWeb.Source)) { $script:ZtDlState.Script = $script:ZtDlWeb.CoreWebView2.ExecuteScriptAsync($script:ZtHashScript) }
    })
    $web.Source = [Uri]$script:ZtDownloadPage

    $script:ZtDlTimer = New-Object Windows.Threading.DispatcherTimer
    $script:ZtDlTimer.Interval = [TimeSpan]::FromMilliseconds(500)
    $script:ZtDlTimer.Add_Tick({ Update-ZtDownload })
    $script:ZtDlTimer.Start()
    $dl.ResumeButton.Add_Click({ $script:ZtDl.ResumeButton.Visibility = 'Collapsed'; $script:ZtDlState.Operation.Resume() })
    $dl.BrowserButton.Add_Click({ Start-Process $script:ZtDownloadPage })
    $dl.CloseButton.Add_Click({ if (Test-ZtDownloadActive) { $script:ZtDl.Window.Hide() } else { $script:ZtDl.Window.Close() } })
    $dl.Window.Add_Closing({
        param($sender, $e)
        if (Test-ZtDownloadActive) {
            if (-not (Confirm-ZtDownloadCancel $script:ZtDl.Window)) { $e.Cancel = $true; return }
            $script:ZtDlState.Operation.Cancel()
            $script:ZtDlState.Operation = $null
        }
        $script:ZtDlTimer.Stop()
    })
    # Beendet auch die Browserprozesse im Hintergrund.
    $dl.Window.Add_Closed({ $script:ZtDlWeb.Dispose() })
}

function Test-ZtDownloadActive { return [bool]($script:ZtDlState -and $script:ZtDlState.Operation -and -not $script:ZtDlState.Result) }

function Confirm-ZtDownloadCancel {
    param($Owner)
    return Show-ZtMessage -Owner $Owner -Text (Get-ZtText 'download.cancelAsk') -Yes (Get-ZtText 'download.cancelYes') -No (Get-ZtText 'download.cancelNo') -Danger
}

# Bricht ohne Rückfrage ab und schließt auch das ausgeblendete Fenster.
function Stop-ZtDownload {
    if (-not $script:ZtDl) { return }
    if (Test-ZtDownloadActive) { $script:ZtDlState.Operation.Cancel() }
    $script:ZtDlState.Operation = $null
    $script:ZtDl.Window.Close()
}

function Set-ZtDownloadError {
    param([string]$Text)
    $script:ZtDlState.Error = $Text
    $script:ZtDl.StatusText.Text = $Text
}

function Start-ZtIsoDownload {
    param($EventArgs)
    $name = [IO.Path]::GetFileName(([Uri]$EventArgs.DownloadOperation.Uri).LocalPath)
    if (-not (Test-ZtMicrosoftUrl $EventArgs.DownloadOperation.Uri) -or $name -notlike '*.iso' -or $script:ZtDlState.Operation) {
        $EventArgs.Cancel = $true
        if (-not $script:ZtDlState.Operation) { Set-ZtDownloadError (Get-ZtText 'download.notIso') }
        return
    }
    $EventArgs.Handled = $true # Eigene Anzeige statt der Downloadleiste des Browsers.
    $script:ZtDlPending = @{ Args = $EventArgs; Deferral = $EventArgs.GetDeferral(); Name = $name }
    # Der Dialog darf erst nach diesem Ereignis erscheinen, sonst blockiert der Browser.
    $null = $script:ZtDl.Window.Dispatcher.BeginInvoke([Action] { Resolve-ZtIsoDownload })
}

function Read-ZtSavePath {
    param([string]$Name)
    $dialog = New-Object Microsoft.Win32.SaveFileDialog
    $dialog.Title = (Get-ZtText 'download.saveTitle')
    $dialog.Filter = "$(Get-ZtText 'common.isoFile') (*.iso)|*.iso"
    $dialog.FileName = $Name
    if ($dialog.ShowDialog($script:ZtDl.Window)) { return $dialog.FileName }
}

function Resolve-ZtIsoDownload {
    $pending = $script:ZtDlPending
    $operation = $pending.Args.DownloadOperation
    try {
        $path = Read-ZtSavePath $pending.Name
        if (-not $path) { $pending.Args.Cancel = $true; return }
        $size = [double]$operation.TotalBytesToReceive
        $free = (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($path))).AvailableFreeSpace
        if ($size -gt 0 -and $free -lt $size) {
            $pending.Args.Cancel = $true
            Set-ZtDownloadError (Get-ZtText 'download.noSpace' ([IO.Path]::GetPathRoot($path)) ([math]::Ceiling($size / 1GB)))
            return
        }
        $pending.Args.ResultFilePath = $path
        $script:ZtDlState.Path = $path
        $script:ZtDlState.Operation = $operation
        $script:ZtDlState.Error = ''
        $script:ZtDl.CloseButton.Content = Get-ZtText 'download.background'
    }
    catch {
        $pending.Args.Cancel = $true
        Set-ZtDownloadError $_.Exception.Message
    }
    finally { $pending.Deferral.Complete() }
    # Der Download läuft weiter, während der Assistent wieder bedienbar ist.
    if (Test-ZtDownloadActive) { $script:ZtDl.Window.Hide() }
}

function Update-ZtDownload {
    $state = $script:ZtDlState
    if ($state.Script -and $state.Script.IsCompleted) {
        $task = $state.Script
        $state.Script = $null
        try {
            $isos = @(ConvertFrom-ZtHashTable $task.Result)
            if ($isos.Count) { Add-ZtKnownIsos $isos; $state.Hashes = $isos.Count }
        }
        catch { Write-Zt (Get-ZtText 'download.noHashes' $_.Exception.Message) -Level warn }
    }
    if (-not $state.Operation) { return }
    $operation = $state.Operation
    $received = $operation.BytesReceived / 1GB
    $total = [double]$operation.TotalBytesToReceive / 1GB
    switch ([string]$operation.State) {
        'InProgress' {
            if ($total -gt 0) { $script:ZtDl.Progress.Value = 100 * $received / $total }
            $script:ZtDl.StatusText.Text = Get-ZtText 'download.progress' (Split-Path $state.Path -Leaf) $received $total
        }
        'Interrupted' {
            $script:ZtDl.StatusText.Text = (Get-ZtText 'download.interrupted' $operation.InterruptReason)
            $script:ZtDl.ResumeButton.Visibility = if ($operation.CanResume) { 'Visible' } else { 'Collapsed' }
            if (-not $operation.CanResume) {
                $state.Operation = $null
                $script:ZtDl.CloseButton.Content = Get-ZtText 'common.close'
                Set-ZtDownloadError $script:ZtDl.StatusText.Text
            }
        }
        'Completed' {
            $state.Result = $state.Path
            $script:ZtDl.Window.Close()
        }
    }
}

# Kehrt zurück, sobald der Download läuft oder das Fenster geschlossen wird. Ein laufender Download wird wieder angezeigt.
function Show-ZtDownload {
    param($Owner)
    if (-not (Test-ZtDownloadActive)) { Initialize-ZtDownload }
    $script:ZtDl.Window.Owner = $Owner
    $null = $script:ZtDl.Window.ShowDialog()
}
