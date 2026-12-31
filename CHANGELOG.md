# Changelog

## 0.9.1

- Fixed: an account named on the new PC was asked for a new password twice instead of once, at the end
- Fixed: media created without any selected action got no plan and no answer file, after the USB drive had already been erased
- Fixed: loading saved settings can set the Office language back to "same as Windows", also in the main window
- Fixed: an existing Office is no longer overwritten while it updates, and a closed Office installer is reported after 5 minutes
- Fixed: custom commands show their output while running and no longer lose it, the command file cannot be swapped, and a failure on a new PC stays visible
- Fixed: the retry on a new PC also stops at its limit when runs crash or restart
- Fixed: ISO files and downloads on network paths
- The wizard no longer stutters while an ISO is downloaded or checked

## 0.9.0

- Custom PowerShell commands that run once everything else is done, on this PC or on newly installed PCs
- Microsoft Office (Microsoft 365 Apps) in the list of programs, downloaded from Microsoft and installed without questions, in the language of Windows or one you choose

## 0.8.1

- ZeroTouchWin cleans up after closing: program files from the start command, downloaded helpers and leftovers of cancelled runs
- On a newly installed PC, the program folder is removed once everything is set up
- Logs, reports, backups for undo and remembered settings stay

## 0.8.0

- Several profiles on one USB drive or ISO: save them in the last step of the wizard, then choose one on the new PC
- The wizard remembers the driver selection, and saved settings files contain it too
- A note appears when a new version is available. It can be turned off, and nothing is installed automatically

## 0.7.2

- Drivers are downloaded in parallel instead of one after another
- Creating a USB drive is faster: Windows no longer recalculates each large file after writing it
- Progress shows what has really been written, with the speed of the USB drive, and says so when the drive pauses

## 0.7.1

- Windows can no longer format the USB drive while it is being created. Its “You need to format the disk” prompt is prevented
  or closed, and the drive is locked against formatting until it is finished

## 0.7.0

- The wizard no longer waits: the ISO is downloaded and checked in the background, USB drives are searched in the background.
  Only the final “Create” waits until the ISO is checked
- The profile (Minimal, Recommended, Thorough) is now step 2 of the wizard and shows which one is selected
- NVIDIA App and AMD Software are now part of Minimal too, still only installed on matching hardware
- Creating an ISO shows progress and can be cancelled while copying

## 0.6.0

- Drivers on the drive or ISO: storage drivers so that Setup finds the drive, network drivers so that the new PC gets online.
  Choose hardware by name or hardware ID, take the drivers of the current PC or add your own
- NVIDIA App and AMD Software are installed from the manufacturer if the matching hardware is present (Recommended and Thorough)
- 54 regions instead of 5
- Without internet, the Wi-Fi list opens on the new PC

## 0.5.0

- English is now the default language. ZeroTouchWin follows the language of Windows, and it can be changed at the bottom left
- Translations are single files in `lang/` and can be contributed by pull request
- Tooltips explain every option
- Search box above the list of settings and programs
- More than 90 programs instead of 12, including WinRAR and Flow Launcher preset with Everything
- Profiles reorganized: Minimal only contains what Windows Settings offers too, Recommended now includes dark theme, Game Mode,
  Spotlight, Store suggestions, Sticky Keys shortcut, location, services and temporary files. Thorough adds OneDrive, hibernation,
  hidden files and vendor software from the BIOS

## 0.4.0

- Dark theme for all windows, active from the start and switchable to light
- The welcome window shows the selected theme right away

## 0.3.0

- Create a bootable USB drive directly from the Windows ISO, without Rufus or the Media Creation Tool

## 0.2.0

- The checksum of the ISO is compared with Microsoft's values, with a warning if it differs
- The Windows ISO can be downloaded inside the program from Microsoft's official page
- Save and load settings
- New profile “Thorough”
- New actions: remove OneDrive, location, Store suggestions, companion apps, Windows Spotlight, hidden files,
  Game Mode, long paths, hibernation, services, temporary files

## 0.1.0

First version.

- Clean up Windows 11: remove preinstalled apps, adjust privacy and interface, install programs with winget
- Preview, restore point, log, report and undo for settings
- Wizard that adds to an installation drive or creates a new ISO
- Automatic installation: Setup only asks for the partition, and for a key or edition if needed
- Welcome window on the new PC for name, theme, Start button and programs
