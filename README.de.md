# ZeroTouchWin

[English](README.md) | **Deutsch** | [Webseite](https://wladermisch.github.io/ZeroTouchWin/de/)

Windows 11 sauber eingerichtet: Werbe-Apps entfernen, Datenschutz einstellen, Oberfläche
anpassen, Programme installieren. Auf einem fertigen PC oder automatisch direkt nach der Installation.

> **Früher Stand (0.9):** Der komplette Ablauf ist bisher nur in einer Hyper-V-VM mit Windows 11 Pro 25H2 (Deutsch, x64)
> getestet. Bitte vor dem Einsatz selbst in einer virtuellen Maschine ausprobieren und wichtige Daten sichern.

## Starten

**Mit einem Befehl:** Rechtsklick auf den Startknopf, Terminal oder PowerShell öffnen und ausführen:

```powershell
irm https://wladermisch.github.io/ZeroTouchWin/start.ps1 | iex
```

[Dieses Skript](docs/start.ps1) lädt das neueste Release, vergleicht die SHA256-Summe mit GitHub und startet es.
Danach fragt Windows nach Administratorrechten. Nach dem Schließen werden die Programmdateien wieder entfernt.

**Mit der ZIP-Datei:**

1. ZIP-Datei der [neuesten Version](https://github.com/wladermisch/ZeroTouchWin/releases/latest) laden und vollständig entpacken.
2. `Start.bat` doppelklicken und die Administratorabfrage bestätigen.
   Die Dateien sind nicht signiert, Windows kann deshalb vor dem Start warnen.
3. Diesen PC aufräumen oder über „Stick oder ISO erstellen“ den Assistenten öffnen.

## Automatische Installation

Der Assistent führt in sechs Schritten durch Medium, Aufräumprofil (Minimal, Empfohlen oder Gründlich), Windows, Benutzerkonto,
Programme und Zusammenfassung. Die ISO wird im Hintergrund geladen und geprüft, während du schon alles auswählst.
Vom eigenen PC wird dabei nichts übernommen, außer du wählst seine Treiber aus. Die Auswahl wird für den nächsten Stick gemerkt.

**Mehrere Profile auf einem Stick:** Im letzten Schritt „Am neuen PC fragen, welches Profil eingerichtet wird“ anhaken und
mindestens zwei Profile speichern, etwa Büro und Gaming. Der neue PC fragt bei der ersten Anmeldung, direkt nach der Installation.
Danach läuft alles allein durch. Ohne diese Option bleibt der Ablauf unverändert.

**Stick aus ISO (empfohlen):** Original-ISO wählen oder im Programm bei Microsoft herunterladen, Stick wählen, fertig.
Zusätzliche Programme wie Rufus sind nicht nötig. Der Stick wird komplett gelöscht, vorher kommt eine Rückfrage.

- Nötig sind mindestens 8 GB, für aktuelle ISOs besser 16 GB. Von größeren Sticks werden 32 GB genutzt.
- Externe Festplatten und SSDs erscheinen absichtlich nicht in der Liste.
- Der Stick startet an PCs mit UEFI, auch mit Secure Boot. Für alte PCs im BIOS-Modus ist er nicht gedacht.

**Vorhandener Stick:** Ein Stick aus dem Media Creation Tool lässt sich ergänzen, ohne ihn zu formatieren, und im
Assistenten wieder zurückverwandeln.

**ISO:** Eine Original-ISO von Microsoft wählen oder über „Bei Microsoft herunterladen“ direkt im Programm laden.
ZeroTouchWin erstellt daraus eine neue Datei.
Das dafür nötige Werkzeug `oscdimg` lädt es direkt von Microsoft und prüft die Prüfsumme.
Bitte keine fertigen Windows-ISOs weitergeben, das erlaubt die Lizenz von Microsoft nicht.

Ablauf am neuen PC:

1. Vom Stick oder der ISO starten und **Partition wählen**. Mehr fragt das Setup nicht, außer nach
   Schlüssel oder Edition, wenn „Automatisch“ gewählt ist und der PC keine Lizenz gespeichert hat.
2. Ein kurzes Willkommensfenster fragt nach Name, Design, Startknopf und Programmen. Danach startet der PC neu.
   Mit einem festen Namen aus dem Assistenten entfällt dieser Schritt.
3. Die gewählte Einrichtung läuft. Fenster nicht schließen, Stick bis dahin stecken lassen.
4. Der PC startet neu, danach legt der Nutzer sein Passwort fest.
5. Ein kurzer Nachlauf entfernt nachgeladene Apps und installiert Programme, für die vorher das Internet fehlte.

Für das Willkommensfenster gibt es kurz ein Hilfskonto namens „ZtSetup“. Es wird danach samt Profil gelöscht.
Das neue Konto ist Administrator.

> **Achtung:** Beim Wählen der Partition können Daten gelöscht werden. ZeroTouchWin wählt nie selbst eine Festplatte aus.

### Treiber

Manche PCs zeigen im Setup keine Festplatte an oder haben danach kein WLAN. Deshalb legt der Assistent auf Wunsch
Treiber dazu. Vorausgewählt ist die gängige Hardware der letzten Jahre, der Stick bleibt so für jeden PC brauchbar.

- **Nach Name suchen**, zum Beispiel „AX211“ oder „RTL8125“, oder eine Hardware-ID aus dem Geräte-Manager eintragen.
- **Treiber dieses PCs** mitnehmen, wenn genau dieser PC neu installiert wird.
- **Eigene Treiber** von der Website des Herstellers hinzufügen, vorher entpackt.

Die Treiber kommen aus dem [Update-Katalog von Microsoft](https://www.catalog.update.microsoft.com) und werden mit der dort
genannten Prüfsumme verglichen. Speichertreiber lädt das Setup selbst, Netzwerktreiber installiert das neue Windows beim
ersten Start. Alle anderen Treiber holt Windows Update.

Hat der PC eine NVIDIA-Grafikkarte, eine AMD-Grafikkarte oder einen AMD-Chipsatz, lädt ZeroTouchWin außerdem die NVIDIA App
oder das Erkennungsprogramm von AMD direkt vom Hersteller. Gestartet wird es nur mit gültiger Signatur des Herstellers.
Lässt sich die Installation nicht bestätigen, liegt das Setup auf dem Desktop.

### Prüfung der ISO

Nach der Auswahl vergleicht ZeroTouchWin die Prüfsumme (SHA256) mit den Werten, die Microsoft auf seiner
Downloadseite veröffentlicht. Passt sie nicht, erscheint eine Warnung, du kannst aber weitermachen.

- Enthalten sind die x64-ISOs von 25H2 und 26H2 in allen 38 Sprachen. Beim Öffnen der Downloadseite im Programm
  kommen die dort gezeigten Werte neuerer Ausgaben dazu.
- Für ISOs und Sticks aus dem Media Creation Tool veröffentlicht Microsoft keine Prüfsumme. Solche ISOs lösen die Warnung
  aus, obwohl sie in Ordnung sein können.

### Eigene Befehle

Du kannst eigene PowerShell-Befehle hinzufügen, die laufen, wenn alles andere fertig ist: im letzten Schritt des Assistenten
für neue PCs oder über „Eigene Befehle“ für diesen PC. Eintippen oder eine `.ps1`-Datei laden.

- Sie laufen als Administrator in einem eigenen PowerShell-Prozess. Rückfragen sind nicht möglich, nach 60 Minuten wird abgebrochen.
- Am neuen PC laufen sie einmal, nach dem Nachlauf samt Programmen. Schlagen Programme auch nach fünf Versuchen fehl, laufen sie trotzdem.
- Ausgabe und Fehler stehen im Protokoll. „Rückgängig“ macht sie nicht ungeschehen.
- Sie stehen lesbar auf dem Stick oder in der ISO, also keine Passwörter eintragen. Gespeicherte Einstellungsdateien enthalten sie nicht.

## Diesen PC aufräumen

Profil wählen, Auswahl prüfen, starten. „Nur Vorschau“ zeigt alles, ohne etwas zu ändern.
Jede Option erklärt sich, wenn der Mauszeiger darauf steht. Das Suchfeld über der Liste filtert Einstellungen und Programme.

| Profil | Inhalt |
|---|---|
| Minimal | Nur Dinge, die sich auch in den Windows-Einstellungen von Hand anpassen lassen, dazu NVIDIA App oder AMD Software bei passender Hardware |
| Empfohlen | Zusätzlich Bing- und Store-Vorschläge aus, weniger Hintergrunddienste, weitere überflüssige Apps weg |
| Gründlich | Zusätzlich OneDrive entfernen, Ruhezustand aus, versteckte Dateien anzeigen, Hersteller-Software aus dem BIOS blockieren |

Dazu gibt es über 90 Programme zur Auswahl, installiert über winget. Flow Launcher kommt fertig eingestellt mit Everything als Dateisuche.

Über „Speichern“ und „Laden“ lässt sich die Auswahl als Datei sichern und weitergeben, auch im Assistenten.
Benutzer- und PC-Name stehen nicht darin.

Das Programm startet im dunklen Design und in der Sprache von Windows, sonst auf Englisch. Beides lässt sich unten links
umschalten, die Wahl wird gemerkt.

Ohne Fenster:

```powershell
powershell -ExecutionPolicy Bypass -File .\ZeroTouchWin.ps1 -Preset recommended -DryRun
```

| Option | Wirkung |
|---|---|
| `-Preset minimal`, `recommended` oder `thorough` | Profil ohne Fenster ausführen |
| `-DryRun` | Nur Vorschau |
| `-Undo` | Einstellungen des letzten Laufs zurücksetzen |
| `-NoRestorePoint` | Keinen Wiederherstellungspunkt anlegen |

Rückgabecodes: `0` erfolgreich, `1` abgebrochen, `2` einzelne Aktionen fehlgeschlagen.

## Sicherheit

- Vor dem Lauf auf einem bestehenden PC entsteht ein Wiederherstellungspunkt. Klappt das nicht, wird nichts verändert.
- Jeder alte Wert wird vor der Änderung gespeichert und lässt sich zurücksetzen.
- Beim Start fragt ZeroTouchWin bei GitHub nach der neuesten Versionsnummer und zeigt nur einen Hinweis. Das lässt sich im Fenster abschalten.
- Es werden keine fremden Skripte nachgeladen. Aus dem Internet kommen nur gewählte Programme (winget), NVIDIA App und AMD Software
  mit geprüfter Signatur des Herstellers sowie Treiber, `oscdimg` und für das Downloadfenster der Browserbaustein WebView2,
  alle drei von Microsoft und mit geprüfter Prüfsumme.
- Auf dem Stick und in der ISO steht kein Passwort.
- Das Windows-Abbild von Microsoft bleibt unverändert, die Hardwareprüfung (TPM, Secure Boot) ebenfalls.
- Defender, Windows Update, Edge, WebView2 und der Store bleiben erhalten. Es gibt keinen Registry-Cleaner.

Protokoll, Bericht, Sicherung und gemerkte Einstellungen liegen in `%LOCALAPPDATA%\ZeroTouchWin`. Alles andere wird nach dem Schließen entfernt.

## Grenzen

- Nur Windows 11. Das angemeldete Konto muss Administrator sein.
- Einstellungen der Oberfläche gelten nur für das angemeldete Konto, Apps werden für alle Konten entfernt.
- Entfernte Apps kommen beim Zurücksetzen nicht automatisch wieder, sondern über den Microsoft Store.
- Gelöschte temporäre Dateien und OneDrive kommen beim Zurücksetzen nicht wieder.
- Große Windows-Updates können Apps oder Einstellungen zurückbringen.

## Anpassen

- `config/actions.json`: alle Aktionen mit ihren Schritten (`registry`, `service`, `task`, `appx`, `winget`, `onedrive`, `hibernate`, `temp`, `wallpaper`, `flowlauncher`, `vendor`)
- `config/drivers.json`: die Hardwareliste für die Treiber
- `config/presets.json`: Profile
- `docs/`: die Webseite, je eine Datei für Englisch und Deutsch
- `lang/`: alle Texte, eine Datei pro Sprache. Übersetzungen sind willkommen, siehe [CONTRIBUTING.md](CONTRIBUTING.md).

Tests: `powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1`

## Lizenz

MIT. Übernommene Teile stammen aus Win11Debloat, WinUtil und UnattendGenerator, siehe [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
