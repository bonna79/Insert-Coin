# Guida: installare e usare lo script Insert-Coin ROM MAME

🇬🇧 [Read this guide in English](GUIDE_EN.md) · [Torna alla pagina principale](../../README.md)

Questa guida è per chi parte da zero. Vale per la versione **1.5.0** dello script `insertcoin_mame_storage.sh`.

1. [A cosa serve](#1-a-cosa-serve)
2. [Cosa ti serve](#2-cosa-ti-serve)
3. [Installazione](#3-installazione)
4. [Primo avvio, passo per passo](#4-primo-avvio-passo-per-passo)
5. [Giocare](#5-giocare)
6. [Tenere tutto aggiornato](#6-tenere-tutto-aggiornato)
7. [Tutte le voci del menu](#7-tutte-le-voci-del-menu)
8. [Problemi comuni](#8-problemi-comuni)
9. [Togliere lo script](#9-togliere-lo-script)

## 1. A cosa serve

Insert-Coin crea sulla MiSTer un menu arcade ordinato per produttore, sistema e genere. Questo script è un unico programma, con menu a finestre, che:

- **installa Insert-Coin ufficiale** e lo tiene aggiornato: non devi installarlo a parte;
- **scarica le ROM MAME** e controlla che ogni file sia integro;
- mette le ROM sulla **micro SD oppure su un disco o una chiavetta USB**, e le sposta dall'una all'altra;
- scarica, se vuoi, anche le ROM Neo Geo e i Game & Watch;
- rende leggibili menu e script su un **televisore o monitor CRT**.

Lo script non sostituisce `update_all`, che resta lo strumento con cui la MiSTer scarica i core e i giochi arcade di base.

## 2. Cosa ti serve

| Cosa | Note |
|---|---|
| Una MiSTer funzionante | con la sua micro SD |
| Connessione a internet | la MiSTer deve essere collegata con cavo o Wi-Fi |
| Una tastiera USB | per muoversi nelle finestre dello script |
| `update_all` già eseguito almeno una volta | Insert-Coin costruisce il suo menu con i giochi che trova nella cartella `_Arcade`. Se è vuota, il menu resta vuoto. Se non hai ancora `update_all`, segui le [istruzioni ufficiali](https://github.com/theypsilon/Update_All_MiSTer#readme) |
| Spazio libero | le ROM sono più di 1600 file. Prima di scaricare, lo script calcola lo spazio che serve e si ferma se non basta |
| Disco o chiavetta USB (facoltativo) | utile se la micro SD è piccola |

Scarica solo le ROM che hai il diritto di usare secondo le leggi del tuo paese.

## 3. Installazione

Devi copiare **un solo file** nella cartella `Scripts` della micro SD. Scegli il modo che preferisci.

### Modo A: dal computer

1. Apri la [pagina dello script](../../Scripts/insertcoin_mame_storage.sh) e premi il pulsante **Download raw file** (la freccia verso il basso, in alto a destra).
2. Copia il file `insertcoin_mame_storage.sh` nella cartella `Scripts` della micro SD. Puoi farlo in due modi:
   - spegni la MiSTer, metti la micro SD nel computer e copia il file;
   - oppure, senza togliere la SD, collegati alla MiSTer con un programma SFTP come FileZilla o WinSCP e copia il file in `/media/fat/Scripts/`. Se non li hai cambiati, l'utente è `root` e la password è `1`.

Il nome deve restare esattamente `insertcoin_mame_storage.sh`. Non aprire e salvare il file con il Blocco note di Windows: potrebbe rovinarlo.

### Modo B: con un comando (SSH)

Collegati alla MiSTer con SSH e incolla questa riga:

```bash
curl -fL --create-dirs -o /media/fat/Scripts/insertcoin_mame_storage.sh https://raw.githubusercontent.com/bonna79/Insert-Coin/main/Scripts/insertcoin_mame_storage.sh
```

## 4. Primo avvio, passo per passo

**Tasti:** frecce per muoverti, `INVIO` per confermare, `TAB` per passare da un pulsante all'altro, `SPAZIO` per attivare o disattivare un'opzione, `ESC` per tornare indietro.

### Passo 1: apri lo script

Dal menu principale della MiSTer premi `F12`, apri **Scripts** e scegli **insertcoin_mame_storage**. Compare il menu principale:

![Menu principale dello script](img/menu.png)

### Passo 2: scegli dove mettere le ROM (voce 1)

Scegli **1, Scegli destinazione**, poi la micro SD (`/media/fat`) oppure la periferica USB (`/media/usb0`, `/media/usb1` e così via, fino a `usb5`).

![Scelta della destinazione](img/destination.png)

Le ROM andranno nella cartella `games/mame` del dispositivo scelto. Se hai già ROM in un'altra cartella, lo script ti chiede se vuoi spostarle. Per la micro SD puoi anche saltare questo passo, perché è già la scelta predefinita.

### Passo 3: installa Insert-Coin (voce I)

Scegli **I, Insert-Coin: setup e aggiornamento**. Se Insert-Coin non c'è ancora, lo script propone di installarlo. Rispondi **Yes**.

![Richiesta di installare Insert-Coin](img/install.png)

Alla fine vedi l'elenco dei file installati e la riga **Risultato**, che deve indicare **0 errori**. Premi `INVIO` e si apre il menu di Insert-Coin:

![Menu di Insert-Coin](img/insertcoin.png)

### Passo 4: scegli cosa scaricare (voce 1 del menu Insert-Coin)

Scegli **1, Cosa aggiornare**. Attiva le opzioni con `SPAZIO` (l'asterisco vuol dire attiva) e salva con `INVIO`.

![Opzioni di aggiornamento](img/options.png)

| Opzione | Cosa fa | All'inizio |
|---|---|---|
| `insertcoin_menu` | crea il menu arcade Insert-Coin | attiva: **lasciala attiva** |
| `additional_res` | aggiunge altri core e giochi arcade | spenta |
| `console_core` | aggiorna i core di console e computer | spenta |
| `mame_rom` | scarica le ROM MAME | spenta: **attivala**, senza ROM i giochi non partono |
| `neo_rom` | scarica le ROM Neo Geo | spenta |
| `gnw_rom` | scarica i Game & Watch | spenta |
| `main_mister` | sostituisce il programma principale della MiSTer con la versione beta di Insert-Coin | spenta: se non sai cos'è, **lasciala spenta** |

Se nella MiSTer hai due moduli SDRAM, controlla anche la voce **2, Core**.

### Passo 5: avvia (voce R)

Scegli **R, AVVIA AGGIORNAMENTO INSERT-COIN**. Lo script mostra un riepilogo: controlla che la cartella delle ROM sia quella giusta e rispondi **Yes**.

![Riepilogo prima di partire](img/summary.png)

Il primo download delle ROM può durare molto, secondo la tua connessione. Una barra mostra l'avanzamento:

![Avanzamento del download](img/download.png)

Se si interrompe, ripeti la voce R: le ROM già scaricate non vengono riprese da capo.

Alla fine controlla la riga **Fine**, che indica quante ROM sono state scaricate e quanti errori ci sono stati:

![Esito del download](img/result.png)

## 5. Giocare

Esci dallo script e torna al menu della MiSTer. Trovi una nuova cartella **#Insert-Coin** nel menu principale, con i giochi divisi per produttore, sistema e genere. Scegli un gioco e premi `INVIO`.

La cartella viene cancellata e ricreata a ogni aggiornamento: non metterci file tuoi.

## 6. Tenere tutto aggiornato

1. Esegui `update_all`, come al solito.
2. Apri **insertcoin_mame_storage**, voce **I**, poi **R**.

La voce R aggiorna anche i file di Insert-Coin e scarica solo le ROM che mancano.

> **Attenzione:** usa la voce R e non lo script `update_all_insertcoin`. Quello ufficiale scarica le ROM MAME sempre sulla micro SD, anche se hai scelto l'USB.

Per aggiornare questo script, ripeti l'[installazione](#3-installazione) e sostituisci il file. Le tue impostazioni restano.

## 7. Tutte le voci del menu

### Menu principale

| Voce | Quando usarla |
|---|---|
| **1** Scegli destinazione | per decidere se tenere le ROM MAME su micro SD o USB |
| **2** Scarica / aggiorna ROM MAME | per scaricare solo le ROM MAME mancanti, senza aggiornare il resto |
| **I** Insert-Coin: setup e aggiornamento | per installare, configurare e aggiornare Insert-Coin |
| **C** Impostazioni CRT | se usi un CRT collegato all'uscita VGA e le scritte sono troppo piccole. Ogni scelta si prova per 10 secondi e senza conferma torna tutto come prima |
| **3** Verifica integrità ROM presenti | se un gioco non parte: trova le ROM rovinate e propone di riscaricarle |
| **4** Cerca ed elimina duplicati | per liberare spazio. Prima di cancellare chiede conferma |
| **5** Migra cartella games/mame | per spostare tutte le ROM, ad esempio da micro SD a USB. Ogni file viene copiato e confrontato prima di cancellare l'originale |
| **6** ROM non usate da MiSTer | se hai ROM rimaste in una cartella che la MiSTer non legge |
| **7** Verifica file MRA | per sapere a quali giochi manca la ROM |
| **8** Impostazioni | controlli e numero di tentativi. I valori iniziali vanno bene per tutti |
| **9** Storico, errori e registro | per vedere cosa è stato fatto e quali errori ci sono stati |

### Menu I (Insert-Coin)

| Voce | Cosa fa |
|---|---|
| **1** Cosa aggiornare | le opzioni del [passo 4](#passo-4-scegli-cosa-scaricare-voce-1-del-menu-insert-coin) |
| **2** Core | versione dei core per uno (Single) o due (Dual) moduli SDRAM |
| **3** Core console da aggiornare | quali console aggiornare, se `console_core` è attiva |
| **4** Pulizia | elimina vecchi file durante l'aggiornamento. Tutto spento all'inizio |
| **5** Cartelle e categorie del menu | quali cartelle e generi mostrare in #Insert-Coin |
| **6** Neo Geo e Game & Watch su | dove salvarli. All'inizio nello stesso dispositivo delle ROM MAME |
| **7** Ripristina i valori predefiniti | riporta le opzioni di Insert-Coin come all'inizio |
| **N** / **G** | scarica solo le ROM Neo Geo / solo i Game & Watch |
| **U** Installa / aggiorna i file di Insert-Coin | installa o aggiorna solo i file di Insert-Coin, senza scaricare ROM |
| **R** AVVIA AGGIORNAMENTO | esegue tutto quello che hai scelto |

## 8. Problemi comuni

**La periferica USB non compare.** Collegala prima di aprire lo script, poi riaprilo. La MiSTer legge le ROM solo da `usb0` a `usb5`.

**Il menu #Insert-Coin è vuoto o mancano molti giochi.** Esegui prima `update_all`, poi di nuovo voce I e voce R.

**Un gioco non parte o si ferma con un errore sulla ROM.** Usa la voce 7 per vedere se la ROM manca e la voce 3 per vedere se è rovinata. La voce 2 scarica quelle mancanti.

**Compare "ATTENZIONE: MiSTer usa ... e NON ...".** La MiSTer legge **una sola** cartella `mame` e dà la precedenza all'USB. Se hai ROM in due posti, riuniscile con la voce 5.

**Ho scollegato l'USB e i giochi non partono più.** Le ROM sono su quella periferica: ricollegala. Per tenerle sulla micro SD, spostale con la voce 5.

**"Spazio insufficiente".** Libera spazio oppure scegli un dispositivo più grande con la voce 1.

**Alcune ROM danno errore durante il download.** Di solito il sito da cui arrivano era occupato. Ripeti la voce 2 più tardi: scarica solo quelle mancanti.

**Dopo una prova CRT lo schermo non si vede.** Aspetta: senza conferma l'immagine torna da sola come prima, al massimo dopo un minuto. Se hai già confermato, collegati con SSH, esegui `bash /media/fat/Scripts/insertcoin_mame_storage.sh --crt-off` e riavvia la MiSTer.

## 9. Togliere lo script

1. Se hai attivato le impostazioni CRT, disattivale prima con la voce **C**, **Disattiva**.
2. Cancella `insertcoin_mame_storage.sh` dalla cartella `Scripts`.

ROM, giochi e menu Insert-Coin restano dove sono.

---

Dettagli tecnici e comandi da terminale sono nella [pagina principale](../../README.md#mame-roms-on-micro-sd-or-usb-insertcoin_mame_storagesh) (in inglese). Insert-Coin è un progetto di [funkycochise](https://github.com/funkycochise/Insert-Coin).
