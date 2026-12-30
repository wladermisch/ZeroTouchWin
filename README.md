# ZeroTouchWin

**English** | [Deutsch](README.de.md) | [Website](https://wladermisch.github.io/ZeroTouchWin/)

Windows 11, set up cleanly: remove promotional apps, adjust privacy, customize the interface, install programs.
On an existing PC, or automatically right after installing Windows.

> **Early version (0.9):** So far the complete process has only been tested in a Hyper-V VM with Windows 11 Pro 25H2
> (German, x64). Please try it in a virtual machine first and back up important data.

## Getting started

**With one command:** Right-click the Start button, open Terminal or PowerShell and run:

```powershell
irm https://wladermisch.github.io/ZeroTouchWin/start.ps1 | iex
```

[This script](docs/start.ps1) downloads the latest release, compares its SHA256 checksum with GitHub and starts it.
Windows then asks for administrator rights. The program files are removed again after closing.

**With the ZIP file:**

1. Download the ZIP file of the [latest version](https://github.com/wladermisch/ZeroTouchWin/releases/latest) and extract all of it.
2. Double-click `Start.bat` and confirm the administrator prompt.
   The files are not signed, so Windows may warn you before they start.
3. Clean up this PC, or open the wizard with “Create USB drive or ISO”.

## Automatic installation

The wizard has six steps: medium, cleanup profile (Minimal, Recommended or Thorough), Windows, user account, programs and summary.
The ISO is downloaded and checked in the background while you make your choices.
Nothing is copied from your own PC unless you select its drivers. Your selection is remembered for the next drive.

**Several profiles on one drive:** In the last step, turn on “Ask on the new PC which profile to set up” and save at least two
profiles, for example Office and Gaming. The new PC asks at the first sign-in, right after Windows is installed.
After that, everything runs on its own. Without this option nothing changes.

**USB drive from an ISO (recommended):** Choose an original ISO or download one from Microsoft inside the program, choose the drive, done.
You do not need extra tools such as Rufus. The drive is completely erased, and you are asked to confirm first.

- At least 8 GB are needed, 16 GB is better for current ISOs. On larger drives, 32 GB are used.
- External hard drives and SSDs are deliberately not listed.
- The drive boots on PCs with UEFI, including Secure Boot. It is not meant for old PCs in BIOS mode.

**Existing drive:** ZeroTouchWin can be added to a drive made with the Media Creation Tool without formatting it, and removed again in the wizard.

**ISO:** Choose an original ISO from Microsoft or download it inside the program. ZeroTouchWin creates a new file from it.
The required tool `oscdimg` is downloaded directly from Microsoft and its checksum is verified.
Please do not share finished Windows ISOs, Microsoft's licence does not allow it.

On the new PC:

1. Boot from the drive or ISO and **choose the partition**. Setup asks nothing else, except for a key or edition
   if “Automatic” is selected and the PC has no stored licence.
2. A short welcome window asks for the name, theme, Start button and programs. Then the PC restarts.
   With a fixed name set in the wizard, this step is skipped.
3. The selected setup runs. Do not close the window, and leave the drive plugged in until then.
4. The PC restarts, then the user sets a password.
5. A short follow-up removes apps that Windows added later and installs programs that were missing internet before.

For the welcome window there is briefly a temporary account called “ZtSetup”. It is deleted afterwards together with its profile.
The new account is an administrator.

> **Caution:** Choosing the partition can erase data. ZeroTouchWin never selects a disk on its own.

### Drivers

Some PCs show no drive in Setup or have no Wi-Fi afterwards. The wizard can therefore add drivers. Common hardware of recent
years is preselected, so the drive stays usable for any PC.

- **Search by name**, for example “AX211” or “RTL8125”, or enter a hardware ID from Device Manager.
- **Drivers of this PC** can be included if you are about to reinstall exactly this PC.
- **Your own drivers** from the manufacturer's website can be added, extracted beforehand.

The drivers come from the [Microsoft Update Catalog](https://www.catalog.update.microsoft.com) and are compared with the
checksum given there. Setup loads storage drivers itself, the new Windows installs network drivers when it first starts.
Windows Update takes care of all other drivers.

If the PC has an NVIDIA graphics card, an AMD graphics card or an AMD chipset, ZeroTouchWin also downloads the NVIDIA App or
AMD's detection tool directly from the manufacturer. It only starts with a valid signature of the manufacturer.
If the installation cannot be confirmed, the setup is placed on the desktop.

### Checking the ISO

After you choose an ISO, ZeroTouchWin compares its checksum (SHA256) with the values Microsoft publishes on its download page.
If it does not match, a warning appears, but you can continue.

- The x64 ISOs of 25H2 and 26H2 in all 38 languages are included. Opening the download page inside the program
  adds the values of newer releases shown there.
- Microsoft publishes no checksum for ISOs and drives made with the Media Creation Tool. Such ISOs trigger the warning
  even though they may be fine.

### Custom commands

You can add your own PowerShell commands, which run once everything else is done: in the last step of the wizard for new PCs,
or with “Custom commands” for this PC. Type them in or load a `.ps1` file.

- They run as administrator in their own PowerShell process. Questions are not possible, and they are stopped after 60 minutes.
- On a new PC they run once, after the follow-up including the programs. If programs still fail after five attempts, they run anyway.
- Output and errors are written to the log. “Undo” does not revert them.
- They are stored readably on the drive or ISO, so do not put passwords in them. Saved settings files do not contain them.

## Cleaning up this PC

Choose a profile, check the selection, start. “Preview only” shows everything without changing anything.
Hover over any option for an explanation. The search box above the list filters settings and programs.

| Profile | Contents |
|---|---|
| Minimal | Only things you could also adjust by hand in Windows Settings, plus NVIDIA App or AMD Software on matching hardware |
| Recommended | Also turns off Bing and Store suggestions, reduces background services, removes more unneeded apps |
| Thorough | Also removes OneDrive, turns off hibernation, shows hidden files, blocks vendor software from the BIOS |

There are also more than 90 programs to choose from, installed with winget. Flow Launcher comes preset with Everything as its file search.

“Save” and “Load” store the selection in a file you can share, also in the wizard. User and PC names are not included.

The program starts in dark mode and in the language of Windows, or in English if there is no translation. Both can be changed
at the bottom left, and the choice is remembered.

Without a window:

```powershell
powershell -ExecutionPolicy Bypass -File .\ZeroTouchWin.ps1 -Preset recommended -DryRun
```

| Option | Effect |
|---|---|
| `-Preset minimal`, `recommended` or `thorough` | Run a profile without a window |
| `-DryRun` | Preview only |
| `-Undo` | Undo the settings of the last run |
| `-NoRestorePoint` | Do not create a restore point |

Exit codes: `0` success, `1` aborted, `2` some actions failed.

## Safety

- On an existing PC, a restore point is created first. If that fails, nothing is changed.
- Every old value is saved before it is changed and can be restored.
- At startup, ZeroTouchWin asks GitHub for the latest version number and only shows a note. This can be turned off in the window.
- No third-party scripts are downloaded. Only these come from the internet: the selected programs (winget), NVIDIA App and
  AMD Software and Microsoft Office with a verified signature of the manufacturer, and drivers, `oscdimg` and, for the download window, the browser
  component WebView2, all three from Microsoft and with a verified checksum.
- There is no password on the drive or in the ISO.
- Microsoft's Windows image stays unchanged, and so does the hardware check (TPM, Secure Boot).
- Defender, Windows Update, Edge, WebView2 and the Store stay. There is no registry cleaner.

Log, report, backup and remembered settings are stored in `%LOCALAPPDATA%\ZeroTouchWin`. Everything else is removed after closing.

## Limits

- Windows 11 only. The signed-in account must be an administrator.
- Interface settings only apply to the signed-in account, apps are removed for all accounts.
- Undo does not bring back removed apps, they are available in the Microsoft Store.
- Undo does not bring back deleted temporary files or OneDrive.
- Major Windows updates may bring back apps or settings.

## Customizing

- `config/actions.json`: all actions and their steps (`registry`, `service`, `task`, `appx`, `winget`, `onedrive`, `hibernate`, `temp`, `wallpaper`, `flowlauncher`, `vendor`)
- `config/drivers.json`: the hardware list for the drivers
- `config/presets.json`: profiles
- `docs/`: the website, English and German as one file each
- `lang/`: all texts, one file per language. Translations are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md).

Tests: `powershell -ExecutionPolicy Bypass -File tests\Run-Tests.ps1`

## Licence

MIT. Some parts come from Win11Debloat, WinUtil and UnattendGenerator, see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
