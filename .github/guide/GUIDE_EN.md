# Guide: installing and using the Insert-Coin MAME ROM script

🇮🇹 [Leggi questa guida in italiano](GUIDA_IT.md) · [Back to the main page](../../README.md)

This guide is for people starting from scratch. It covers version **1.6.0** of the `insertcoin_mame_storage.sh` script.

**From version 1.7.0 the script speaks English too**: choose the flag the first time you start it, or later with item **L**. The pictures and item names in this guide are still the Italian ones, with their English meaning; the numbers and letters of the items are the same in every language.

1. [What it is for](#1-what-it-is-for)
2. [What you need](#2-what-you-need)
3. [Installation](#3-installation)
4. [First run, step by step](#4-first-run-step-by-step)
5. [Playing](#5-playing)
6. [Keeping everything up to date](#6-keeping-everything-up-to-date)
7. [Every menu item](#7-every-menu-item)
8. [File manager, editor and formatting](#8-file-manager-editor-and-formatting)
9. [Common problems](#9-common-problems)
10. [Removing the script](#10-removing-the-script)

## 1. What it is for

Insert-Coin builds an arcade menu on your MiSTer, sorted by manufacturer, system and genre. This script is a single program with on-screen windows that:

- **installs the official Insert-Coin** and keeps it up to date, so you don't have to install it separately;
- **downloads the MAME ROMs** and checks that every file is intact;
- stores the ROMs on the **micro SD card or on a USB drive**, and moves them from one to the other;
- can also download the Neo Geo ROMs and the Game & Watch files;
- copies, moves, deletes and edits files on the micro SD card and on USB, and formats USB drives;
- makes the menu and scripts readable on a **CRT TV or monitor**.

It does not replace `update_all`, which is still the tool your MiSTer uses to download cores and the basic arcade games.

## 2. What you need

| What | Notes |
|---|---|
| A working MiSTer | with its micro SD card |
| An internet connection | the MiSTer itself must be online, by cable or Wi-Fi |
| A USB keyboard | to move around the script's windows. If you also plug in a USB mouse, you can use that |
| `update_all` already run at least once | Insert-Coin builds its menu from the games it finds in the `_Arcade` folder. If that folder is empty, the menu will be empty too. If you don't have `update_all` yet, follow the [official instructions](https://github.com/theypsilon/Update_All_MiSTer#readme) |
| Free space | there are more than 1600 ROM files. Before downloading, the script works out how much space is needed and stops if there isn't enough |
| A USB drive (optional) | useful if your micro SD card is small |

Only download ROMs you are entitled to use under the laws of your country.

## 3. Installation

You only need to copy **one file** into the `Scripts` folder of the micro SD card. Pick whichever way you prefer.

### Option A: from a computer

1. [Download the script](https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_mame_storage.sh). The link always gives you the latest version; what's new is on the [release page](https://github.com/bonna79/Insert-Coin/releases/latest).
2. Copy the file `insertcoin_mame_storage.sh` into the `Scripts` folder of the micro SD card. There are two ways to do it:
   - switch off the MiSTer, put the micro SD card in your computer and copy the file;
   - or leave the card where it is, connect to the MiSTer with an SFTP program such as FileZilla or WinSCP, and copy the file to `/media/fat/Scripts/`. Unless you changed them, the user is `root` and the password is `1`.

The name must stay exactly `insertcoin_mame_storage.sh`. Don't open and save the file with Windows Notepad, as that could damage it.

### Option B: with one command (SSH)

Connect to the MiSTer over SSH and paste this line:

```bash
curl -fL --create-dirs -o /media/fat/Scripts/insertcoin_mame_storage.sh https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_mame_storage.sh
```

## 4. First run, step by step

**Keys:** arrows to move, `ENTER` to confirm, `TAB` to go from one button to the next, `SPACE` to turn an option on or off, `ESC` to go back. The buttons are **Sì** (yes), **No**, **OK**, **Annulla** (cancel) and **Esci** (exit).

**Mouse:** if you have a USB mouse, an orange pointer appears. Click on items and buttons, and use the wheel to scroll.

### Step 1: open the script

From the MiSTer main menu press `F12`, open **Scripts** and choose **insertcoin_mame_storage**. The main menu appears:

![Main menu of the script](img/menu.png)

### Step 2: choose where to store the ROMs (item 1)

Choose **1, Scegli destinazione** (choose destination), then the micro SD card (`/media/fat`) or the USB drive (`/media/usb0`, `/media/usb1` and so on, up to `usb5`).

![Choosing the destination](img/destination.png)

The ROMs will go into the `games/mame` folder of that device. If you already have ROMs in another folder, the script asks whether you want to move them. If you want the micro SD card you can skip this step, because it is the default.

### Step 3: install Insert-Coin (item I)

Choose **I, Insert-Coin: setup e aggiornamento** (setup and update). If Insert-Coin is not there yet, the script offers to install it. Answer **Sì** (yes).

![The script asks to install Insert-Coin](img/install.png)

At the end you see the list of installed files and a line starting with **Risultato** (result), which should say **0 errori** (0 errors). Press `ENTER` and the Insert-Coin menu opens:

![Insert-Coin menu](img/insertcoin.png)

### Step 4: choose what to download (item 1 of the Insert-Coin menu)

Choose **1, Cosa aggiornare** (what to update). Turn options on with `SPACE` (an X means on) and save with `ENTER`.

![Update options](img/options.png)

| Option | What it does | At first |
|---|---|---|
| Crea/aggiorna il menu Insert-Coin (build the Insert-Coin menu) | builds the Insert-Coin arcade menu | on: **leave it on** |
| Risorse aggiuntive (extra resources) | adds more arcade cores and games | off |
| Aggiorna core console e home computer (console and computer cores) | updates the console and computer cores | off |
| Scarica ROM MAME (MAME ROMs) | downloads the MAME ROMs | off: **turn it on**, games don't start without ROMs |
| Scarica ROM Neo Geo (Neo Geo ROMs) | downloads the Neo Geo ROMs | off |
| Scarica Game & Watch (Game & Watch) | downloads the Game & Watch files | off |
| Aggiorna il Main MiSTer beta (MiSTer Main beta) | replaces the MiSTer main program with Insert-Coin's beta version | off: if you don't know what this is, **leave it off** |

If your MiSTer has two SDRAM modules, also check item **2, Core**.

### Step 5: start (item R)

Choose **R, AVVIA AGGIORNAMENTO INSERT-COIN** (start the Insert-Coin update). The script shows a summary: check that the ROM folder is the right one and answer **Sì** (yes).

![Summary before starting](img/summary.png)

The first ROM download can take a long time, depending on your connection. A bar shows the progress:

![Download progress](img/download.png)

If it is interrupted, run item R again: ROMs already downloaded are not downloaded again.

At the end, check the line starting with **Fine** (finished). It tells you how many ROMs were downloaded and how many errors (**errori**) there were:

![Download result](img/result.png)

## 5. Playing

Leave the script and go back to the MiSTer menu. There is a new **#Insert-Coin** folder in the main menu, with the games sorted by manufacturer, system and genre. Choose a game and press `ENTER`.

This folder is deleted and rebuilt at every update, so don't put files of your own in it.

## 6. Keeping everything up to date

1. Run `update_all`, as usual.
2. Open **insertcoin_mame_storage**, item **I**, then **R**.

Item R also updates the Insert-Coin files, and downloads only the ROMs that are missing.

> **Warning:** use item R, not the `update_all_insertcoin` script. The official one always downloads the MAME ROMs to the micro SD card, even if you chose USB.

To update this script, repeat the [installation](#3-installation) and replace the file. Your settings are kept.

## 7. Every menu item

### Main menu

| Item | Meaning | When to use it |
|---|---|---|
| **1** Scegli destinazione | Choose destination | to decide whether the MAME ROMs live on the micro SD card or on USB |
| **2** Scarica / aggiorna ROM MAME | Download / update MAME ROMs | to download only the missing MAME ROMs, without updating anything else |
| **I** Insert-Coin: setup e aggiornamento | Insert-Coin setup and update | to install, configure and update Insert-Coin |
| **C** Impostazioni CRT | CRT settings | if you use a CRT on the VGA output and the text is too small. Each choice is tried for 10 seconds, and without confirmation everything goes back |
| **G** Gestione risorse | File manager | to manage files on micro SD and USB, edit a text file or format a USB drive. See [chapter 8](#8-file-manager-editor-and-formatting) |
| **3** Verifica integrita' ROM presenti | Check the ROMs you have | if a game doesn't start: finds damaged ROMs and offers to download them again |
| **4** Cerca ed elimina duplicati | Find and delete duplicates | to free up space. It asks before deleting |
| **5** Migra cartella games/mame | Move the games/mame folder | to move all the ROMs, for example from micro SD to USB. Every file is copied and compared before the original is deleted |
| **6** ROM non usate da MiSTer | ROMs MiSTer doesn't use | if you have ROMs left in a folder MiSTer doesn't read |
| **7** Verifica file MRA | Check the MRA files | to find out which games are missing their ROM |
| **8** Impostazioni | Settings | checks, number of retries, mouse speed and window style. The initial values suit almost everyone |
| **9** Storico, errori e registro | History, errors and log | to see what was done and which errors occurred |
| **0** Esci | Exit | |

### Menu I (Insert-Coin)

| Item | Meaning | What it does |
|---|---|---|
| **1** Cosa aggiornare | What to update | the options in [step 4](#step-4-choose-what-to-download-item-1-of-the-insert-coin-menu) |
| **2** Core | Cores | core version for one (Single) or two (Dual) SDRAM modules |
| **3** Core console da aggiornare | Console cores to update | which consoles to update, if the option **Aggiorna core console** is on |
| **4** Pulizia | Cleanup | deletes old files during the update. All off at first |
| **5** Cartelle e categorie del menu | Menu folders and categories | which folders and genres to show in #Insert-Coin |
| **6** Neo Geo e Game & Watch su | Neo Geo and Game & Watch on | where to store them. At first, the same device as the MAME ROMs |
| **7** Ripristina i valori predefiniti | Restore defaults | puts the Insert-Coin options back as they were at first |
| **N** / **G** | Neo Geo only / Game & Watch only | downloads only those files |
| **U** Installa / aggiorna i file di Insert-Coin | Install / update the Insert-Coin files | installs or updates only the Insert-Coin files, without downloading ROMs |
| **R** AVVIA AGGIORNAMENTO | Start the update | does everything you chose |
| **0** Indietro | Back | |

## 8. File manager, editor and formatting

Choose **G, Gestione risorse** in the main menu. Two panels open: the micro SD card on the left, the USB drive on the right. It works with the mouse and with the keyboard.

![File manager](img/files.png)

### Copying or moving files

1. In the panel you are copying from, select the files with `SPACE`, or by clicking the narrow column to the left of the name.
2. In the other panel, open the destination folder. `TAB` switches between panels.
3. Go back to the first panel and press `F5` to copy or `F6` to move. Check the confirmation window and choose **OK**.

You can also use the **right mouse button**: choose **Copia** (copy) or **Taglia** (cut), go to the destination folder and choose **Incolla qui** (paste here).

![Right-click menu](img/files_menu.png)

Every copy is read back and compared with the original. If a file already exists, the script asks what to do: **Sostituisci** (replace), **Sost. tutti** (replace all), **Salta** (skip), **Salta tutti** (skip all) or **Annulla** (cancel).

### Keys

| Key | What it does |
|---|---|
| `F1` | help |
| `F2` | change drive, or format a USB drive |
| `F3` / `F4` | open a text file to read it / to edit it |
| `F5` / `F6` | copy / move to the other panel |
| `F7` | create a folder |
| `F8` | delete: **there is no recycle bin** |
| `F9` | open the menu |
| `F10` | exit |

### Editing a text file

Press `F4` on a text file, for example `MiSTer.ini`. Save with `F2` and leave with `F10`. The first time you save, the original is kept next to it with a name ending in `.bak`. ROMs and programs are not opened, so they can't be damaged.

### Formatting a USB drive

> **Warning:** formatting erases **everything** on the drive, permanently.

1. Press `F2` and choose **Formatta una chiavetta / disco USB** (format a USB drive).
2. Choose the drive: check its name and size.
3. Choose the format and the name.

![Choosing the format](img/format.png)

| Format | When to choose it |
|---|---|
| FAT32 | recommended: everything can read it. Each file can be at most 4 GB |
| exFAT | if you have files larger than 4 GB |
| FAT16 | only for drives up to 2 GB, otherwise it is not listed |
| Linux ext4 | only for MiSTer and Linux: Windows can't read it |

4. Read the warning and choose **Continua** (continue), then type the drive name you are shown (for example `sda`). Anything else cancels.

The MiSTer's own micro SD card can't be formatted from here.

## 9. Common problems

**The mouse pointer is too slow or too fast.** Item **8**, **Velocita' del mouse** (mouse speed).

**The windows don't look right.** In item **8**, try changing **Bordi delle finestre** (window borders), or set **Finestre** (windows) to the classic ones, which only work with the keyboard.

**The USB drive is not listed.** Plug it in before opening the script, then open the script again. MiSTer only reads ROMs from `usb0` to `usb5`.

**The #Insert-Coin menu is empty, or many games are missing.** Run `update_all` first, then item I and item R again.

**A game doesn't start, or stops with a ROM error.** Use item 7 to see whether the ROM is missing and item 3 to see whether it is damaged. Item 2 downloads the missing ones.

**You see "ATTENZIONE: MiSTer usa ... e NON ..."** (warning: MiSTer uses ... and NOT ...). MiSTer reads **only one** `mame` folder and gives priority to USB. If you have ROMs in two places, bring them together with item 5.

**I unplugged the USB drive and the games no longer start.** The ROMs are on that drive: plug it back in. To keep them on the micro SD card, move them with item 5.

**"Spazio insufficiente"** (not enough space). Free up some space, or choose a larger device with item 1.

**Some ROMs fail to download.** Usually the site they come from was busy. Run item 2 again later: it only downloads the missing ones.

**The screen is unreadable after a CRT test.** Wait: without confirmation the picture goes back by itself, within a minute at most. If you had already confirmed, connect over SSH, run `bash /media/fat/Scripts/insertcoin_mame_storage.sh --crt-off` and restart the MiSTer.

## 10. Removing the script

1. If you turned on the CRT settings, turn them off first with item **C**, **Disattiva** (disable).
2. Delete `insertcoin_mame_storage.sh` from the `Scripts` folder.

ROMs, games and the Insert-Coin menu stay where they are.

---

Technical details and command-line options are in the [technical notes](TECHNICAL.md). Insert-Coin is a project by [funkycochise](https://github.com/funkycochise/Insert-Coin).
