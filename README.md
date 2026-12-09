Insert-Coin script for Mister FPGA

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

When the script is installed, `update_all_insertcoin` (`update/mame.sh`,
`update/mame_cv1k.sh`) downloads to the same destination with the same checks
(can be turned off in *Impostazioni*). If the chosen USB drive is not plugged
in, the MAME download is skipped instead of filling the SD card. The other
scripts that touched `/media/fat/games/mame` directly (`neogeo.sh`, `pre.sh`,
`res.sh`, `install_res.sh`, `install_local.sh`, `suppr_mame_roms.sh`) now use
the folder MiSTer really reads.

Command line: `--download`, `--verify [--full]`, `--history`, `--db-status`,
`--duplicates [--yes]`, `--check-mra`,
`--print-mame-dir`, `--print-dest`, `--status`, `--help`.
