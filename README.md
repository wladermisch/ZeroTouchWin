# ZeroTouchWin

Windows 11 sauber eingerichtet: Werbe-Apps entfernen, Datenschutz einstellen, Oberfläche
anpassen, Programme installieren. Auf einem fertigen PC oder automatisch direkt nach der Installation.

> **Erste Version (0.1):** Der komplette Ablauf ist bisher nur in einer Hyper-V-VM mit Windows 11 Pro 25H2 (Deutsch, x64)
> getestet. Bitte vor dem Einsatz selbst in einer virtuellen Maschine ausprobieren und wichtige Daten sichern.

## Starten

1. ZIP-Datei der [neuesten Version](https://github.com/wladermisch/ZeroTouchWin/releases/latest) laden und vollständig entpacken.
2. `Start.bat` doppelklicken und die Administratorabfrage bestätigen.
   Die Dateien sind nicht signiert, Windows kann deshalb vor dem Start warnen.
3. Diesen PC aufräumen oder über „Stick oder ISO erstellen“ den Assistenten öffnen.

## Automatische Installation

Der Assistent führt in sechs Schritten durch Medium, Windows, Benutzerkonto, Einstellungen und Programme.
Vom eigenen PC wird dabei nichts übernommen. Die Auswahl wird für den nächsten Stick gemerkt.

**Stick:** Zuerst mit dem Media Creation Tool von Microsoft einen normalen Windows-11-Stick erstellen.
Er wird nicht formatiert und lässt sich im Assistenten wieder zurückverwandeln.

**ISO:** Eine Original-ISO von Microsoft wählen. ZeroTouchWin erstellt daraus eine neue Datei.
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

Für das Willkommensfenster gibt es kurz ein Hilfskonto namens „Einrichtung“. Es wird danach samt Profil gelöscht.
Das neue Konto ist Administrator.

> **Achtung:** Beim Wählen der Partition können Daten gelöscht werden. ZeroTouchWin wählt nie selbst eine Festplatte aus.

## Diesen PC aufräumen

Profil wählen, Auswahl prüfen, starten. „Nur Vorschau“ zeigt alles, ohne etwas zu ändern.

Ohne Fenster:

```powershell
powershell -ExecutionPolicy Bypass -File .\ZeroTouchWin.ps1 -Preset empfohlen -DryRun
```

| Option | Wirkung |
|---|---|
| `-Preset minimal` oder `empfohlen` | Profil ohne Fenster ausführen |
| `-DryRun` | Nur Vorschau |
| `-Undo` | Einstellungen des letzten Laufs zurücksetzen |
| `-NoRestorePoint` | Keinen Wiederherstellungspunkt anlegen |

Rückgabecodes: `0` erfolgreich, `1` abgebrochen, `2` einzelne Aktionen fehlgeschlagen.

## Sicherheit

- Vor dem Lauf auf einem bestehenden PC entsteht ein Wiederherstellungspunkt. Klappt das nicht, wird nichts verändert.
- Jeder alte Wert wird vor der Änderung gespeichert und lässt sich zurücksetzen.
- Es werden keine fremden Skripte nachgeladen. Aus dem Internet kommen nur gewählte Programme (winget) und `oscdimg` von Microsoft.
- Auf dem Stick und in der ISO steht kein Passwort.
- Das Windows-Abbild von Microsoft bleibt unverändert, die Hardwareprüfung (TPM, Secure Boot) ebenfalls.
- Defender, Windows Update, Edge, WebView2 und der Store bleiben erhalten. Es gibt keinen Registry-Cleaner.

Protokoll, Bericht und Sicherung liegen in `%LOCALAPPDATA%\ZeroTouchWin`.

## Grenzen

- Nur Windows 11. Das angemeldete Konto muss Administrator sein.
- Einstellungen der Oberfläche gelten nur für das angemeldete Konto, Apps werden für alle Konten entfernt.
- Entfernte Apps kommen beim Zurücksetzen nicht automatisch wieder, sondern über den Microsoft Store.
- Große Windows-Updates können Apps oder Einstellungen zurückbringen.

## Anpassen

- `config/actions.json`: alle Aktionen mit ihren Schritten (`registry`, `service`, `task`, `appx`, `winget`)
- `config/presets.json`: Profile

Tests: `powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1`

## Lizenz

MIT. Übernommene Teile stammen aus Win11Debloat, WinUtil und UnattendGenerator, siehe [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
