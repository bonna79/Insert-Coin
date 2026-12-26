# Guide: installing and using the Insert-Coin MAME ROM script

🇮🇹 [Leggi questa guida in italiano](GUIDA_IT.md) · [Back to the main page](../../README.md)

This guide is for people starting from scratch. It covers version **1.5.0** of the `insertcoin_mame_storage.sh` script.

**The script's menus are in Italian.** You don't need to know Italian: this guide gives the English meaning of every menu item, and you can choose items by their number or letter.

1. [What it is for](#1-what-it-is-for)
2. [What you need](#2-what-you-need)
3. [Installation](#3-installation)
4. [First run, step by step](#4-first-run-step-by-step)
5. [Playing](#5-playing)
6. [Keeping everything up to date](#6-keeping-everything-up-to-date)
7. [Every menu item](#7-every-menu-item)
8. [Common problems](#8-common-problems)
9. [Removing the script](#9-removing-the-script)

## 1. What it is for

Insert-Coin builds an arcade menu on your MiSTer, sorted by manufacturer, system and genre. This script is a single program with on-screen windows that:

- **installs the official Insert-Coin** and keeps it up to date, so you don't have to install it separately;
- **downloads the MAME ROMs** and checks that every file is intact;
- stores the ROMs on the **micro SD card or on a USB drive**, and moves them from one to the other;
- can also download the Neo Geo ROMs and the Game & Watch files;
- makes the menu and scripts readable on a **CRT TV or monitor**.

It does not replace `update_all`, which is still the tool your MiSTer uses to download cores and the basic arcade games.

## 2. What you need

| What | Notes |
|---|---|
| A working MiSTer | with its micro SD card |
| An internet connection | the MiSTer itself must be online, by cable or Wi-Fi |
| A USB keyboard | to move around the script's windows |
| `update_all` already run at least once | Insert-Coin builds its menu from the games it finds in the `_Arcade` folder. If that folder is empty, the menu will be empty too. If you don't have `update_all` yet, follow the [official instructions](https://github.com/theypsilon/Update_All_MiSTer#readme) |
| Free space | there are more than 1600 ROM files. Before downloading, the script works out how much space is needed and stops if there isn't enough |
| A USB drive (optional) | useful if your micro SD card is small |

Only download ROMs you are entitled to use under the laws of your country.

## 3. Installation

You only need to copy **one file** into the `Scripts` folder of the micro SD card. Pick whichever way you prefer.

### Option A: from a computer

1. Open the [script page](../../Scripts/insertcoin_mame_storage.sh) and press the **Download raw file** button (the down arrow at the top right).
2. Copy the file `insertcoin_mame_storage.sh` into the `Scripts` folder of the micro SD card. There are two ways to do it:
   - switch off the MiSTer, put the micro SD card in your computer and copy the file;
   - or leave the card where it is, connect to the MiSTer with an SFTP program such as FileZilla or WinSCP, and copy the file to `/media/fat/Scripts/`. Unless you changed them, the user is `root` and the password is `1`.

The name must stay exactly `insertcoin_mame_storage.sh`. Don't open and save the file with Windows Notepad, as that could damage it.

### Option B: with one command (SSH)

Connect to the MiSTer over SSH and paste this line:

```bash
curl -fL --create-dirs -o /media/fat/Scripts/insertcoin_mame_storage.sh https://raw.githubusercontent.com/bonna79/Insert-Coin/main/Scripts/insertcoin_mame_storage.sh
```

## 4. First run, step by step

**Keys:** arrows to move, `ENTER` to confirm, `TAB` to go from one button to the next, `SPACE` to turn an option on or off, `ESC` to go back.

### Step 1: open the script

From the MiSTer main menu press `F12`, open **Scripts** and choose **insertcoin_mame_storage**. The main menu appears:

![Main menu of the script](img/menu.png)

### Step 2: choose where to store the ROMs (item 1)

Choose **1, Scegli destinazione** (choose destination), then the micro SD card (`/media/fat`) or the USB drive (`/media/usb0`, `/media/usb1` and so on, up to `usb5`).

![Choosing the destination](img/destination.png)

The ROMs will go into the `games/mame` folder of that device. If you already have ROMs in another folder, the script asks whether you want to move them. If you want the micro SD card you can skip this step, because it is the default.

### Step 3: install Insert-Coin (item I)

Choose **I, Insert-Coin: setup e aggiornamento** (setup and update). If Insert-Coin is not there yet, the script offers to install it. Answer **Yes**.

![The script asks to install Insert-Coin](img/install.png)

At the end you see the list of installed files and a line starting with **Risultato** (result), which should say **0 errori** (0 errors). Press `ENTER` and the Insert-Coin menu opens:

![Insert-Coin menu](img/insertcoin.png)

### Step 4: choose what to download (item 1 of the Insert-Coin menu)

Choose **1, Cosa aggiornare** (what to update). Turn options on with `SPACE` (an asterisk means on) and save with `ENTER`.

![Update options](img/options.png)

| Option | What it does | At first |
|---|---|---|
| `insertcoin_menu` | builds the Insert-Coin arcade menu | on: **leave it on** |
| `additional_res` | adds more arcade cores and games | off |
| `console_core` | updates the console and computer cores | off |
| `mame_rom` | downloads the MAME ROMs | off: **turn it on**, games don't start without ROMs |
| `neo_rom` | downloads the Neo Geo ROMs | off |
| `gnw_rom` | downloads the Game & Watch files | off |
| `main_mister` | replaces the MiSTer main program with Insert-Coin's beta version | off: if you don't know what this is, **leave it off** |

If your MiSTer has two SDRAM modules, also check item **2, Core**.

### Step 5: start (item R)

Choose **R, AVVIA AGGIORNAMENTO INSERT-COIN** (start the Insert-Coin update). The script shows a summary: check that the ROM folder is the right one and answer **Yes**.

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
| **3** Verifica integrita' ROM presenti | Check the ROMs you have | if a game doesn't start: finds damaged ROMs and offers to download them again |
| **4** Cerca ed elimina duplicati | Find and delete duplicates | to free up space. It asks before deleting |
| **5** Migra cartella games/mame | Move the games/mame folder | to move all the ROMs, for example from micro SD to USB. Every file is copied and compared before the original is deleted |
| **6** ROM non usate da MiSTer | ROMs MiSTer doesn't use | if you have ROMs left in a folder MiSTer doesn't read |
| **7** Verifica file MRA | Check the MRA files | to find out which games are missing their ROM |
| **8** Impostazioni | Settings | checks and number of retries. The initial values suit everyone |
| **9** Storico, errori e registro | History, errors and log | to see what was done and which errors occurred |
| **0** Esci | Exit | |

### Menu I (Insert-Coin)

| Item | Meaning | What it does |
|---|---|---|
| **1** Cosa aggiornare | What to update | the options in [step 4](#step-4-choose-what-to-download-item-1-of-the-insert-coin-menu) |
| **2** Core | Cores | core version for one (Single) or two (Dual) SDRAM modules |
| **3** Core console da aggiornare | Console cores to update | which consoles to update, if `console_core` is on |
| **4** Pulizia | Cleanup | deletes old files during the update. All off at first |
| **5** Cartelle e categorie del menu | Menu folders and categories | which folders and genres to show in #Insert-Coin |
| **6** Neo Geo e Game & Watch su | Neo Geo and Game & Watch on | where to store them. At first, the same device as the MAME ROMs |
| **7** Ripristina i valori predefiniti | Restore defaults | puts the Insert-Coin options back as they were at first |
| **N** / **G** | Neo Geo only / Game & Watch only | downloads only those files |
| **U** Installa / aggiorna i file di Insert-Coin | Install / update the Insert-Coin files | installs or updates only the Insert-Coin files, without downloading ROMs |
| **R** AVVIA AGGIORNAMENTO | Start the update | does everything you chose |
| **0** Indietro | Back | |

## 8. Common problems

**The USB drive is not listed.** Plug it in before opening the script, then open the script again. MiSTer only reads ROMs from `usb0` to `usb5`.

**The #Insert-Coin menu is empty, or many games are missing.** Run `update_all` first, then item I and item R again.

**A game doesn't start, or stops with a ROM error.** Use item 7 to see whether the ROM is missing and item 3 to see whether it is damaged. Item 2 downloads the missing ones.

**You see "ATTENZIONE: MiSTer usa ... e NON ..."** (warning: MiSTer uses ... and NOT ...). MiSTer reads **only one** `mame` folder and gives priority to USB. If you have ROMs in two places, bring them together with item 5.

**I unplugged the USB drive and the games no longer start.** The ROMs are on that drive: plug it back in. To keep them on the micro SD card, move them with item 5.

**"Spazio insufficiente"** (not enough space). Free up some space, or choose a larger device with item 1.

**Some ROMs fail to download.** Usually the site they come from was busy. Run item 2 again later: it only downloads the missing ones.

**The screen is unreadable after a CRT test.** Wait: without confirmation the picture goes back by itself, within a minute at most. If you had already confirmed, connect over SSH, run `bash /media/fat/Scripts/insertcoin_mame_storage.sh --crt-off` and restart the MiSTer.

## 9. Removing the script

1. If you turned on the CRT settings, turn them off first with item **C**, **Disattiva** (disable).
2. Delete `insertcoin_mame_storage.sh` from the `Scripts` folder.

ROMs, games and the Insert-Coin menu stay where they are.

---

Technical details and command-line options are on the [main page](../../README.md#mame-roms-on-micro-sd-or-usb-insertcoin_mame_storagesh). Insert-Coin is a project by [funkycochise](https://github.com/funkycochise/Insert-Coin).
