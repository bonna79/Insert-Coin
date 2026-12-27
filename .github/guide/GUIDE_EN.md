# Insert-Coin Manager guide

🇮🇹 [Leggi questa guida in italiano](GUIDA_IT.md) · 📄 [PDF version](Insert-Coin_Manager_Guide_EN.pdf) · [Back to the main page](../../README.md)

This guide is for people starting from scratch. It covers version **1.8.1** of the `insertcoin_manager.sh` script. Up to 1.8.0 the script was called `insertcoin_mame_storage.sh`.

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
- makes the menu and scripts readable on a **CRT TV or monitor**;
- speaks **seven languages**: Italian, English, Spanish, French, German, Simplified Chinese and Japanese.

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

1. [Download the script](https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_manager.sh). The link always gives you the latest version; what's new is on the [release page](https://github.com/bonna79/Insert-Coin/releases/latest).
2. Copy the file `insertcoin_manager.sh` into the `Scripts` folder of the micro SD card. There are two ways to do it:
   - switch off the MiSTer, put the micro SD card in your computer and copy the file;
   - or leave the card where it is, connect to the MiSTer with an SFTP program such as FileZilla or WinSCP, and copy the file to `/media/fat/Scripts/`. Unless you changed them, the user is `root` and the password is `1`.

The name must stay exactly `insertcoin_manager.sh`. Don't open and save the file with Windows Notepad, as that could damage it.

### Option B: with one command (SSH)

Connect to the MiSTer over SSH and paste this line:

```bash
curl -fL --create-dirs -o /media/fat/Scripts/insertcoin_manager.sh https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_manager.sh
```

## 4. First run, step by step

**Keys:** arrows to move, `ENTER` to confirm, `TAB` to go from one button to the next, `SPACE` to turn an option on or off, `ESC` to go back.

**Mouse:** if you have a USB mouse, an orange pointer appears. Click on items and buttons, and use the wheel to scroll.

### Step 1: open the script

From the MiSTer main menu press `F12`, open **Scripts** and choose **insertcoin_manager**. The first time, the script asks for the language: choose the flag with the arrows and press `ENTER`, or click it.

![Choosing the language](img/language.png)

Then the main menu appears. To change the language use item **L** or click the flag in the top right corner.

![Main menu of the script](img/en/menu.png)

### Step 2: choose where to store the ROMs (item 1)

Choose **1, Choose destination**, then the micro SD card (`/media/fat`) or the USB drive (`/media/usb0`, `/media/usb1` and so on, up to `usb5`).

![Choosing the destination](img/en/destination.png)

The ROMs will go into the `games/mame` folder of that device. If you already have ROMs in another folder, the script asks whether you want to move them. If you want the micro SD card you can skip this step, because it is the default.

### Step 3: install Insert-Coin (item I)

Choose **I, Insert-Coin: setup and update**. If Insert-Coin is not there yet, the script offers to install it. Answer **Yes**.

![The script asks to install Insert-Coin](img/en/install.png)

At the end you see the list of installed files and a line starting with **Result**, which should say **0 errors**. Press `ENTER` and the Insert-Coin menu opens:

![Insert-Coin menu](img/en/insertcoin.png)

### Step 4: choose what to download (item 1 of the Insert-Coin menu)

Choose **1, What to update**. Turn options on with `SPACE` (an X means on) and save with `ENTER`.

![Update options](img/en/options.png)

| Option | What it does | At first |
|---|---|---|
| Create/update the Insert-Coin menu | builds the Insert-Coin arcade menu | on: **leave it on** |
| Extra resources | adds more arcade cores and games | off |
| Update console and home computer cores | updates the console and computer cores | off |
| Download MAME ROMs | downloads the MAME ROMs | off: **turn it on**, games don't start without ROMs |
| Download Neo Geo ROMs | downloads the Neo Geo ROMs | off |
| Download Game & Watch | downloads the Game & Watch files | off |
| Update the MiSTer Main beta | replaces the MiSTer main program with Insert-Coin's beta version | off: if you don't know what this is, **leave it off** |

If your MiSTer has two SDRAM modules, also check item **2, Cores**.

### Step 5: start (item R)

Choose **R, START THE INSERT-COIN UPDATE**. The script shows a summary: check that the ROM folder is the right one and answer **Yes**.

![Summary before starting](img/en/summary.png)

The first ROM download can take a long time, depending on your connection. A bar shows the progress:

![Download progress](img/en/download.png)

If it is interrupted, run item R again: ROMs already downloaded are not downloaded again.

At the end, check the line starting with **Finished**. It tells you how many ROMs were downloaded and how many errors there were:

![Download result](img/en/result.png)

## 5. Playing

Leave the script and go back to the MiSTer menu. There is a new **#Insert-Coin** folder in the main menu, with the games sorted by manufacturer, system and genre. Choose a game and press `ENTER`.

This folder is deleted and rebuilt at every update, so don't put files of your own in it.

## 6. Keeping everything up to date

1. Run `update_all`, as usual.
2. Open **insertcoin_manager**, item **I**, then **R**.

Item R also updates the Insert-Coin files, and downloads only the ROMs that are missing.

> **Warning:** use item R, not the `update_all_insertcoin` script. The official one always downloads the MAME ROMs to the micro SD card, even if you chose USB.

To update this script, repeat the [installation](#3-installation) and replace the file. Your settings are kept. If you had `insertcoin_mame_storage.sh` or `insertcoin_mame_storage_lingue.sh`, delete them from the `Scripts` folder.

## 7. Every menu item

### Main menu

| Item | When to use it |
|---|---|
| **1** Choose destination | to decide whether the MAME ROMs live on the micro SD card or on USB |
| **2** Download / update MAME ROMs | to download only the missing MAME ROMs, without updating anything else |
| **I** Insert-Coin: setup and update | to install, configure and update Insert-Coin |
| **C** CRT settings | if you use a CRT on the VGA output and the text is too small. Each choice is tried for 10 seconds, and without confirmation everything goes back |
| **G** File manager | to manage files on micro SD and USB, edit a text file or format a USB drive. See [chapter 8](#8-file-manager-editor-and-formatting) |
| **3** Check ROM integrity | if a game doesn't start: finds damaged ROMs and offers to download them again |
| **4** Find and delete duplicates | to free up space. It asks before deleting |
| **5** Move the games/mame folder | to move all the ROMs, for example from micro SD to USB. Every file is copied and compared before the original is deleted |
| **6** ROMs not used by MiSTer | if you have ROMs left in a folder MiSTer doesn't read |
| **7** Check the MRA files | to find out which games are missing their ROM |
| **8** Settings | checks, number of retries, mouse speed and window style. The initial values suit almost everyone |
| **9** History, errors and log | to see what was done and which errors occurred |
| **L** Lingua / Language | to change the language |
| **0** Exit | to close the script |

### Checking the ROMs (item 3)

![Quick or full check](img/en/verify.png)

The **quick** check reads only new or changed ROMs, the **full** one reads them all again. If it finds damaged ROMs, the script offers to download them again.

### CRT settings (item C)

![CRT settings](img/en/crt.png)

Choose **15 kHz** for a TV and **31 kHz** for a VGA monitor. You have 10 seconds to confirm: if you can't see anything, don't touch anything and everything goes back as it was. At 15 kHz Chinese and Japanese are not available, because the letters are too low.

### Settings (item 8)

![Settings](img/en/settings.png)

### Menu I (Insert-Coin)

| Item | What it does |
|---|---|
| **1** What to update | the options in [step 4](#step-4-choose-what-to-download-item-1-of-the-insert-coin-menu) |
| **2** Cores | core version for one (Single) or two (Dual) SDRAM modules |
| **3** Console cores to update | which consoles to update, if the option **Update console and home computer cores** is on |
| **4** Clean up | deletes old files during the update. All off at first |
| **5** Folders and categories of the menu | which folders and genres to show in #Insert-Coin |
| **6** Neo Geo and Game & Watch on | where to store them. At first, the same device as the MAME ROMs |
| **7** Put back the Insert-Coin default values | puts the Insert-Coin options back as they were at first |
| **N** / **G** | downloads only the Neo Geo ROMs / only the Game & Watch files |
| **U** Install / update the Insert-Coin files | installs or updates only the Insert-Coin files, without downloading ROMs |
| **R** START THE INSERT-COIN UPDATE | does everything you chose |

## 8. File manager, editor and formatting

Choose **G, File manager** in the main menu. Two panels open: the micro SD card on the left, the USB drive on the right. It works with the mouse and with the keyboard.

![File manager](img/en/files.png)

### Copying or moving files

1. In the panel you are copying from, select the files with `SPACE`, or by clicking the narrow column to the left of the name.
2. In the other panel, open the destination folder. `TAB` switches between panels.
3. Go back to the first panel and press `F5` to copy or `F6` to move. Check the confirmation window and choose **OK**.

You can also use the **right mouse button**: choose **Copy** or **Cut**, go to the destination folder and choose **Paste here**.

![Right-click menu](img/en/files_menu.png)

Every copy is read back and compared with the original. If a file already exists, the script asks what to do: **Replace**, **Replace all**, **Skip**, **Skip all** or **Cancel**.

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

![Text editor](img/en/editor.png)

Press `F4` on a text file, for example `MiSTer.ini`. Save with `F2` and leave with `F10`. The first time you save, the original is kept next to it with a name ending in `.bak`. ROMs and programs are not opened, so they can't be damaged.

### Formatting a USB drive

> **Warning:** formatting erases **everything** on the drive, permanently.

1. Press `F2` and choose **Format a USB stick / disk**.
2. Choose the drive: check its name and size.
3. Choose the format and the name.

![Choosing the format](img/en/format.png)

| Format | When to choose it |
|---|---|
| FAT32 | recommended: everything can read it. Each file can be at most 4 GB |
| exFAT | if you have files larger than 4 GB |
| FAT16 | only for drives up to 2 GB, otherwise it is not listed |
| Linux ext4 | only for MiSTer and Linux: Windows can't read it |

4. Read the warning and choose **Go on**, then type the drive name you are shown (for example `sda`). Anything else cancels.

The MiSTer's own micro SD card can't be formatted from here.

## 9. Common problems

**The mouse pointer is too slow or too fast.** Item **8**, **Mouse speed**.

**The windows don't look right.** In item **8**, try changing **Window borders**, or set **Windows** to the classic ones, which only work with the keyboard.

**The USB drive is not listed.** Plug it in before opening the script, then open the script again. MiSTer only reads ROMs from `usb0` to `usb5`.

**The #Insert-Coin menu is empty, or many games are missing.** Run `update_all` first, then item I and item R again.

**A game doesn't start, or stops with a ROM error.** Use item 7 to see whether the ROM is missing and item 3 to see whether it is damaged. Item 2 downloads the missing ones.

**You see "WARNING: MiSTer uses ... and NOT ...".** MiSTer reads **only one** `mame` folder and gives priority to USB. If you have ROMs in two places, bring them together with item 5.

**I unplugged the USB drive and the games no longer start.** The ROMs are on that drive: plug it back in. To keep them on the micro SD card, move them with item 5.

**"Not enough space".** Free up some space, or choose a larger device with item 1.

**Some ROMs fail to download.** Usually the site they come from was busy. Run item 2 again later: it only downloads the missing ones.

**The screen is unreadable after a CRT test.** Wait: without confirmation the picture goes back by itself, within a minute at most. If you had already confirmed, connect over SSH, run `bash /media/fat/Scripts/insertcoin_manager.sh --crt-off` and restart the MiSTer.

## 10. Removing the script

1. If you turned on the CRT settings, turn them off first with item **C**, **Turn off**.
2. Delete `insertcoin_manager.sh` from the `Scripts` folder.

ROMs, games and the Insert-Coin menu stay where they are.

---

Technical details and command-line options are in the [technical notes](TECHNICAL.md). Insert-Coin is a project by [funkycochise](https://github.com/funkycochise/Insert-Coin).
