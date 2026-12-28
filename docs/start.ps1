# ZeroTouchWin, start without a manual download:
#   irm https://wladermisch.github.io/ZeroTouchWin/start.ps1 | iex
# Downloads the latest release from GitHub, compares its SHA256 checksum and starts it.
# Plain ASCII without BOM on purpose, because this text goes straight into Invoke-Expression.
# Everything is inside one block: a partly downloaded script does not run, and no settings stay behind.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $german = [Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'de'
    $modulePath = $env:PSModulePath
    $zip = $null
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/wladermisch/ZeroTouchWin/releases/latest' -UseBasicParsing -TimeoutSec 30
        $file = @($release.assets | Where-Object { $_.name -match '^ZeroTouchWin-\d+\.\d+\.\d+\.zip$' })[0]
        if (-not $file -or $file.digest -notmatch '^sha256:[0-9a-f]{64}$') {
            throw $(if ($german) { 'Im neuesten Release fehlt die ZIP-Datei oder ihre SHA256-Summe.' } else { 'The latest release has no ZIP file or no SHA256 checksum.' })
        }
        $name = [IO.Path]::GetFileNameWithoutExtension($file.name)
        Write-Host $(if ($german) { "$name wird geladen ..." } else { "Downloading $name ..." })
        $zip = Join-Path ([IO.Path]::GetTempPath()) "$name-$([guid]::NewGuid().ToString('N')).zip"
        Invoke-WebRequest -Uri $file.browser_download_url -OutFile $zip -UseBasicParsing -TimeoutSec 120

        # .NET instead of Get-FileHash and Expand-Archive: those can fail where Windows does not allow scripts.
        $sha = [Security.Cryptography.SHA256]::Create()
        $stream = [IO.File]::OpenRead($zip)
        try { $hash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '').ToLowerInvariant() }
        finally { $stream.Dispose(); $sha.Dispose() }
        if ("sha256:$hash" -ne $file.digest) {
            throw $(if ($german) { 'Die geladene Datei passt nicht zur SHA256-Summe bei GitHub. Es wurde nichts gestartet.' } else { 'The downloaded file does not match the SHA256 checksum on GitHub. Nothing was started.' })
        }

        $folder = Join-Path $env:LOCALAPPDATA "ZeroTouchWin\App\$name"
        Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        try {
            foreach ($entry in $archive.Entries) {
                if (-not $entry.Name) { continue }
                $target = Join-Path $folder $entry.FullName
                $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
            }
        }
        finally { $archive.Dispose() }

        # Started from PowerShell 7, Windows PowerShell would otherwise find the wrong modules.
        $env:PSModulePath = [Environment]::GetEnvironmentVariable('PSModulePath', 'Machine')
        Write-Host $(if ($german) { 'ZeroTouchWin startet. Bitte die Administratorabfrage bestaetigen.' } else { 'Starting ZeroTouchWin. Please confirm the administrator prompt.' })
        Start-Process -FilePath (Join-Path $folder 'ZeroTouchWin\Start.bat') -WindowStyle Hidden
    }
    catch {
        Write-Host $(if ($german) { "ZeroTouchWin konnte nicht gestartet werden: $($_.Exception.Message)" } else { "ZeroTouchWin could not be started: $($_.Exception.Message)" }) -ForegroundColor Red
        Write-Host $(if ($german) { 'ZIP-Datei von Hand laden: https://github.com/wladermisch/ZeroTouchWin/releases/latest' } else { 'Download the ZIP file yourself: https://github.com/wladermisch/ZeroTouchWin/releases/latest' })
    }
    finally {
        $env:PSModulePath = $modulePath
        if ($zip -and (Test-Path -LiteralPath $zip)) { Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue }
    }
}
