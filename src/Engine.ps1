# Konfiguration laden, Lauf ausführen, sichern, rückgängig machen, Bericht schreiben.

function Read-ZtJson {
    param([string]$Path)
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

# Die Konfiguration enthält nur Kennungen und Schritte, alle Texte stehen in lang/.
function Get-ZtActions {
    # Wird oft gebraucht, deshalb je Ordner und Sprache nur einmal gelesen und übersetzt.
    $key = "$($script:ZtRoot)|$($script:ZtLanguage)"
    if ($script:ZtActionKey -ne $key) {
        $script:ZtActionCache = @(foreach ($action in (Read-ZtJson (Join-Path $script:ZtRoot 'config/actions.json')).actions) {
                $title = if ($action.name) { $action.name } else { Get-ZtText "action.$($action.id).title" }
                [pscustomobject]@{
                    id = $action.id; steps = $action.steps; title = $title
                    category = Get-ZtText "category.$($action.category)"
                    description = Get-ZtText "action.$($action.id).text"
                    tip = Get-ZtActionTip $action
                }
            })
        $script:ZtActionKey = $key
    }
    return $script:ZtActionCache
}

# Erklärung samt Hinweis, wie man die Änderung wieder loswird.
function Get-ZtActionTip {
    param($Action)
    $types = @($Action.steps | ForEach-Object { $_.type })
    if ($types -contains 'office') { return Get-ZtText 'tip.office' }
    if ($types -contains 'winget') { return Get-ZtText 'tip.winget' (@($Action.steps | Where-Object { $_.id } | ForEach-Object { $_.id }) -join ', ') }
    $undo = if ($types -contains 'appx') { 'tip.undoStore' } elseif ($types -contains 'onedrive') { 'tip.undoOnedrive' } elseif ($types -contains 'temp') { 'tip.undoTemp' } elseif ($types -contains 'vendor') { 'tip.undoVendor' } else { 'tip.undoYes' }
    return "$(Get-ZtText "action.$($Action.id).tip")`n$(Get-ZtText $undo)"
}

function Get-ZtPresets {
    foreach ($preset in (Read-ZtJson (Join-Path $script:ZtRoot 'config/presets.json')).presets) {
        [pscustomobject]@{ id = $preset.id; actions = $preset.actions; title = Get-ZtText "preset.$($preset.id).title"; description = Get-ZtText "preset.$($preset.id).text" }
    }
}

# --- Sicherung ------------------------------------------------------------

function Start-ZtBackup {
    $script:ZtBackupPath = Join-Path $script:ZtDataDir "backup_$($script:ZtRunId).json"
    $script:ZtBackupEntries = New-Object System.Collections.ArrayList
}

# Schreibt nach jedem Eintrag, damit auch ein Absturz mitten im Lauf umkehrbar bleibt.
function Add-ZtBackup {
    param($Entry)
    $null = $script:ZtBackupEntries.Add($Entry)
    $json = [pscustomobject]@{ version = 1; run = $script:ZtRunId; entries = @($script:ZtBackupEntries) } | ConvertTo-Json -Depth 8
    $temp = "$($script:ZtBackupPath).tmp"
    [IO.File]::WriteAllText($temp, $json, (New-Object Text.UTF8Encoding $false))
    Move-Item -LiteralPath $temp -Destination $script:ZtBackupPath -Force
}

function Get-ZtLastBackup {
    return Get-ChildItem -LiteralPath $script:ZtDataDir -Filter 'backup_*.json' |
        Where-Object { $_.Name -notlike '*.undone.json' } |
        Sort-Object Name -Descending | Select-Object -First 1
}

# --- Lauf -----------------------------------------------------------------

function Invoke-ZtRun {
    param(
        [Parameter(Mandatory)][AllowNull()][AllowEmptyCollection()][string[]]$ActionIds,
        [string]$Commands,
        [switch]$DryRun,
        [switch]$NoRestorePoint
    )
    $ProgressPreference = 'SilentlyContinue'
    # Eine leere Auswahl kommt in PowerShell als $null an.
    $ActionIds = @($ActionIds | Where-Object { $_ })
    $actions = @(Get-ZtActions | Where-Object { $ActionIds -contains $_.id })
    $unknown = @($ActionIds | Where-Object { $id = $_; -not ($actions | Where-Object { $_.id -eq $id }) })
    if ($unknown.Count -gt 0) { throw (Get-ZtText 'run.unknown' ($unknown -join ', ')) }

    $script:ZtAppx = $null
    # Zweiter Lauf im selben Prozess (erst Einstellungen, dann Programme): eigene Nummer, sonst
    # würde er Bericht und Sicherung des ersten überschreiben.
    if (Test-Path -LiteralPath (Get-ZtReportPath)) { $script:ZtRunId = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss-fff' }
    Start-ZtBackup
    $results = New-Object System.Collections.ArrayList

    if ($DryRun) {
        Write-Zt (Get-ZtText 'run.preview') -Percent 0
    }
    elseif (-not $NoRestorePoint) {
        Write-Zt (Get-ZtText 'run.restoreCreate') -Percent 0
        try { New-ZtRestorePoint; Write-Zt (Get-ZtText 'run.restoreDone') -Level ok }
        catch { throw (Get-ZtText 'run.restoreFailed' $_.Exception.Message) }
    }

    $index = 0
    foreach ($action in $actions) {
        if ($script:ZtSync -and $script:ZtSync.Cancel) {
            Write-Zt (Get-ZtText 'run.cancelled') -Level warn
            break
        }
        Write-Zt "$($action.title) ..." -Percent ([int](100 * $index / $actions.Count))
        $index++
        $states = @()
        $errors = @()
        foreach ($step in $action.steps) {
            if ($DryRun) {
                Write-Zt "    $(Get-ZtStepText $step)"
                $states += 'preview'
                continue
            }
            try { $states += Invoke-ZtStep $step }
            catch {
                $states += 'failed'
                $errors += $_.Exception.Message
                Write-Zt "    $($_.Exception.Message)" -Level error
            }
        }
        $status = if ($states -contains 'failed') { 'failed' }
        elseif ($states -contains 'preview') { 'preview' }
        elseif ($states -contains 'ok') { 'ok' }
        else { 'unchanged' }
        if ($status -eq 'ok') { Write-Zt (Get-ZtText 'run.itemDone' $action.title) -Level ok }
        elseif ($status -eq 'unchanged') { Write-Zt (Get-ZtText 'run.itemUnchanged' $action.title) }
        $null = $results.Add([pscustomobject]@{ Id = $action.id; Title = $action.title; Category = $action.category; Status = $status; Errors = $errors })
    }

    # Eigene Befehle kommen erst, wenn alles andere durch ist.
    if ($Commands.Trim() -and -not ($script:ZtSync -and $script:ZtSync.Cancel)) {
        $title = Get-ZtText 'commands.title'
        Write-Zt "$title ..."
        $status = 'ok'
        $errors = @()
        if ($DryRun) {
            foreach ($line in Get-ZtCommandLines $Commands) { Write-Zt "    $line" }
            $status = 'preview'
        }
        else {
            try { Invoke-ZtCommands $Commands; Write-Zt (Get-ZtText 'run.itemDone' $title) -Level ok }
            catch {
                $status = 'failed'
                $errors += $_.Exception.Message
                Write-Zt "    $($_.Exception.Message)" -Level error
            }
        }
        $null = $results.Add([pscustomobject]@{ Id = 'commands'; Title = $title; Category = $title; Status = $status; Errors = $errors })
    }

    $report = Write-ZtReport -Results $results
    $failed = @($results | Where-Object { $_.Status -eq 'failed' }).Count
    $done = @($results | Where-Object { $_.Status -eq 'ok' }).Count
    $level = if ($failed) { 'warn' } else { 'ok' }
    $summary = if ($DryRun) { (Get-ZtText 'run.previewDone' $results.Count) } else { (Get-ZtText 'run.done' $done $failed ($results.Count - $done - $failed)) }
    Write-Zt $summary -Level $level -Percent 100
    return [pscustomobject]@{ Failed = $failed; Changed = $done; Report = $report; Results = @($results) }
}

function Get-ZtStepText {
    param($Step)
    switch ($Step.type) {
        'registry' { return (Get-ZtText 'step.registry' $Step.path $Step.name $Step.value) }
        'service' { return (Get-ZtText 'step.service' $Step.name $Step.startup) }
        'task' { return (Get-ZtText 'step.task' $Step.path $Step.name) }
        'appx' { return (Get-ZtText 'step.appx' $Step.name) }
        'winget' { return (Get-ZtText 'step.winget' $Step.id) }
        'onedrive' { return (Get-ZtText 'step.onedrive') }
        'hibernate' { return (Get-ZtText 'step.hibernate') }
        'temp' { return (Get-ZtText 'step.temp') }
        'wallpaper' { return (Get-ZtText 'step.wallpaper') }
        'vendor' { return (Get-ZtText 'step.vendor' $script:ZtVendors[[string]$Step.vendor].Name) }
        'flowlauncher' { return (Get-ZtText 'step.flowlauncher') }
        'office' { return (Get-ZtText 'step.office') }
    }
}

# --- Rückgängig -----------------------------------------------------------

function Invoke-ZtUndo {
    $ProgressPreference = 'SilentlyContinue'
    $file = Get-ZtLastBackup
    if (-not $file) { throw (Get-ZtText 'undo.none') }
    Write-Zt (Get-ZtText 'undo.start' $file.BaseName) -Percent 0
    $entries = @((Read-ZtJson $file.FullName).entries)
    [array]::Reverse($entries)

    $failed = 0
    $apps = @()
    $index = 0
    foreach ($entry in $entries) {
        $percent = [int](100 * $index / $entries.Count)
        $index++
        try {
            switch ($entry.type) {
                'registry' {
                    $now = Get-ZtRegValue -Path $entry.path -Name $entry.name
                    if (Test-ZtRegEqual -Current $now -Kind $entry.after.Kind -Value $entry.after.Value) {
                        Restore-ZtRegValue -Path $entry.path -Name $entry.name -Before $entry.before
                        Write-Zt (Get-ZtText 'undo.registry' $entry.path $entry.name) -Percent $percent
                    }
                    else {
                        Write-Zt (Get-ZtText 'undo.changed' $entry.path $entry.name) -Level warn -Percent $percent
                    }
                    foreach ($key in @($entry.createdKeys)) { if ($key) { Remove-ZtRegKeyIfEmpty $key } }
                }
                'service' {
                    Set-Service -Name $entry.name -StartupType $entry.before -ErrorAction Stop
                    Write-Zt (Get-ZtText 'undo.service' $entry.name) -Percent $percent
                }
                'task' {
                    $null = Enable-ScheduledTask -TaskPath $entry.path -TaskName $entry.name -ErrorAction Stop
                    Write-Zt (Get-ZtText 'undo.task' $entry.name) -Percent $percent
                }
                'hibernate' {
                    Set-ZtHibernate $true
                    Write-Zt (Get-ZtText 'undo.hibernate') -Percent $percent
                }
                'appx' { $apps += $entry.name }
            }
        }
        catch {
            $failed++
            Write-Zt (Get-ZtText 'undo.error' $entry.name $_.Exception.Message) -Level error -Percent $percent
        }
    }
    if ($apps.Count) { Write-Zt (Get-ZtText 'undo.apps' ($apps -join ', ')) -Level warn }

    # Bei Fehlern bleibt die Sicherung aktiv, damit ein zweiter Versuch möglich ist.
    if ($failed -eq 0) {
        Rename-Item -LiteralPath $file.FullName -NewName "$($file.BaseName).undone.json"
        Write-Zt (Get-ZtText 'undo.done') -Level ok -Percent 100
    }
    else { Write-Zt (Get-ZtText 'undo.failed' $failed) -Level error -Percent 100 }
    return [pscustomobject]@{ Failed = $failed; Changed = $entries.Count - $apps.Count - $failed; Report = $null }
}

# --- Bericht --------------------------------------------------------------

function Get-ZtReportPath { return Join-Path $script:ZtDataDir "report_$($script:ZtRunId).html" }

function Write-ZtReport {
    param($Results)
    $labels = @{ ok = (Get-ZtText 'report.ok'); unchanged = (Get-ZtText 'report.unchanged'); failed = (Get-ZtText 'report.failed'); preview = (Get-ZtText 'report.preview') }
    $rows = foreach ($r in $Results) {
        $detail = [Net.WebUtility]::HtmlEncode((@($r.Errors) -join ' '))
        '<tr class="{0}"><td>{1}</td><td>{2}</td><td>{3}</td><td>{4}</td></tr>' -f $r.Status, [Net.WebUtility]::HtmlEncode($r.Category), [Net.WebUtility]::HtmlEncode($r.Title), $labels[$r.Status], $detail
    }
    $text = { [Net.WebUtility]::HtmlEncode((Get-ZtText @args)) }
    $html = @"
<!doctype html><html lang="$($script:ZtLanguage)"><meta charset="utf-8"><title>$(& $text 'report.title')</title>
<style>body{font:15px 'Segoe UI',sans-serif;max-width:960px;margin:32px auto;padding:0 16px;color:#1b1f24}
table{border-collapse:collapse;width:100%}td,th{text-align:left;padding:8px;border-bottom:1px solid #dde1e6;vertical-align:top}
.failed td:nth-child(3){color:#b42318;font-weight:600}.ok td:nth-child(3){color:#18733b}
:root{color-scheme:light dark}@media(prefers-color-scheme:dark){body{background:#16191d;color:#e8ebef}td,th{border-color:#363c44}.failed td:nth-child(3){color:#ff8a80}.ok td:nth-child(3){color:#6ccb8b}}</style>
<h1>$(& $text 'report.title')</h1><p>$(& $text 'report.run' $script:ZtRunId)</p>
<table><tr><th>$(& $text 'report.area')</th><th>$(& $text 'report.action')</th><th>$(& $text 'report.result')</th><th>$(& $text 'report.details')</th></tr>
$($rows -join "`n")
</table></html>
"@
    $path = Get-ZtReportPath
    [IO.File]::WriteAllText($path, $html, (New-Object Text.UTF8Encoding $false))
    return $path
}
