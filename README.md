# ZeroTouchWin

Windows 11 sauber eingerichtet: Werbe-Apps entfernen, Datenschutz einstellen, Oberfläche
anpassen, Programme installieren. Auf einem fertigen PC oder automatisch direkt nach der Installation.

> **Früher Stand:** Bitte zuerst in einer virtuellen Maschine mit Snapshot testen.

## Starten

1. ZIP-Datei vollständig entpacken.
2. `Start.bat` doppelklicken und die Administratorabfrage bestätigen.
3. Links das Ziel wählen: diesen PC aufräumen, Installationsstick ergänzen oder neue ISO erstellen.

## Automatische Installation

**Stick:** Mit dem Media Creation Tool von Microsoft einen normalen Windows-11-Stick erstellen,
in ZeroTouchWin „Installationsstick ergänzen“ wählen, fertig. Der Stick wird nicht formatiert
und lässt sich über „Vom Stick entfernen“ zurückverwandeln.

**ISO:** Eine Original-ISO von Microsoft wählen. ZeroTouchWin erstellt daraus eine neue Datei.
Das dafür nötige Werkzeug `oscdimg` lädt es direkt von Microsoft und prüft die Prüfsumme.
Bitte keine fertigen Windows-ISOs weitergeben, das erlaubt die Lizenz von Microsoft nicht.

Ablauf am neuen PC:

1. Vom Stick oder der ISO starten und **Partition wählen**. Mehr fragt das Setup nicht, außer nach
   Schlüssel oder Edition, wenn „Automatisch“ gewählt ist und der PC keine Lizenz gespeichert hat.
2. Nach der ersten Anmeldung läuft die gewählte Einrichtung. Fenster nicht schließen, Stick bis dahin stecken lassen.
3. Der PC startet neu, danach legst du dein Passwort fest.
4. Ein kurzer Nachlauf entfernt nachgeladene Apps und installiert Programme, für die vorher das Internet fehlte.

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
