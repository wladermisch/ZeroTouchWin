# Texte der Oberfläche. Jede Sprache ist eine Datei in lang/, neue Dateien erscheinen von selbst.
# Englisch ist vollständig und springt überall ein, wo einer Übersetzung etwas fehlt.

function Read-ZtLanguageFile {
    param([string]$File)
    $texts = @{}
    $data = Get-Content -LiteralPath $File -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($property in $data.PSObject.Properties) { $texts[$property.Name] = [string]$property.Value }
    return $texts
}

# Vorhandene Sprachen: Kürzel und Name in der jeweiligen Sprache.
function Get-ZtLanguages {
    param([string]$Root = $script:ZtRoot)
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $Root 'lang') -Filter '*.json' | Sort-Object Name) {
        # Eine beschädigte Datei soll nur diese eine Sprache kosten.
        try { $name = (Read-ZtLanguageFile $file.FullName)['language.name'] } catch { continue }
        [pscustomobject]@{ Code = $file.BaseName; Name = $(if ($name) { $name } else { $file.BaseName }) }
    }
}

# Sucht zur Windows-Sprache die passende Datei, erst genau (pt-BR), dann allgemein (pt), sonst Englisch.
function Find-ZtLanguage {
    param([string]$Root = $script:ZtRoot, [string]$Culture = [Globalization.CultureInfo]::CurrentUICulture.Name)
    $codes = @(Get-ZtLanguages $Root | ForEach-Object { $_.Code })
    $name = $Culture
    while ($name) {
        $hit = $codes | Where-Object { $_ -eq $name } | Select-Object -First 1
        if ($hit) { return $hit }
        $name = if ($name.Contains('-')) { $name.Substring(0, $name.LastIndexOf('-')) } else { '' }
    }
    return 'en'
}

# Ohne Kürzel entscheidet die gemerkte Wahl, sonst Windows.
function Set-ZtLanguage {
    param([string]$Code, [string]$Root = $script:ZtRoot)
    if (-not $Code) { $Code = Get-ZtSavedLanguage }
    if (-not $Code -or @(Get-ZtLanguages $Root | ForEach-Object { $_.Code }) -notcontains $Code) { $Code = Find-ZtLanguage -Root $Root }
    $script:ZtEnglish = Read-ZtLanguageFile (Join-Path $Root 'lang/en.json')
    $script:ZtTexts = if ($Code -eq 'en') { $script:ZtEnglish } else { Read-ZtLanguageFile (Join-Path $Root "lang/$Code.json") }
    $script:ZtLanguage = $Code
}

function Get-ZtSavedLanguage {
    if (-not $script:ZtDataDir) { return '' }
    $file = Join-Path $script:ZtDataDir 'language.txt'
    if (-not (Test-Path -LiteralPath $file)) { return '' }
    return ([string](Get-Content -LiteralPath $file -TotalCount 1)).Trim()
}

# Leer bedeutet: wieder nach Windows richten.
function Save-ZtLanguage {
    param([string]$Code)
    [IO.File]::WriteAllText((Join-Path $script:ZtDataDir 'language.txt'), $Code)
}

# Text zum Schlüssel. Weitere Angaben füllen die Platzhalter {0}, {1} und so weiter.
function Get-ZtText {
    param([Parameter(Mandatory)][string]$Key, [Parameter(ValueFromRemainingArguments)][object[]]$Values)
    foreach ($source in $script:ZtTexts, $script:ZtEnglish) {
        $text = $source[$Key]
        if (-not $text) { continue }
        if ($null -eq $Values) { return $text }
        # Ein falscher Platzhalter in einer Übersetzung darf den Lauf nicht abbrechen.
        try { return ($text -f $Values) } catch { continue }
    }
    return $Key
}
