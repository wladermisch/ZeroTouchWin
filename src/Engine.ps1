# Konfiguration laden, Lauf ausführen, sichern, rückgängig machen, Bericht schreiben.

function Read-ZtJson {
    param([string]$Path)
    return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Get-ZtActions { return @((Read-ZtJson (Join-Path $script:ZtRoot 'config/actions.json')).actions) }
function Get-ZtPresets { return @((Read-ZtJson (Join-Path $script:ZtRoot 'config/presets.json')).presets) }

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
        [Parameter(Mandatory)][string[]]$ActionIds,
        [switch]$DryRun,
        [switch]$NoRestorePoint
    )
    $ProgressPreference = 'SilentlyContinue'
    $actions = @(Get-ZtActions | Where-Object { $ActionIds -contains $_.id })
    $unknown = @($ActionIds | Where-Object { $id = $_; -not ($actions | Where-Object { $_.id -eq $id }) })
    if ($unknown.Count -gt 0) { throw "Unbekannte Aktionen: $($unknown -join ', ')" }

    $script:ZtAppx = $null
    # Zweiter Lauf im selben Prozess (erst Einstellungen, dann Programme): eigene Nummer, sonst
    # würde er Bericht und Sicherung des ersten überschreiben.
    if (Test-Path -LiteralPath (Get-ZtReportPath)) { $script:ZtRunId = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss-fff' }
    Start-ZtBackup
    $results = New-Object System.Collections.ArrayList

    if ($DryRun) {
        Write-Zt 'Vorschau: Es wird nichts verändert.' -Percent 0
    }
    elseif (-not $NoRestorePoint) {
        Write-Zt 'Erstelle Wiederherstellungspunkt ...' -Percent 0
        try { New-ZtRestorePoint; Write-Zt 'Wiederherstellungspunkt erstellt.' -Level ok }
        catch { throw "Kein Wiederherstellungspunkt möglich, es wurde nichts verändert. Du kannst die Option abwählen und erneut starten. Grund: $($_.Exception.Message)" }
    }

    $index = 0
    foreach ($action in $actions) {
        if ($script:ZtSync -and $script:ZtSync.Cancel) {
            Write-Zt 'Abgebrochen. Bereits erledigte Schritte bleiben und lassen sich rückgängig machen.' -Level warn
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
        if ($status -eq 'ok') { Write-Zt "$($action.title): erledigt" -Level ok }
        elseif ($status -eq 'unchanged') { Write-Zt "$($action.title): war schon so" }
        $null = $results.Add([pscustomobject]@{ Id = $action.id; Title = $action.title; Category = $action.category; Status = $status; Errors = $errors })
    }

    $report = Write-ZtReport -Results $results
    $failed = @($results | Where-Object { $_.Status -eq 'failed' }).Count
    $done = @($results | Where-Object { $_.Status -eq 'ok' }).Count
    $level = if ($failed) { 'warn' } else { 'ok' }
    $summary = if ($DryRun) { "Vorschau fertig: $($results.Count) Aktionen." } else { "Fertig: $done geändert, $failed fehlgeschlagen, $($results.Count - $done - $failed) waren schon so." }
    Write-Zt $summary -Level $level -Percent 100
    return [pscustomobject]@{ Failed = $failed; Changed = $done; Report = $report; Results = @($results) }
}

function Get-ZtStepText {
    param($Step)
    switch ($Step.type) {
        'registry' { return "Registry: $($Step.path)\$($Step.name) = $($Step.value)" }
        'service' { return "Dienst: $($Step.name) -> $($Step.startup)" }
        'task' { return "Aufgabe deaktivieren: $($Step.path)$($Step.name)" }
        'appx' { return "App entfernen: $($Step.name)" }
        'winget' { return "Installieren: $($Step.id)" }
        'onedrive' { return 'OneDrive deinstallieren, falls kein Konto verbunden ist' }
        'hibernate' { return 'Ruhezustand abschalten, außer bei Geräten mit Akku' }
        'temp' { return 'Temp-Ordner leeren, außer Dateien der letzten 24 Stunden' }
        'wallpaper' { return 'Standardbild setzen, falls der Desktop Blickpunkt zeigt' }
    }
}

# --- Rückgängig -----------------------------------------------------------

function Invoke-ZtUndo {
    $ProgressPreference = 'SilentlyContinue'
    $file = Get-ZtLastBackup
    if (-not $file) { throw 'Es gibt keinen Lauf, der rückgängig gemacht werden kann.' }
    Write-Zt "Mache Lauf rückgängig: $($file.BaseName)" -Percent 0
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
                        Write-Zt "Zurückgesetzt: $($entry.path)\$($entry.name)" -Percent $percent
                    }
                    else {
                        Write-Zt "Inzwischen geändert, bleibt: $($entry.path)\$($entry.name)" -Level warn -Percent $percent
                    }
                    foreach ($key in @($entry.createdKeys)) { if ($key) { Remove-ZtRegKeyIfEmpty $key } }
                }
                'service' {
                    Set-Service -Name $entry.name -StartupType $entry.before -ErrorAction Stop
                    Write-Zt "Dienst zurückgesetzt: $($entry.name)" -Percent $percent
                }
                'task' {
                    $null = Enable-ScheduledTask -TaskPath $entry.path -TaskName $entry.name -ErrorAction Stop
                    Write-Zt "Aufgabe wieder aktiv: $($entry.name)" -Percent $percent
                }
                'hibernate' {
                    Set-ZtHibernate $true
                    Write-Zt 'Ruhezustand wieder an.' -Percent $percent
                }
                'appx' { $apps += $entry.name }
            }
        }
        catch {
            $failed++
            Write-Zt "Fehler bei $($entry.name): $($_.Exception.Message)" -Level error -Percent $percent
        }
    }
    if ($apps.Count) { Write-Zt "Diese Apps bitte bei Bedarf im Microsoft Store neu installieren: $($apps -join ', ')" -Level warn }

    # Bei Fehlern bleibt die Sicherung aktiv, damit ein zweiter Versuch möglich ist.
    if ($failed -eq 0) {
        Rename-Item -LiteralPath $file.FullName -NewName "$($file.BaseName).undone.json"
        Write-Zt 'Einstellungen zurückgesetzt. Installierte Programme bleiben erhalten.' -Level ok -Percent 100
    }
    else { Write-Zt "$failed Schritte ließen sich nicht zurücksetzen." -Level error -Percent 100 }
    return [pscustomobject]@{ Failed = $failed; Changed = $entries.Count - $apps.Count - $failed; Report = $null }
}

# --- Bericht --------------------------------------------------------------

function Get-ZtReportPath { return Join-Path $script:ZtDataDir "bericht_$($script:ZtRunId).html" }

function Write-ZtReport {
    param($Results)
    $labels = @{ ok = 'Erledigt'; unchanged = 'War schon so'; failed = 'Fehlgeschlagen'; preview = 'Vorschau' }
    $rows = foreach ($r in $Results) {
        $detail = [Net.WebUtility]::HtmlEncode((@($r.Errors) -join ' '))
        '<tr class="{0}"><td>{1}</td><td>{2}</td><td>{3}</td><td>{4}</td></tr>' -f $r.Status, [Net.WebUtility]::HtmlEncode($r.Category), [Net.WebUtility]::HtmlEncode($r.Title), $labels[$r.Status], $detail
    }
    $html = @"
<!doctype html><html lang="de"><meta charset="utf-8"><title>ZeroTouchWin-Bericht</title>
<style>body{font:15px 'Segoe UI',sans-serif;max-width:960px;margin:32px auto;padding:0 16px;color:#1b1f24}
table{border-collapse:collapse;width:100%}td,th{text-align:left;padding:8px;border-bottom:1px solid #dde1e6;vertical-align:top}
.failed td:nth-child(3){color:#b42318;font-weight:600}.ok td:nth-child(3){color:#18733b}
:root{color-scheme:light dark}@media(prefers-color-scheme:dark){body{background:#16191d;color:#e8ebef}td,th{border-color:#363c44}.failed td:nth-child(3){color:#ff8a80}.ok td:nth-child(3){color:#6ccb8b}}</style>
<h1>ZeroTouchWin-Bericht</h1><p>Lauf: $($script:ZtRunId)</p>
<table><tr><th>Bereich</th><th>Aktion</th><th>Ergebnis</th><th>Details</th></tr>
$($rows -join "`n")
</table></html>
"@
    $path = Get-ZtReportPath
    [IO.File]::WriteAllText($path, $html, (New-Object Text.UTF8Encoding $false))
    return $path
}
