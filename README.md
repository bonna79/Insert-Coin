Insert-Coin script for Mister FPGA

## New here? Start with the guide / Sei nuovo? Parti dalla guida

| 🇬🇧 English | 🇮🇹 Italiano |
|---|---|
| **[Step-by-step guide](.github/guide/GUIDE_EN.md)**: what you need, how to install it, how to use it, with screenshots | **[Guida passo per passo](.github/guide/GUIDA_IT.md)**: cosa serve, come si installa, come si usa, con le schermate |
| 1. Run `update_all` at least once | 1. Esegui `update_all` almeno una volta |
| 2. Copy [`insertcoin_mame_storage.sh`](Scripts/insertcoin_mame_storage.sh) to the `Scripts` folder of the micro SD card | 2. Copia [`insertcoin_mame_storage.sh`](Scripts/insertcoin_mame_storage.sh) nella cartella `Scripts` della micro SD |
| 3. Open it from the MiSTer *Scripts* menu, item **I**: it installs the official Insert-Coin for you | 3. Aprilo dal menu *Scripts* della MiSTer, voce **I**: installa Insert-Coin ufficiale al posto tuo |

This is the only file you need: the manual installation described below (`downloader.ini`) is not required.
Ti basta questo file: l'installazione manuale descritta più sotto (`downloader.ini`) non è necessaria.

---

Aims of the projet : 

1. First Main goal is to build a custom folder inside _Arcade Folder. 
This folder is named "_Insert Coin" and contains several Systems and Editors:
![image](https://user-images.githubusercontent.com/29161585/202754827-3752611c-086f-493e-a91a-ae759f3b3fe3.png)

The folder is built according to the existing mra inside _Arcade folder.
So if beta cores are installed manually, they can be recognized if supported.
rndmnkiii, pierco, jotego, raki, coinop collection, wickerwaka

2. Custom Main Mister feature.
Running insertcoin will install a custom Mister will provide the ability to hide rom loading progress bar.
For more details: https://github.com/funkycochise/Main_MiSTer/wiki

3. Additional arcade cores and mras.
Running insertcoin will install additional arcade cores.
In example SEGASYS1/SEGASYS2

3. Download of arcade mame roms.
Running insertcoin will download mame roms and neogeo if they are missing.

4. Update of latest console core version (nightlies)

How to Install:
Insert Coin relies on update_all to perform core, mras and script installation.
In downloader.ini add the following entry :
<br>
`[funkycochise/Insert-Coin]`
<br>
`db_url = https://raw.githubusercontent.com/funkycochise/Insert-Coin/db/db.json.zip`
<br>
<br>
Run update_all : you will notice insert coin in the log.
then run update_all_insertcoin

script will download a default /media/fat/Scripts/#insertcoin/setup.ini 
<br>
you can custimize later for set up how insert-coin script will behave
<br>
script will download a default /media/fat/Scripts/#insertcoin/names.ini
<br>
you can customize folder names 
<br>
py version (january 2026 : involves a python setup/launcher application).
<br>
this will allow to configure and run the script easily.
the application will create setup.ini and names.ini if not existing, and update them if necessary,
so your previous setup won't be overwritten anymore.
<br>
![Capture de l'application](https://github.com/funkycochise/Insert-Coin_Res/blob/main/py2.png)

> **Warning:** ` update_all_insertcoin.sh doesn't work when launched from analogue output.
therefore, if you have to bypass the GUI, use update_all_insertcoin_legacy.sh instead.
### Resources added

- Neogeo MGL games
- Battletoads
- Irem M92 (dedicated turbo version)
- Coin-Op collection games (ctribe, ddragon3, agallet, mazinger, sailormoon, tmnt2, twincobra, wwfwfest)
- Sega System 2 fixed games
- VsNES arcade version of NES games
- Various MRAs for other arcade games


### MAME ROMs on micro SD or USB (`insertcoin_mame_storage.sh`)

Run **insertcoin_mame_storage** from the MiSTer *Scripts* menu (file
`/media/fat/Scripts/insertcoin_mame_storage.sh`). Menu (Italian):

| Voce | What it does |
|---|---|
| Scegli destinazione | micro SD (`/media/fat`, default) or a mounted USB drive `/media/usb0` … `/media/usb5`; ROMs go to `<device>/games/mame` |
| Scarica / aggiorna ROM MAME | downloads **only** the Insert-Coin MAME ROMs (list taken from `update/mame.sh` + `update/mame_cv1k.sh`) |
| I – Insert-Coin: setup e aggiornamento | all the options of the original Insert-Coin setup in the same windows, install / update of the official Insert-Coin files and the full update run (see below) |
| C – Impostazioni CRT | big, progressive text for the MiSTer menu and scripts on a CRT (VGA output, 15/31 kHz), with a 10 second test and automatic revert (see below) |
| G – Gestione risorse | two-panel file manager (micro SD / USB), text editor and USB formatting (see below) |
| Verifica integrità | checks size + MD5 against archive.org metadata and tests every zip; bad files can be re-downloaded (the old file is kept until the new one is verified). **Veloce** (default) only reads ROMs that are new or whose size/date changed since the last good check (ROM database); **Completa** re-reads everything |
| Cerca ed elimina duplicati | removes empty files, wget leftovers (`x.zip.1`), identical case-variants and identical copies in mame folders MiSTer does not use; files that differ are only reported |
| Migra cartella games/mame | moves a whole mame folder to another device: copy → read back → MD5 compare → delete original. When both devices have a different copy of the same ROM, the better one is kept in the destination (readable zip > MD5 of the Insert-Coin archive > part CRCs requested by the .mra files > bigger file); the discarded copies stay in the source folder and you are asked whether to delete them |
| ROM non usate da MiSTer | for mame folders MiSTer ignores (e.g. the SD after choosing USB): move them to the active folder, delete only the copies already present there, or delete everything (double confirmation, "No" preselected) |
| Verifica file MRA | checks that every `zip="…"` of every `.mra` exists in the mame folder MiSTer really uses and that the zip contains every part CRC the `.mra` asks for (the `md5` of an `.mra` is computed by MiSTer on the assembled ROM, not on the zip). Dead symbolic links and linked folders are skipped and listed. A database (`mame_storage/mra_db.json`) remembers every .mra and zip already read, so later runs only read what was added or changed |
| Storico, errori e registro | history of every operation (summaries, newest first), every error recorded, ROM database status (verified, bad, present but never verified, missing) and the technical log |
| Impostazioni | saved immediately in `/media/fat/Scripts/#insertcoin/mame_storage.ini` |

Long jobs (download, verify, duplicates, migration, MRA check) run behind a progress window with a 0–100% bar and the current file; the details are shown at the end.

**ROM database and history.** `mame_storage/rom_db.tsv` keeps, for every ROM
checked or downloaded: path, size, date, MD5, result (ok / bad + reason), when
and by which operation. Download, verify, re-download, migration (the entry
follows the file), duplicate and unused-ROM deletion keep it up to date; it is
an append-only journal, so an interrupted job keeps what it already checked.
`mame_storage/history.log` records every event (downloaded, error, replaced,
deleted) and a summary line per operation; it is trimmed to the last 20000
lines.

Every download goes to a temporary file on the destination drive, is checked
(size, MD5, zip test, read back from the device after flushing the cache, up to
N retries) and only then renamed to its final name, so a half-written ROM never
appears in `games/mame`.

**How .mra files find the ROMs.** An `.mra` only contains zip names, no path.
MiSTer (Main_MiSTer `findPrefixDir`) uses **one** mame folder: the first that
exists among `/media/usb0..5/mame`, `/media/usb0..5/games/mame`,
`/media/network/...`, `/media/fat/cifs/...`, `/media/fat/mame`,
`/media/fat/games/mame`. So all ROMs must live in that folder: the script shows
which folder is active, warns when another folder takes priority, and offers to
migrate. No `.mra` has to be edited.

To update, use menu **I**, item **R** (`--ic-update`): it downloads the MAME ROMs
to the chosen destination. The official `update_all_insertcoin` (the one installed
by item **U** or by `update_all`) does not know this setting and always downloads
the MAME ROMs to the micro SD. Only the modified scripts in this repository
(`update/mame.sh`, `update/mame_cv1k.sh`, `neogeo.sh`, `pre.sh`, `res.sh`,
`install_res.sh`, `install_local.sh`, `suppr_mame_roms.sh`) follow the chosen
destination, or the folder MiSTer really reads, and they are replaced by the
official ones at the first install / update. With them, if the chosen USB drive
is not plugged in, the MAME download is skipped instead of filling the SD card.

**Merged ROMs are kept.** A zip that differs from the archive.org copy (for
example one you merged yourself with several regions / versions of the same
game) is no longer reported as bad. The verification tests the whole zip (every
CRC, no extra data after the end of the archive) and keeps it when it holds
every part CRC the `.mra` files ask for, or when it is bigger than the
archive.org copy (a merge). It is stored as `MERGE` in the ROM database
("VERIFICA TENUTA" in the history), listed at the end of the check, and is
never marked bad, re-downloaded or replaced. Only damaged zips, or smaller ones
missing CRCs requested by the `.mra` files, stay "non valide".

#### I – Insert-Coin setup and update

Insert-Coin does not have to be installed separately any more: if it is
missing, menu **I** offers to install it.

- **Install / update (U, `--ic-install`)**: the files come from the official
  Insert-Coin list, the same one `update_all` uses (the
  `[funkycochise/Insert-Coin]` entry of `downloader.ini`, which can stay where
  it is). Only new or changed files are downloaded, each one checked against
  the size and MD5 of the list; replaced files are backed up in
  `mame_storage/icinst/backup_<date>`. The list may only write Insert-Coin
  files (`Scripts/#insertcoin/`, `Scripts/#insertcoin_maint/`,
  `Scripts/update_all_insertcoin*.sh`, `names.py`): anything else (other paths,
  `..`, other sites) makes the whole list be refused and nothing is touched.
  `setup.ini` and `names.ini` are never overwritten, only missing keys are added.
- **Setup options**, saved in `Scripts/#insertcoin/setup.ini` in the same format
  as the original `setup.py`: what to update (Insert-Coin menu / MRAs, extra
  arcade cores, console and computer cores, MAME / Neo Geo / Game & Watch ROMs,
  Main MiSTer beta), Single / Dual SDRAM cores, console cores, cleanup, menu
  folders and categories, defaults.
- **Neo Geo and Game & Watch** ROMs go to the folder MiSTer really uses (same
  rule as `games/mame`: USB first, then SD), or to a chosen SD / USB device;
  each file is checked against archive.org size and MD5, `romsets.xml` is
  updated with a backup. When Neo Geo moves to USB the existing SD folder is
  first copied and verified (after asking); originals are never deleted.
- **AVVIA AGGIORNAMENTO (R, `--ic-update`)** shows what will be done and asks,
  then: updates the Insert-Coin files from the official list (if the network
  is down it goes on with the installed ones), runs the original `run.sh` with
  its ROM and Main options switched off (restored right after, and on the next
  start if the MiSTer is switched off in the middle), downloads the MAME,
  Neo Geo and Game & Watch ROMs to the right folder with the usual checks, and
  for Main beta checks that the file is a real MiSTer ARM program, keeps
  `MiSTer.bak` and asks before rebooting (never reboots by itself).

#### C – CRT settings

Uses the MiSTer option `fb_terminal=2`: the console (menu and scripts) becomes
640x240 progressive with big text. The script writes it in a marked `[Menu]`
block at the end of `MiSTer.ini`, so it only affects the menu and scripts, not
cores and games.

| Choice | VGA output | Text |
|---|---|---|
| 15 kHz NTSC 60 Hz (recommended, tested on a real CRT) | 640x240 progressive | 80x30 |
| 31 kHz VGA 60 Hz (not yet tested on real hardware) | 640x480 progressive | 80x30 |
| Disattiva | as before | |

- Every choice is shown live for 10 seconds: without **Tieni** everything goes
  back and `MiSTer.ini` is not touched. When the frequency changes the MiSTer
  menu is restarted; reopen the script within 60 seconds to confirm, otherwise
  it reverts by itself.
- PAL 50 Hz modes (640x288, 640x576) are not offered: they break the picture on
  MiSTer. An active one is still recognised and can be turned off.
- HDMI always shows the same menu picture as VGA (scaled). It does not work
  with `vga_scaler=1` or `direct_video=1` (the script says so).
- Emergency: `insertcoin_mame_storage.sh --crt-off` over SSH, or delete the
  block starting with `; >>> insertcoin_mame_storage` at the end of
  `MiSTer.ini` (the original is saved once as `MiSTer.ini.ms_crt_orig`).

#### G – File manager, text editor, USB format (1.6.0)

- **Mouse**: every window works with a USB mouse (orange block pointer) as well
  as with the keyboard. Speed, window borders and the classic keyboard-only
  `dialog` windows can be chosen in *Impostazioni*.
- **File manager** (`--files`): micro SD and USB side by side; copy, cut, paste,
  move, delete, rename, new folder, from the right-click menu or F-keys. Every
  operation is confirmed first, copies are read back and compared (MD5), and a
  move deletes the originals only after all copies are verified. Existing files
  are never overwritten without asking; MiSTer system files need a second
  confirmation.
- **Text editor** (`--edit FILE`): keeps line endings and encoding, saves
  through a verified temporary file and keeps the original as `.bak`. Binary
  files are not opened.
- **USB format**: FAT32, exFAT, FAT16 (up to 2 GB) or Linux ext4, USB drives
  only, never the micro SD; needs two confirmations, the second by typing the
  drive name.

**Other fixes in 1.5.0.** Colour codes such as `^[[0;34m` no longer appear in
the windows (MiSTer's busybox `sed` has no `\x1b`); during long downloads the
MB received of the current file are shown under the bar; the progress line no
longer sticks to the next output line over SSH.

Command line: `--download`, `--verify [--full]`, `--history`, `--db-status`,
`--duplicates [--yes]`, `--check-mra`, `--insertcoin`, `--ic-install`,
`--ic-update`, `--neogeo [--copy]`, `--gnw [--copy]`, `--crt`, `--crt-off`,
`--files`, `--edit FILE`,
`--print-mame-dir`, `--print-dest`, `--status`, `--help`.
