# Eigene PowerShell-Befehle, die laufen, wenn ZeroTouchWin mit allem anderen fertig ist, samt Eingabefenster.

# So heißt die Datei mit den Befehlen auf dem Medium und im Programmordner des neuen PCs.
$script:ZtCommandsName = 'commands.ps1'

function Get-ZtCommandLines {
    param([string]$Text)
    return @($Text -split '\r?\n' | Where-Object { $_.Trim() })
}

# Meldet den ersten Schreibfehler, sonst nichts. So fällt er schon beim Eingeben auf und nicht erst am neuen PC.
function Test-ZtCommandSyntax {
    param([string]$Text)
    $tokens = $null; $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errors)
    if ($errors) { return Get-ZtText 'commands.syntax' $errors[0].Extent.StartLineNumber $errors[0].Message }
}

function Stop-ZtProcessTree {
    param($Process)
    if ($env:OS -eq 'Windows_NT') { $null = & "$env:SystemRoot\System32\taskkill.exe" /T /F /PID $Process.Id 2>$null }
    if (-not $Process.HasExited) { $Process.Kill() }
}

# Eigener PowerShell-Prozess: Ein "exit" oder Absturz in den Befehlen beendet so nicht ZeroTouchWin.
# Wirft, wenn die Befehle fehlschlagen. Die Ausgabe landet in jedem Fall im Protokoll.
function Invoke-ZtCommands {
    param([string]$Text, [double]$TimeoutMinutes = 60)
    $file = Join-Path $script:ZtDataDir "commands_$($script:ZtRunId).ps1"
    [IO.File]::WriteAllText($file, $Text, (New-Object Text.UTF8Encoding $true))
    try {
        $path = [Management.Automation.Language.CodeGeneration]::EscapeSingleQuotedStringContent($file)
        $inner = "[Console]::OutputEncoding = [Text.Encoding]::UTF8; `$ProgressPreference = 'SilentlyContinue'; try { & '$path'; exit `$LASTEXITCODE } catch { [Console]::Error.WriteLine(`$_); exit 1 }"
        $info = New-Object Diagnostics.ProcessStartInfo
        $info.FileName = (Get-Process -Id $PID).Path
        $info.Arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -OutputFormat Text -Command `"$inner`""
        $info.WorkingDirectory = [Environment]::GetFolderPath('UserProfile')
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $info.StandardOutputEncoding = [Text.Encoding]::UTF8
        $info.StandardErrorEncoding = [Text.Encoding]::UTF8

        $process = [Diagnostics.Process]::Start($info)
        # Wer auf eine Eingabe wartet, bekommt sofort das Ende statt ewig zu hängen.
        $process.StandardInput.Close()
        $output = $process.StandardOutput.ReadToEndAsync()
        $problems = $process.StandardError.ReadToEndAsync()

        $stopped = ''
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not $process.WaitForExit(500)) {
            if ($script:ZtSync -and $script:ZtSync.Cancel) { $stopped = Get-ZtText 'commands.cancelled' }
            elseif ($watch.Elapsed.TotalMinutes -ge $TimeoutMinutes) { $stopped = Get-ZtText 'commands.timeout' $TimeoutMinutes }
            if ($stopped) { Stop-ZtProcessTree $process; break }
        }

        foreach ($stream in @($output, 'info'), @($problems, 'warn')) {
            # Ein von den Befehlen gestartetes Programm kann die Ausgabe offen halten, darauf wird nicht gewartet.
            if (-not $stream[0].Wait(5000)) { continue }
            foreach ($line in Get-ZtCommandLines $stream[0].Result) { Write-Zt "    $line" -Level $stream[1] }
        }
        if ($stopped) { throw $stopped }
        if ($process.ExitCode -ne 0) { throw (Get-ZtText 'commands.failed' $process.ExitCode) }
    }
    finally { Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue }
}

# --- Eingabefenster -----------------------------------------------------------

function Get-ZtCommandsLabel {
    param([string]$Text)
    $lines = @(Get-ZtCommandLines $Text).Count
    if ($lines) { return Get-ZtText 'commands.buttonSet' $lines }
    return Get-ZtText 'commands.button'
}

function Initialize-ZtCommandsWindow {
    param($Owner, [string]$Text, [string]$Hint)
    $script:ZtCmd = Import-ZtWindow 'Commands'
    $cmd = $script:ZtCmd
    $script:ZtCmdResult = $null
    if ($Owner -and $Owner.IsVisible) {
        $cmd.Window.Owner = $Owner
        Set-ZtTheme $cmd.Window ([string]$Owner.Tag)
    }
    $cmd.HintText.Text = "$(Get-ZtText 'commands.hint')`n$Hint"
    $cmd.CommandBox.Text = $Text
    $cmd.LoadButton.Add_Click({
        $dialog = New-Object Microsoft.Win32.OpenFileDialog
        $dialog.Filter = "$(Get-ZtText 'commands.file') (*.ps1)|*.ps1"
        if (-not $dialog.ShowDialog($script:ZtCmd.Window)) { return }
        try {
            if ((Get-Item -LiteralPath $dialog.FileName -ErrorAction Stop).Length -gt 1MB) { throw (Get-ZtText 'commands.tooBig') }
            $script:ZtCmd.CommandBox.Text = [IO.File]::ReadAllText($dialog.FileName)
            $script:ZtCmd.ErrorText.Text = ''
        }
        catch { $script:ZtCmd.ErrorText.Text = $_.Exception.Message }
    })
    $cmd.OkButton.Add_Click({
        $text = $script:ZtCmd.CommandBox.Text
        if (-not $text.Trim()) { $text = '' }
        $problem = Test-ZtCommandSyntax $text
        if ($problem) { $script:ZtCmd.ErrorText.Text = $problem; return }
        $script:ZtCmdResult = $text
        $script:ZtCmd.Window.Close()
    })
    $cmd.CancelButton.Add_Click({ $script:ZtCmd.Window.Close() })
    $cmd.Window.Add_ContentRendered({ $null = $script:ZtCmd.CommandBox.Focus() })
}

# Gibt den neuen Text zurück, bei Abbruch nichts ($null). Leerer Text heißt: keine Befehle.
function Show-ZtCommands {
    param($Owner, [string]$Text, [string]$Hint)
    Initialize-ZtCommandsWindow -Owner $Owner -Text $Text -Hint $Hint
    $null = $script:ZtCmd.Window.ShowDialog()
    return $script:ZtCmdResult
}
