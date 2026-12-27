![Insert Coin ROM MAME => Insert-Coin Manager](.github/guide/img/banner.png)

# Insert-Coin Manager per MiSTer FPGA

**🇮🇹 [Italiano](#-italiano) · 🇬🇧 [English](#-english)**

Un solo script per la tua MiSTer: installa Insert-Coin, scarica e controlla le ROM, gestisce i file su micro SD e USB.<br>
One script for your MiSTer: installs Insert-Coin, downloads and checks the ROMs, manages files on micro SD and USB.

**⬇️ [Scarica l'ultima versione / Download the latest version](https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_manager.sh)** · [Novità / What's new](https://github.com/bonna79/Insert-Coin/releases/latest)

🌍 Italiano · English · Español · Français · Deutsch · 中文 · 日本語

📄 **PDF:** [Guida in italiano](.github/guide/Insert-Coin_Manager_Guida_IT.pdf) · [Guide in English](.github/guide/Insert-Coin_Manager_Guide_EN.pdf)

![Insert-Coin Manager](.github/guide/img/language.png)

---

## 🇮🇹 Italiano

### Cos'è

**Insert-Coin Manager** (`insertcoin_manager.sh`) è uno script per MiSTer FPGA con menu a finestre, da usare con mouse o tastiera. Parte dal progetto [Insert-Coin](https://github.com/funkycochise/Insert-Coin) di funkycochise, che crea un menu arcade ordinato per produttore, sistema e genere, e aggiunge tutto quello che serve per installarlo e gestirne le ROM.

### Cosa fa in più rispetto a Insert-Coin originale

| | Insert-Coin originale | Questo script |
|---|---|---|
| **Installazione** | va aggiunto a mano in `downloader.ini` | copi un solo file: scarica e installa lui Insert-Coin ufficiale |
| **Dove vanno le ROM MAME** | solo micro SD | micro SD o USB (da `usb0` a `usb5`), e le sposta dall'una all'altra |
| **Controllo delle ROM** | no | ogni file scaricato viene verificato. Trova ROM rovinate, mancanti e doppie |
| **Schermo CRT** | no | testo grande per menu e script sull'uscita VGA |
| **Mouse USB** | no | sì, in tutte le finestre |
| **Lingue** | solo inglese | italiano, inglese, spagnolo, francese, tedesco, cinese semplificato e giapponese: si sceglie dalle bandiere |
| **Gestione file** | no | copia, sposta, elimina, modifica testi e formatta chiavette USB |

I giochi, i core e il menu arcade restano quelli di Insert-Coin ufficiale, scaricati dal suo progetto.

### Installazione veloce

1. Esegui `update_all` almeno una volta: Insert-Coin crea il suo menu con i giochi già presenti.
2. [Scarica `insertcoin_manager.sh`](https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_manager.sh) e copia il file nella cartella `Scripts` della micro SD.
3. Sulla MiSTer apri **Scripts**, poi **insertcoin_manager**. La prima volta scegli la lingua dalla bandiera; per cambiarla usa la voce **L** o clicca la bandiera in alto a destra.
4. Con la voce **1** scegli micro SD o USB.
5. Con la voce **I** installa Insert-Coin. In **Cosa aggiornare** attiva **Scarica ROM MAME**, poi scegli **R** per avviare.

📖 **[Guida completa passo per passo](.github/guide/GUIDA_IT.md)**: cosa serve, primo avvio, tutte le voci del menu e problemi comuni. Anche in [PDF](.github/guide/Insert-Coin_Manager_Guida_IT.pdf).

### Schermate

![Menu principale](.github/guide/img/it/menu.png)

| Insert-Coin: setup e aggiornamento | Gestione risorse |
|---|---|
| ![Menu Insert-Coin](.github/guide/img/it/insertcoin.png) | ![Gestione risorse](.github/guide/img/it/files.png) |

### Buono a sapersi

- Lo script non sostituisce `update_all`, che serve ancora per i core e i giochi arcade di base.
- Per aggiornare usa la voce **I**, poi **R**. Lo script ufficiale `update_all_insertcoin` scarica le ROM MAME sempre sulla micro SD.
- Scarica solo le ROM che hai il diritto di usare.
- Su un CRT a 15 kHz cinese e giapponese non sono disponibili, perché le lettere sono troppo basse. In queste due lingue i messaggi fuori dalle finestre sono in inglese.
- Fino alla 1.8.0 lo script si chiamava `insertcoin_mame_storage.sh` (o `insertcoin_mame_storage_lingue.sh`). Copia quello nuovo e cancella i vecchi: le impostazioni restano.

---

## 🇬🇧 English

### What it is

**Insert-Coin Manager** (`insertcoin_manager.sh`) is a script for MiSTer FPGA with on-screen windows, used with a mouse or a keyboard. It builds on the [Insert-Coin](https://github.com/funkycochise/Insert-Coin) project by funkycochise, which creates an arcade menu sorted by manufacturer, system and genre, and adds everything you need to install it and manage its ROMs.

The windows are available in Italian, English, Spanish, French, German, Simplified Chinese and Japanese. You choose from the flags the first time you start the script.

### What it adds to the original Insert-Coin

| | Original Insert-Coin | This script |
|---|---|---|
| **Installation** | added by hand to `downloader.ini` | you copy one file, and it downloads and installs the official Insert-Coin |
| **Where MAME ROMs go** | micro SD only | micro SD or USB (`usb0` to `usb5`), and it can move them from one to the other |
| **ROM checks** | no | every downloaded file is verified. It finds damaged, missing and duplicate ROMs |
| **CRT screens** | no | large text for the menu and scripts on the VGA output |
| **USB mouse** | no | yes, in every window |
| **Languages** | English only | Italian, English, Spanish, French, German, Simplified Chinese and Japanese, chosen from the flags |
| **File management** | no | copy, move, delete, edit text files and format USB drives |

The games, the cores and the arcade menu are still those of the official Insert-Coin, downloaded from its project.

### Quick install

1. Run `update_all` at least once: Insert-Coin builds its menu from the games already there.
2. [Download `insertcoin_manager.sh`](https://github.com/bonna79/Insert-Coin/releases/latest/download/insertcoin_manager.sh) and copy the file to the `Scripts` folder of the micro SD card.
3. On the MiSTer open **Scripts**, then **insertcoin_manager**. The first time, choose your language from the flags; to change it later use item **L** or click the flag in the top right corner.
4. With item **1** choose micro SD or USB.
5. With item **I** install Insert-Coin. In **What to update** turn on **Download MAME ROMs**, then choose **R** to start.

📖 **[Full step-by-step guide](.github/guide/GUIDE_EN.md)**: what you need, first run, every menu item and common problems. Also as a [PDF](.github/guide/Insert-Coin_Manager_Guide_EN.pdf).

### Screens

![Main menu](.github/guide/img/en/menu.png)

| Insert-Coin: setup and update | File manager |
|---|---|
| ![Insert-Coin menu](.github/guide/img/en/insertcoin.png) | ![File manager](.github/guide/img/en/files.png) |

### Good to know

- The script does not replace `update_all`, which you still need for the cores and the basic arcade games.
- To update, use item **I**, then **R**. The official `update_all_insertcoin` script always downloads the MAME ROMs to the micro SD card.
- Only download ROMs you are entitled to use.
- On a 15 kHz CRT Chinese and Japanese are not available, because the letters are too low. In these two languages, messages outside the windows are in English.
- Up to 1.8.0 the script was called `insertcoin_mame_storage.sh` (or `insertcoin_mame_storage_lingue.sh`). Copy the new one and delete the old ones: your settings are kept.

---

## Crediti / Credits

- [Insert-Coin](https://github.com/funkycochise/Insert-Coin) di / by **funkycochise**: progetto originale / original project.
- [Dettagli tecnici e comandi / Technical notes and command line](.github/guide/TECHNICAL.md) (in inglese / in English).
- Licenza / License: [MIT](LICENSE).
