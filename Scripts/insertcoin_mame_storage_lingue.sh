#!/bin/bash
# =============================================================================
#  Insert-Coin - MAME ROM storage manager (MiSTer FPGA)
#
#  On-screen menu to:
#   - choose where MAME ROMs are stored: micro SD (/media/fat, default) or a
#     connected USB device (/media/usb0 ... /media/usb5) -> <device>/games/mame
#   - download ONLY the Insert-Coin MAME ROMs to that location, with
#     integrity checks (size + MD5 from archive.org, zip test, read-back
#     check after writing, retries)
#   - verify the ROMs already present
#   - find and remove duplicate ROMs
#   - migrate the whole games/mame folder to another device
#   - check that every .mra file resolves to an existing ROM zip
#   - keep a ROM database (rom_db.tsv: the quick verification only reads new
#     or changed ROMs) and a history of every operation (history.log)
#   - keep all settings in mame_storage.ini (edited from the menu)
#   - keep merged ROMs (several regions / other version, bigger than the
#     archive.org copy): never "bad", never re-downloaded or replaced
#   - Insert-Coin setup menu (setup.ini options, same GUI), install / update of
#     the official Insert-Coin files and update run (run.sh), Neo Geo and
#     Game & Watch ROMs also on USB
#   - CRT settings for the menu / scripts picture on the VGA output (15/31 kHz)
#   - every window also works with a USB mouse; "Gestione risorse": two panel
#     file manager (SD / USB), text editor, format a USB disk
#   - seven languages (Italian, English, Spanish, French, German, Simplified
#     Chinese, Japanese): asked with flags the first time, changed later from
#     the main menu (item L)
#
#  How MiSTer finds MAME ROMs (Main_MiSTer: file_io.cpp findPrefixDir() and
#  support/arcade/mra_loader.cpp set_arcade_root()):
#   MiSTer uses ONE mame folder only: the first existing one in this order
#     /media/usb0..usb5/mame, /media/usb0..usb5/games/mame,
#     /media/network/mame, /media/network/games/mame,
#     /media/fat/cifs/mame, /media/fat/cifs/games/mame,
#     /media/fat/mame, /media/fat/games/mame
#   and an .mra entry zip="pacman.zip" is loaded from <that folder>/pacman.zip.
#   The .mra files only contain zip names (no device path), so they point to
#   the right place as long as all ROMs are in that "active" folder. This
#   script makes sure the folder you choose is the active one.
#
#  Usage:
#   insertcoin_mame_storage_lingue.sh               interactive menu
#   insertcoin_mame_storage_lingue.sh --download    download missing ROMs (no menu)
#   insertcoin_mame_storage_lingue.sh --verify [--full]  verify ROMs already present
#                                            (--full also re-reads unchanged ROMs)
#   insertcoin_mame_storage_lingue.sh --history     operation history and errors
#   insertcoin_mame_storage_lingue.sh --insertcoin  Insert-Coin setup menu (setup.ini) and update
#   insertcoin_mame_storage_lingue.sh --ic-update   Insert-Coin update without menu (run.sh + ROMs)
#   insertcoin_mame_storage_lingue.sh --ic-install  install / update only the Insert-Coin files (official list)
#   insertcoin_mame_storage_lingue.sh --neogeo | --gnw   Neo Geo ROMs / Game & Watch (SD or USB)
#   insertcoin_mame_storage_lingue.sh --crt         CRT settings (VGA output of menu and scripts)
#   insertcoin_mame_storage_lingue.sh --crt-off     emergency: remove the CRT settings from MiSTer.ini
#   insertcoin_mame_storage_lingue.sh --files       "Gestione risorse": file manager SD / USB (mouse)
#   insertcoin_mame_storage_lingue.sh --edit FILE   DOS style text editor (keeps line endings, .bak)
#   insertcoin_mame_storage_lingue.sh --language [it|en|es|fr|de|zh|ja]   choose the language
#                                            (MS_LANG=en in the environment: this run only)
#   insertcoin_mame_storage_lingue.sh --db-status   ROM database summary
#   insertcoin_mame_storage_lingue.sh --duplicates [--yes]  report (and remove) duplicates
#   insertcoin_mame_storage_lingue.sh --check-mra   check .mra -> ROM resolution
#   insertcoin_mame_storage_lingue.sh --print-mame-dir   folder MiSTer actually uses
#   insertcoin_mame_storage_lingue.sh --print-dest       configured destination folder
#   MS_LIB_ONLY=1 source insertcoin_mame_storage_lingue.sh   load functions only
# =============================================================================

MS_VERSION="1.8.0"

# ----- paths (overridable through the environment, used by the test suite) --
MS_BASE="${MS_BASE:-/media/fat}"
MS_MEDIA="${MS_MEDIA:-/media}"
MS_MOUNTS_FILE="${MS_MOUNTS_FILE:-/proc/mounts}"
MS_IC_DIR="${MS_IC_DIR:-$MS_BASE/Scripts/#insertcoin}"
MS_INI="${MS_INI:-$MS_IC_DIR/mame_storage.ini}"
MS_WORK="${MS_WORK:-$MS_IC_DIR/mame_storage}"
MS_LOG="${MS_LOG:-$MS_WORK/mame_storage.log}"
MS_ARCADE_DIRS="${MS_ARCADE_DIRS:-}"
MS_DROP_CACHES="${MS_DROP_CACHES:-/proc/sys/vm/drop_caches}"

MS_ARCHIVE_ITEM="${MS_ARCHIVE_ITEM:-insert_coin_mame}"
MS_ARCHIVE_URL="${MS_ARCHIVE_URL:-https://archive.org/download/$MS_ARCHIVE_ITEM}"
MS_META_URL="${MS_META_URL:-$MS_ARCHIVE_URL/${MS_ARCHIVE_ITEM}_files.xml}"
MS_LIST_URL="${MS_LIST_URL:-https://raw.githubusercontent.com/funkycochise/Insert-Coin/main/Scripts/%23insertcoin/update}"
MS_LIST_FILES="mame.sh mame_cv1k.sh"

MS_TMP_NAME=".ms_tmp"
MS_USB_MAX=5          # MiSTer only looks at usb0..usb5

# ----- colours (prefixed: this file can be sourced by other scripts) --------
MS_C_RED='\033[0;31m'
MS_C_GREEN='\033[0;32m'
MS_C_YELLOW='\033[1;33m'
MS_C_BLUE='\033[0;34m'
MS_C_NC='\033[0m'

# ----- defaults --------------------------------------------------------------
ms_config_defaults() {
   MS_CFG_TARGET="$MS_BASE"
   MS_CFG_VERIFY_MD5=1
   MS_CFG_VERIFY_ZIP=1
   MS_CFG_VERIFY_READBACK=1
   MS_CFG_RETRIES=3
   MS_CFG_USE_IN_INSERTCOIN=1
   MS_CFG_DUP_AFTER_DOWNLOAD=0
   MS_CFG_PACK_TARGET=""
   MS_CFG_UI=mouse
   MS_CFG_MOUSE_SPEED=3
   MS_CFG_UI_BORDERS=auto
   MS_CFG_LANG=""       # not chosen yet: asked when the menu starts
}

# =============================================================================
#  Languages
#   The texts in the script are the Italian ones and are also the keys of the
#   table ms_lang_table (end of the file). ms_t "text with {1} {2}" value value
#   prints the text in the chosen language with the values in place; a text
#   that is not in the table is shown in Italian. File names, history keywords
#   (RIEPILOGO, ERRORE...) and everything written for the machine never change.
#
#   What the screen can show is asked once to the window engine (--probe):
#   accented letters need a console in UTF-8 mode, else they become plain ones;
#   the Linux console has no Chinese / Japanese characters, the windows draw them
#   on /dev/fb0. Where that is not possible (15 kHz CRT with 8 dot letters, classic
#   windows) those two languages become English, and so does what is printed on
#   the console outside the windows (MS_TTY_EN).
# =============================================================================
MS_LANGS="it en es fr de zh ja"
declare -A MS_TR=() MS_TR_EN=()
MS_LANG_ON=it                # the language in use
MS_LANG_KEY=it               # the table loaded
export MS_LANG_FILE=""       # the same texts for the python parts
MS_TTY_EN=0                  # 1 = Chinese / Japanese only inside the windows
MS_WINDOWS=0                 # 1 = this run uses the windows (menu)
MS_SHOWS=""                  # "utf8=1 cjk=1": what the screen can show

ms_lang_valid() { case "$1" in it|en|es|fr|de|zh|ja) return 0 ;; *) return 1 ;; esac; }

ms_lang_name() {   # code [console] : "console" = printed outside the windows
   local n
   if [ "${2:-}" = console ] && [ "${TERM:-}" = linux ]; then
      case "$1" in zh) echo "Chinese"; return ;; ja) echo "Japanese"; return ;; esac
   fi
   case "$1" in en) n="English" ;; es) n="Español" ;; fr) n="Français" ;; de) n="Deutsch" ;; zh) n="中文" ;; ja) n="日本語" ;; *) n="Italiano" ;; esac
   case "$MS_SHOWS" in utf8=0*) n="${n//ñ/n}"; n="${n//ç/c}" ;; esac
   echo "$n"
}

ms_screen_shows() {  # -> MS_SHOWS (asked once; only a Linux console has limits)
   [ -z "$MS_SHOWS" ] || return 0
   case "${MS_LETTERS:-}" in ascii) MS_SHOWS="utf8=0 cjk=0"; return 0 ;; all) MS_SHOWS="utf8=1 cjk=1"; return 0 ;; esac
   if [ "${TERM:-}" = linux ] && { [ -t 0 ] || [ -t 1 ] || [ -t 2 ]; }; then
      if ms_ui_prepare 2>/dev/null; then MS_SHOWS=$(ms_ui_run --probe 2>/dev/null); fi
      case "$MS_SHOWS" in utf8=[01]" cjk="[01]) ;; *) MS_SHOWS="utf8=0 cjk=0" ;; esac
   else
      MS_SHOWS="utf8=1 cjk=1"
   fi
}

ms_cjk_ok() {  # Chinese / Japanese can be read here?
   ms_screen_shows
   case "$MS_SHOWS" in *cjk=1) ;; *) return 1 ;; esac
   [ "${TERM:-}" = linux ] || return 0
   [ "$MS_WINDOWS" = 1 ] && [ -z "${MS_NO_DIALOG:-}" ] && ms_ui_engine_on
}

ms_plain_letters() {  # accented letters -> plain ones
   sed 's/ä/ae/g; s/ö/oe/g; s/ü/ue/g; s/Ä/Ae/g; s/Ö/Oe/g; s/Ü/Ue/g; s/ß/ss/g; s/¿//g; s/¡//g
      s/á/a/g; s/à/a/g; s/â/a/g; s/é/e/g; s/è/e/g; s/ê/e/g; s/ë/e/g; s/í/i/g; s/î/i/g; s/ï/i/g; s/ó/o/g; s/ô/o/g
      s/ú/u/g; s/ù/u/g; s/û/u/g; s/ñ/n/g; s/ç/c/g; s/Á/A/g; s/À/A/g; s/É/E/g; s/È/E/g; s/Ê/E/g; s/Ó/O/g; s/Ú/U/g; s/Ç/C/g; s/œ/oe/g
      s/Í/I/g; s/Ñ/N/g; s/Â/A/g; s/Î/I/g; s/Ï/I/g; s/Ô/O/g; s/Û/U/g; s/Ù/U/g; s/Ë/E/g; s/Œ/OE/g; s/«/"/g; s/»/"/g; s/ÿ/y/g'
}

ms_lang_rows() {  # language -> italian text, translation, italian text...
   ms_lang_table | awk -v l="$1: " '
      substr($0, 1, 4) == "it: " { k = substr($0, 5); next }
      substr($0, 1, 4) == l && k != "" { print k; print substr($0, 5) }'
}

ms_lang_load() {  # loads the table of the language in use (MS_LANG, else the setting, else Italian)
   local l="${MS_LANG:-$MS_CFG_LANG}" rows=() i f plain=""
   ms_lang_valid "$l" || l=it
   case "$l" in
      zh|ja) ms_cjk_ok || l=en ;;
      es|fr|de) ms_screen_shows; case "$MS_SHOWS" in utf8=0*) plain=_plain ;; esac ;;
   esac
   [ "$l$plain" != "$MS_LANG_KEY" ] || return 0
   MS_TR=(); MS_TR_EN=(); MS_TTY_EN=0; MS_LANG_ON="$l"; MS_LANG_KEY="$l$plain"; MS_LANG_FILE=""
   [ "$l" != it ] || return 0
   if [ -n "$plain" ]; then mapfile -t rows < <(ms_lang_rows "$l" | ms_plain_letters)
   else mapfile -t rows < <(ms_lang_rows "$l"); fi
   for (( i = 0; i + 1 < ${#rows[@]}; i += 2 )); do MS_TR["${rows[i]}"]="${rows[i+1]}"; done
   f="$MS_WORK/ui/lang_$l$plain.tsv"
   mkdir -p "$MS_WORK/ui" 2>/dev/null
   for (( i = 0; i + 1 < ${#rows[@]}; i += 2 )); do printf '%s\t%s\n' "${rows[i]}" "${rows[i+1]}"; done 2>/dev/null > "$f.tmp.$$"
   if cmp -s "$f.tmp.$$" "$f"; then rm -f -- "$f.tmp.$$"; else mv -f -- "$f.tmp.$$" "$f" 2>/dev/null; fi
   [ ! -s "$f" ] || MS_LANG_FILE="$f"
   case "$l" in zh|ja)
      if [ "${TERM:-}" = linux ]; then
         mapfile -t rows < <(ms_lang_rows en)
         for (( i = 0; i + 1 < ${#rows[@]}; i += 2 )); do MS_TR_EN["${rows[i]}"]="${rows[i+1]}"; done
         MS_TTY_EN=1
      fi ;;
   esac
   return 0
}

ms_tv() {  # text [value...] -> MS_T ; no sub-process, for the loops
   local t="$1" out="" head n
   if [ -z "$t" ]; then :
   elif [ "${MS_ON_TTY:-0}" = 1 ]; then t="${MS_TR_EN[$t]:-$t}"
   else t="${MS_TR[$t]:-$t}"; fi
   shift
   if [ $# -gt 0 ]; then       # one pass: a "{1}" inside a value (file name) is left alone
      while [[ "$t" == *"{"[1-9]"}"* ]]; do
         head="${t%%"{"[1-9]"}"*}"
         n="${t:${#head}+1:1}"
         out+="$head${!n:-}"
         t="${t:${#head}+3}"
      done
   fi
   MS_T="$out$t"
}

ms_t() {   # inside $(...) it is text for a window, else it is printed on the terminal
   local MS_T MS_ON_TTY=0
   if [ "$MS_TTY_EN" = 1 ] && [ -t 1 ]; then MS_ON_TTY=1; fi
   ms_tv "$@"; printf '%s\n' "$MS_T"
}

ms_tt() { local MS_T MS_ON_TTY="$MS_TTY_EN"; ms_tv "$@"; printf '%s\n' "$MS_T"; }   # question for "read -p"

# the same for the small python programs of this script: _t("text")
MS_PY_TR='import os as _os
def _load():
    d = {}
    try:
        with open(_os.environ.get("MS_LANG_FILE") or "/dev/null", encoding="utf-8") as f:
            for line in f:
                k, tab, v = line.rstrip("\n").partition("\t")
                if tab and v:
                    d[k] = v
    except (OSError, UnicodeDecodeError):
        pass
    return d
_T = _load()
def _t(s):
    return _T.get(s, s)
'

# =============================================================================
#  Generic helpers
# =============================================================================
ms_log() {
   mkdir -p "$MS_WORK" 2>/dev/null
   printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$MS_LOG" 2>/dev/null
}

ms_say() {   # colour text [value...] : coloured terminal output + log
   local colour="$1" MS_T MS_ON_TTY=0; shift
   if [ "$MS_TTY_EN" = 1 ] && [ -t 1 ]; then MS_ON_TTY=1; fi
   ms_tv "$@"
   echo -e "${colour}$MS_T${MS_C_NC}"
   ms_log "$MS_T"
}

ms_size() {   # file size in bytes
   local s
   s=$(stat -c %s -- "$1" 2>/dev/null) || s=$(wc -c < "$1" 2>/dev/null)
   echo "${s:-0}" | tr -d ' '
}

ms_md5() {
   md5sum -- "$1" 2>/dev/null | awk '{print tolower($1)}'
}

ms_human() {  # bytes -> human readable
   awk -v b="${1:-0}" 'BEGIN{
      split("B KB MB GB TB", u, " "); i=1
      while (b >= 1024 && i < 5) { b /= 1024; i++ }
      if (i == 1) printf "%d %s", b, u[i]; else printf "%.1f %s", b, u[i] }'
}

ms_free_bytes() {  # free bytes on the filesystem holding $1
   df -Pk -- "$1" 2>/dev/null | awk 'NR==2 {printf "%.0f", $4 * 1024}'
}

ms_fstype() {
   awk -v p="$1" '$2 == p {t=$3} END {print t}' "$MS_MOUNTS_FILE" 2>/dev/null
}

ms_realpath() {
   readlink -f -- "$1" 2>/dev/null || echo "$1"
}

ms_urlencode() {
   local s="$1" out="" c i
   for (( i = 0; i < ${#s}; i++ )); do
      c="${s:i:1}"
      case "$c" in
         [a-zA-Z0-9.~_/-]) out+="$c" ;;
         *) out+=$(printf '%%%02X' "'$c") ;;
      esac
   done
   echo "$out"
}

ms_drop_cache() {  # so that the next read really comes from the device
   sync
   if [ -w "$MS_DROP_CACHES" ]; then
      echo 1 > "$MS_DROP_CACHES" 2>/dev/null
   fi
   return 0
}

ms_strip_ansi() {  # [file] -> text without colour codes (busybox sed has no \x1b: real ESC byte)
   local e
   e=$(printf '\033')
   sed "s/${e}\[[0-9;]*m//g" "$@"
}

ms_python() {
   if command -v python3 >/dev/null 2>&1; then echo python3
   elif command -v python >/dev/null 2>&1; then echo python
   fi
}

ms_zip_ok() {  # 0 = zip archive is readable and all CRCs are good
   local f="$1" py
   # python first: it is always there on MiSTer (Insert-Coin's setup.py needs
   # it), while the busybox unzip may not support -t
   py=$(ms_python)
   if [ -n "$py" ]; then
      "$py" -c 'import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
sys.exit(1 if z.testzip() is not None else 0)' "$f" >/dev/null 2>&1
      return $?
   fi
   if command -v unzip >/dev/null 2>&1 && unzip -tq -- "$f" >/dev/null 2>&1; then
      return 0
   fi
   # no usable tool: at least check the zip signature
   [ "$(head -c 2 -- "$f" 2>/dev/null)" = "PK" ]
}

ms_fetch_progress() {  # url file [expected size] : ms_fetch, showing the MB received while it runs
   local tk rc pct="${MS_PG_PCT:-0}" txt="${MS_PG_TXT:-}" exp="${3:-}"
   if [ "${MS_GAUGE:-0}" != 1 ]; then ms_fetch "$1" "$2"; return; fi
   (
      while sleep 2; do
         s=$(ms_size "$2")
         if [ -n "$exp" ] && [ "$exp" -gt 0 ] 2>/dev/null; then t="$(ms_t "{1} di {2}" "$(ms_human "$s")" "$(ms_human "$exp")")"; else t=$(ms_human "$s"); fi
         ms_progress "$pct" "{1}\nfile in corso: {2}" "$txt" "$t"
      done
   ) &
   tk=$!
   ms_fetch "$1" "$2"; rc=$?
   kill "$tk" 2>/dev/null; wait "$tk" 2>/dev/null
   return "$rc"
}

ms_fetch() {  # url -> file ; 0 on success
   local url="$1" out="$2"
   rm -f -- "$out"
   if command -v curl >/dev/null 2>&1; then
      curl -fsSL --connect-timeout 20 --retry 2 --retry-delay 2 -o "$out" -- "$url" 2>/dev/null && [ -s "$out" ] && return 0
   fi
   if command -v wget >/dev/null 2>&1; then
      wget -q -T 30 -t 2 -O "$out" -- "$url" 2>/dev/null && [ -s "$out" ] && return 0
   fi
   rm -f -- "$out"
   return 1
}

# Progress reporting. In the menu, long jobs run behind a dialog --gauge
# window (ms_run_gauge): the job writes "XXX/pct/text/XXX" blocks on fd 5 and
# its normal output goes to a log shown at the end. Elsewhere: one status line.
ms_progress() {  # pct text [value...]
   local pct="${1:-0}" MS_T MS_ON_TTY=0
   shift
   if [ "$MS_TTY_EN" = 1 ] && [ "${MS_GAUGE:-0}" != 1 ]; then MS_ON_TTY=1; fi
   ms_tv "$@"
   MS_PG_PCT="$pct"; MS_PG_TXT="$MS_T"
   [ "$pct" -lt 0 ] 2>/dev/null && pct=0
   [ "$pct" -gt 100 ] 2>/dev/null && pct=100
   if [ "${MS_GAUGE:-0}" = 1 ]; then
      printf 'XXX\n%d\n%s\nXXX\n' "$pct" "$MS_T" >&5 2>/dev/null
   elif [ -t 2 ]; then
      ms_cut 66 "${MS_T//\\n/ - }"
      printf '\r[%3d%%] %-66s\033[K' "$pct" "$MS_T" >&2
   fi
   return 0
}

ms_pad() {   # n text -> MS_T : filled with spaces up to n cells (accents: 1 cell, Chinese / Japanese: 2)
   local LC_ALL=C one wide
   one="${2//[$'\x80'-$'\xbf']/}"          # one byte left for each character
   wide="${one//[!$'\xe2'-$'\xef']/}"
   printf -v MS_T '%s%*s' "$2" $(( $1 > ${#one} + ${#wide} ? $1 - ${#one} - ${#wide} : 0 )) ""
}

ms_cut() {   # n text -> MS_T : at most n bytes, never half of an accented letter
   local LC_ALL=C
   MS_T="$2"
   [ "${#MS_T}" -gt "$1" ] || return 0
   MS_T="${MS_T:0:$1}"
   while [[ "$MS_T" == *[$'\x80'-$'\xbf'] ]]; do MS_T="${MS_T%?}"; done
   [[ "$MS_T" != *[$'\xc0'-$'\xff'] ]] || MS_T="${MS_T%?}"
}

ms_progress_end() { [ "${MS_GAUGE:-0}" = 1 ] || { [ -t 2 ] && printf '\n' >&2; }; return 0; }

ms_pct() { [ "${2:-0}" -gt 0 ] 2>/dev/null && echo $(( $1 * 100 / $2 )) || echo 0; }

ms_list_sizes() {  # dir [maxdepth] -> "size|path" for every file, one process
   if [ -n "${2:-}" ]; then
      find "$1" -maxdepth "$2" -path "$1/$MS_TMP_NAME" -prune -o -type f -exec stat -c '%s|%n' {} + 2>/dev/null
   else
      find "$1" -path "$1/$MS_TMP_NAME" -prune -o -type f -exec stat -c '%s|%n' {} + 2>/dev/null
   fi
}

# =============================================================================
#  Settings (mame_storage.ini, separate from setup.ini so that setup.py never
#  rewrites or drops these keys)
# =============================================================================
ms_ini_get() {
   awk -F= -v k="$2" '
      { gsub(/\r/, "") }
      /^[[:space:]]*[#;\[]/ { next }
      NF < 2 { next }
      { key = $1; gsub(/^[ \t]+|[ \t]+$/, "", key)
        if (key == k) { v = substr($0, index($0, "=") + 1); gsub(/^[ \t]+|[ \t]+$/, "", v); print v; exit } }
   ' "$1" 2>/dev/null
}

ms_bool() { case "$1" in 0|1) echo "$1" ;; *) echo "$2" ;; esac; }

ms_valid_target() {  # only the SD root or /media/usbN are accepted
   local t="$1"
   [ "$t" = "$MS_BASE" ] && return 0
   case "$t" in
      "$MS_MEDIA"/usb[0-9]|"$MS_MEDIA"/usb[0-9][0-9]) return 0 ;;
   esac
   return 1
}

ms_config_load() {
   ms_config_defaults
   [ -f "$MS_INI" ] || { ms_lang_load; return 0; }
   local v
   v=$(ms_ini_get "$MS_INI" target)
   if [ -n "$v" ]; then
      if ms_valid_target "$v"; then MS_CFG_TARGET="$v"
      else ms_log "invalid target '$v' in $MS_INI, using $MS_BASE"; fi
   fi
   MS_CFG_VERIFY_MD5=$(ms_bool "$(ms_ini_get "$MS_INI" verify_md5)" 1)
   MS_CFG_VERIFY_ZIP=$(ms_bool "$(ms_ini_get "$MS_INI" verify_zip)" 1)
   MS_CFG_VERIFY_READBACK=$(ms_bool "$(ms_ini_get "$MS_INI" verify_readback)" 1)
   MS_CFG_USE_IN_INSERTCOIN=$(ms_bool "$(ms_ini_get "$MS_INI" use_in_insertcoin)" 1)
   MS_CFG_DUP_AFTER_DOWNLOAD=$(ms_bool "$(ms_ini_get "$MS_INI" remove_duplicates_after_download)" 0)
   v=$(ms_ini_get "$MS_INI" retries)
   case "$v" in [1-9]) MS_CFG_RETRIES="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" packs_target)
   if [ -n "$v" ] && ms_valid_target "$v"; then MS_CFG_PACK_TARGET="$v"; fi
   v=$(ms_ini_get "$MS_INI" interface)
   case "$v" in mouse|dialog) MS_CFG_UI="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" mouse_speed)
   case "$v" in [1-5]) MS_CFG_MOUSE_SPEED="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" window_borders)
   case "$v" in auto|lines|ascii) MS_CFG_UI_BORDERS="$v" ;; esac
   v=$(ms_ini_get "$MS_INI" language)
   if ms_lang_valid "$v"; then MS_CFG_LANG="$v"; fi
   ms_lang_load
   return 0
}

ms_config_save() {  # atomic write + read back check
   mkdir -p "$(dirname "$MS_INI")" || return 1
   local tmp="$MS_INI.tmp.$$"
   {
      echo "; Insert-Coin MAME storage settings (edit from the menu:"
      echo ";   /media/fat/Scripts/insertcoin_mame_storage_lingue.sh)"
      echo "[mame_storage]"
      echo "target=$MS_CFG_TARGET"
      echo "verify_md5=$MS_CFG_VERIFY_MD5"
      echo "verify_zip=$MS_CFG_VERIFY_ZIP"
      echo "verify_readback=$MS_CFG_VERIFY_READBACK"
      echo "retries=$MS_CFG_RETRIES"
      echo "use_in_insertcoin=$MS_CFG_USE_IN_INSERTCOIN"
      echo "remove_duplicates_after_download=$MS_CFG_DUP_AFTER_DOWNLOAD"
      echo "packs_target=$MS_CFG_PACK_TARGET"
      echo "interface=$MS_CFG_UI"
      echo "mouse_speed=$MS_CFG_MOUSE_SPEED"
      echo "window_borders=$MS_CFG_UI_BORDERS"
      echo "language=$MS_CFG_LANG"
   } > "$tmp" || { rm -f "$tmp"; return 1; }
   sync
   mv -f "$tmp" "$MS_INI" || { rm -f "$tmp"; return 1; }
   sync
   [ "$(ms_ini_get "$MS_INI" target)" = "$MS_CFG_TARGET" ] || return 1
   ms_log "settings saved: target=$MS_CFG_TARGET md5=$MS_CFG_VERIFY_MD5 zip=$MS_CFG_VERIFY_ZIP readback=$MS_CFG_VERIFY_READBACK retries=$MS_CFG_RETRIES insertcoin=$MS_CFG_USE_IN_INSERTCOIN dup=$MS_CFG_DUP_AFTER_DOWNLOAD"
   return 0
}

# =============================================================================
#  Devices and MiSTer mame folder resolution
# =============================================================================
ms_is_mounted() {
   awk -v p="$1" '$2 == p {f = 1} END {exit !f}' "$MS_MOUNTS_FILE" 2>/dev/null
}

ms_target_available() {  # SD is always there; a USB target must be mounted
   [ "$1" = "$MS_BASE" ] && return 0
   ms_is_mounted "$1"
}

ms_usb_index() { local b="${1##*/usb}"; echo "$b"; }

ms_list_usb() {  # mounted /media/usbN, sorted by N
   awk -v m="$MS_MEDIA/usb" '
      index($2, m) == 1 { n = substr($2, length(m) + 1); if (n ~ /^[0-9]+$/) print n }
   ' "$MS_MOUNTS_FILE" 2>/dev/null | sort -n -u | while read -r n; do echo "$MS_MEDIA/usb$n"; done
}

ms_device_name() {
   if [ "$1" = "$MS_BASE" ]; then echo "micro SD"
   else echo "USB $(ms_usb_index "$1")"; fi
}

ms_dest_dir() { echo "${1:-$MS_CFG_TARGET}/games/mame"; }

ms_candidates() {  # MiSTer search order (see header)
   local x
   for (( x = 0; x <= MS_USB_MAX; x++ )); do
      echo "$MS_MEDIA/usb$x/mame"
      echo "$MS_MEDIA/usb$x/games/mame"
   done
   echo "$MS_MEDIA/network/mame"
   echo "$MS_MEDIA/network/games/mame"
   echo "$MS_BASE/cifs/mame"
   echo "$MS_BASE/cifs/games/mame"
   echo "$MS_BASE/mame"
   echo "$MS_BASE/games/mame"
}

ms_effective_mame_dir() {  # the folder MiSTer will really read ROMs from
   local d list=()
   mapfile -t list < <(ms_candidates)
   for d in "${list[@]}"; do
      if [ -d "$d" ]; then echo "$d"; return 0; fi
   done
   return 1
}

ms_mister_mame_dir() {  # effective folder, or MiSTer's default when none exists
   ms_effective_mame_dir || echo "$MS_BASE/games/mame"
}

ms_all_mame_dirs() {  # every existing mame folder (incl. usb6+), unique by device:inode (one disk mounted twice counts once)
   local d seen=" " r n
   {
      ms_candidates
      while IFS= read -r d; do
         n=$(ms_usb_index "$d")
         if [ "$n" -gt "$MS_USB_MAX" ] 2>/dev/null; then
            echo "$d/mame"; echo "$d/games/mame"
         fi
      done < <(ms_list_usb)
   } | while IFS= read -r d; do
      [ -d "$d" ] || continue
      r=$(ms_dir_id "$d")
      case "$seen" in *" $r "*) continue ;; esac
      seen="$seen$r "
      echo "$d"
   done
}

ms_dir_id() {  # dir -> device:inode (same folder even through two mount points)
   stat -L -c '%d:%i' -- "$1" 2>/dev/null || ms_realpath "$1"
}

ms_same_dir() {
   [ "$(ms_realpath "$1")" = "$(ms_realpath "$2")" ] && return 0
   [ -e "$1" ] && [ -e "$2" ] && [ "$(ms_dir_id "$1")" = "$(ms_dir_id "$2")" ]
}

ms_double_mounts() {  # -> "mountpoint<TAB>mountpoint<TAB>device" for every device mounted twice under /media/usbN
   awk -v m="$MS_MEDIA/usb" 'index($2, m) == 1 && substr($2, length(m) + 1) ~ /^[0-9]+$/ {
         if ($1 in first) print first[$1] "\t" $2 "\t" $1; else first[$1] = $2 }' "$MS_MOUNTS_FILE" 2>/dev/null
}

ms_count_files() {
   find "$1" -path "$1/$MS_TMP_NAME" -prune -o -type f -print 2>/dev/null | wc -l | tr -d ' '
}

ms_dir_bytes() {  # approximate size of a folder (du is fast even with thousands of files)
   du -sk -- "$1" 2>/dev/null | awk '{printf "%.0f", $1 * 1024} END {if (NR == 0) print 0}'
}

ms_write_test() {  # write, flush, re-read from the device and compare
   local dir="$1" t a b
   mkdir -p "$dir/$MS_TMP_NAME" 2>/dev/null || return 1
   t="$dir/$MS_TMP_NAME/write_test.$$"
   head -c 262144 /dev/urandom > "$t" 2>/dev/null || { rm -f "$t"; return 1; }
   a=$(ms_md5 "$t")
   ms_drop_cache
   b=$(ms_md5 "$t")
   rm -f "$t"
   rmdir "$dir/$MS_TMP_NAME" 2>/dev/null
   [ -n "$a" ] && [ "$a" = "$b" ]
}

# Problems that make MiSTer ignore the configured destination
ms_status_warnings() {
   local dest eff
   dest=$(ms_dest_dir)
   if ! ms_target_available "$MS_CFG_TARGET"; then
      ms_t "ATTENZIONE: {1} ({2}) non e' collegato/montato." "$(ms_device_name "$MS_CFG_TARGET")" "$MS_CFG_TARGET"
   fi
   if [ "$MS_CFG_TARGET" != "$MS_BASE" ] && [ "$(ms_usb_index "$MS_CFG_TARGET")" -gt "$MS_USB_MAX" ] 2>/dev/null; then
      ms_t "ATTENZIONE: MiSTer cerca le ROM solo su usb0..usb{1}: {2} viene ignorato." "$MS_USB_MAX" "$MS_CFG_TARGET"
   fi
   eff=$(ms_effective_mame_dir)
   if [ -n "$eff" ] && [ -d "$dest" ] && ! ms_same_dir "$eff" "$dest"; then
      ms_t "ATTENZIONE: MiSTer usa {1} (ha priorita') e NON {2}." "$eff" "$dest"
      ms_t "  Usa 'Migra cartella games/mame' per spostare tutto nella destinazione."
   fi
   if [ -n "$eff" ] && [ ! -d "$dest" ]; then
      ms_t "Nota: {1} non esiste ancora (verra' creata). Ora MiSTer usa {2}." "$dest" "$eff"
   fi
   local d n dirs=() a b dev
   while IFS=$'\t' read -r a b dev; do
      [ -n "$a" ] && ms_t "Nota: {1} e {2} sono lo stesso disco ({3}) montato due volte: viene contato una volta sola." "$a" "$b" "$dev"
   done < <(ms_double_mounts)
   mapfile -t dirs < <(ms_all_mame_dirs)
   for d in "${dirs[@]}"; do
      [ -n "$eff" ] && ms_same_dir "$d" "$eff" && continue
      n=$(ms_count_files "$d")
      [ "$n" -gt 0 ] && ms_t "Nota: {1} file in {2} NON sono usati da MiSTer (voce 6 per spostarli o eliminarli)." "$n" "$d"
   done
   return 0
}

# =============================================================================
#  ROM list and archive.org metadata
# =============================================================================
ms_rom_list() {  # unique ROM names from Insert-Coin's mame.sh + mame_cv1k.sh
   local f src files=()
   mkdir -p "$MS_WORK" 2>/dev/null
   for f in $MS_LIST_FILES; do
      src="$MS_IC_DIR/update/$f"
      if [ ! -f "$src" ]; then
         src="$MS_WORK/$f"
         if ! ms_fetch "$MS_LIST_URL/$f" "$src.new"; then
            [ -f "$src" ] || continue
         else
            mv -f "$src.new" "$src"
         fi
      fi
      files+=("$src")
   done
   [ "${#files[@]}" -gt 0 ] || return 1
   sed -n 's/^[[:space:]]*dl[[:space:]][[:space:]]*"\([^"/]*\)".*/\1/p' "${files[@]}" | tr -d '\r' | awk 'NF && !seen[$0]++'
}

declare -A MS_META_SIZE=() MS_META_MD5=()
MS_META_OK=0

ms_meta_parse() {  # archive.org _files.xml -> "name<TAB>size<TAB>md5"
   awk '
      /<file[ \t]/ {
         name = ""; size = ""; md5 = ""
         if (match($0, /name="[^"]*"/)) name = substr($0, RSTART + 6, RLENGTH - 7)
         gsub(/&amp;/, "\\&", name); gsub(/&apos;/, "'\''", name); gsub(/&quot;/, "\"", name)
      }
      /<size>/ { s = $0; sub(/.*<size>/, "", s); sub(/<\/size>.*/, "", s); size = s }
      /<md5>/  { s = $0; sub(/.*<md5>/, "", s);  sub(/<\/md5>.*/, "", s);  md5 = tolower(s) }
      /<\/file>/ { if (name != "") print name "\t" size "\t" md5; name = "" }
   ' "$1"
}

ms_meta_load() {  # fills MS_META_SIZE / MS_META_MD5 ; cached copy used offline
   local cache="$MS_WORK/${MS_ARCHIVE_ITEM}_files.xml" name size md5
   mkdir -p "$MS_WORK" 2>/dev/null
   MS_META_SIZE=(); MS_META_MD5=(); MS_META_OK=0
   if ms_fetch "$MS_META_URL" "$cache.new" && grep -q "<files" "$cache.new"; then
      mv -f "$cache.new" "$cache"
   else
      rm -f "$cache.new"
      [ -f "$cache" ] && ms_log "archive.org metadata not reachable, using cached copy"
   fi
   [ -f "$cache" ] || { ms_log "no archive.org metadata: only zip/size checks"; return 1; }
   while IFS=$'\t' read -r name size md5; do
      [ -n "$name" ] || continue
      MS_META_SIZE["$name"]="$size"
      MS_META_MD5["$name"]="$md5"
   done < <(ms_meta_parse "$cache")
   [ "${#MS_META_SIZE[@]}" -gt 0 ] && MS_META_OK=1
   [ "$MS_META_OK" = 1 ]
}

# =============================================================================
#  ROM database and history
#   rom_db.tsv  one line per ROM file that was checked:
#      path  size  mtime  md5  status(ok|bad)  reason  epoch  source
#   The file is a journal: new lines are appended (an interrupted job keeps
#   what it already checked), the last line of a path wins, status "del"
#   forgets it. ms_romdb_compact rewrites it with one line per path.
#   A ROM whose size and date did not change since an "ok" check is not read
#   again by the quick verification.
#   history.log  what every operation did: one line per event, tab separated
#      date  operation  result  file  detail
#   with a RIEPILOGO line at the end of each operation.
# =============================================================================
MS_RDB="${MS_RDB:-$MS_WORK/rom_db.tsv}"
MS_HIST="${MS_HIST:-$MS_WORK/history.log}"
MS_HIST_MAX="${MS_HIST_MAX:-20000}"
declare -A MS_RDB_E=()

ms_romdb_load() {  # fills MS_RDB_E[path]="size<TAB>mtime<TAB>md5<TAB>status<TAB>reason<TAB>epoch<TAB>source"
   local p rest
   MS_RDB_E=()
   [ -s "$MS_RDB" ] || return 0
   while IFS=$'\t' read -r p rest; do
      [ -n "$p" ] && MS_RDB_E["$p"]="$rest"
   done < <(awk -F'\t' 'NF >= 5 { if (!($1 in a)) o[++n] = $1; a[$1] = $0 }
      END { for (i = 1; i <= n; i++) { split(a[o[i]], f, "\t"); if (f[5] != "del") print a[o[i]] } }' "$MS_RDB")
   return 0
}

ms_romdb_put() {  # path status reason source [md5] [size] [mtime]
   # no empty fields ("-"): bash "read" with IFS=tab would merge them
   local p="$1" st="$2" why="${3//$'\t'/ }" src="${4:--}" md5="${5:--}" size="${6:-}" mt="${7:-}" now line
   [ -n "$why" ] || why="-"
   [ -n "$size" ] || size=$(ms_size "$p")
   [ -n "$mt" ] || mt=$(stat -c %Y -- "$p" 2>/dev/null || echo 0)
   now=$(date +%s)
   line="$size"$'\t'"$mt"$'\t'"$md5"$'\t'"$st"$'\t'"$why"$'\t'"$now"$'\t'"$src"
   MS_RDB_E["$p"]="$line"
   mkdir -p "$MS_WORK" 2>/dev/null
   printf '%s\t%s\n' "$p" "$line" >> "$MS_RDB" 2>/dev/null
   return 0
}

ms_romdb_forget() {  # path [source]
   unset 'MS_RDB_E["$1"]'
   [ -s "$MS_RDB" ] || return 0
   printf '%s\t0\t0\t-\tdel\t-\t%s\t%s\n' "$1" "$(date +%s)" "${2:--}" >> "$MS_RDB" 2>/dev/null
   return 0
}

ms_romdb_move() {  # old_path new_path source : the file was copied and verified identical
   local e md5 st why
   e="${MS_RDB_E[$1]:-}"
   if [ -n "$e" ]; then
      IFS=$'\t' read -r _ _ md5 st why _ _ <<< "$e"
      ms_romdb_forget "$1" "$3"
      [ "$md5" = "-" ] && md5=""
      ms_romdb_put "$2" "$st" "$why" "$3" "$md5"
   else
      ms_romdb_forget "$2" "$3"   # unknown copy: must be verified again
   fi
}

# 0 = the quick verification can trust the last check of this file
ms_romdb_fresh() {  # path size mtime want_md5
   local e esize emt emd5 est esrc
   e="${MS_RDB_E[$1]:-}"
   [ -n "$e" ] || return 1
   IFS=$'\t' read -r esize emt emd5 est _ _ esrc <<< "$e"
   [ "$est" = ok ] && [ "$esize" = "$2" ] && [ "$emt" = "$3" ] || return 1
   [ "$esrc" = MERGE ] && return 0       # merged ROM kept on purpose: not the archive.org one
   [ -z "$4" ] || [ "$MS_CFG_VERIFY_MD5" != 1 ] || [ "$emd5" = "$4" ]
}

ms_romdb_trusted() {  # path : merged ROM (several regions / other version) kept on purpose
   local e esrc
   e="${MS_RDB_E[$1]:-}"
   [ -n "$e" ] || return 1
   IFS=$'\t' read -r _ _ _ _ _ _ esrc <<< "$e"
   [ "$esrc" = MERGE ]
}

# stdin: name<TAB>path<TAB>size<TAB>mtime<TAB>reason<TAB>archive_size
# stdout: same + <TAB>KEEP|BAD<TAB>detail
# KEEP = readable zip (every CRC tested) that holds every part CRC the .mra
# files ask for, or (no CRC in the .mra files) bigger than the archive.org copy
ms_merge_classify() {
   local py
   py=$(ms_python); [ -n "$py" ] || { awk -F'\t' -v m="$(ms_t "python non disponibile")" '{ print $0 "\tBAD\t" m }'; return 0; }
   "$py" -c "$MS_PY_TR"'
import sys, zipfile
idx = {}
try:
    for line in open(sys.argv[1]):
        z, _, c = line.rstrip("\n").partition("\t")
        idx.setdefault(z, set()).add(c)
except OSError:
    pass
for line in sys.stdin:
    f = line.rstrip("\n").split("\t")
    if len(f) < 6:
        continue
    name, path, size, asize = f[0], f[1], f[2], f[5]
    try:
        with zipfile.ZipFile(path) as z:
            good = z.testzip() is None
            have = {"%08x" % (i.CRC & 0xffffffff) for i in z.infolist()}
        # a real zip ends with its end record: bytes after it = damaged / appended data
        with open(path, "rb") as fh:
            fh.seek(0, 2); fsz = fh.tell(); fh.seek(max(0, fsz - 65557)); tail = fh.read()
        k = tail.rfind(b"PK\x05\x06")
        if k < 0 or k + 22 + int.from_bytes(tail[k + 20:k + 22], "little") != len(tail):
            good = False
    except Exception:
        good, have = False, set()
    want = idx.get(name.lower(), set())
    if not good:
        res, det = "BAD", _t("archivio zip danneggiato")
    else:
        try:
            big = int(size or 0) > int(asize or 0) > 0
        except ValueError:
            big = False
        n = len(want & have)
        if want and n == len(want):
            res, det = "KEEP", _t("zip integro con tutti i CRC richiesti dagli MRA (%d/%d)") % (n, len(want))
        elif big:
            # merged sets of several regions are bigger: never thrown away
            cov = (" (CRC MRA %d/%d)" % (n, len(want))) if want else ""
            res, det = "KEEP", _t("zip integro e piu grande della copia archive.org (merge)") + cov
        elif want:
            res, det = "BAD", _t("zip integro ma mancano CRC richiesti dagli MRA (%d/%d)") % (n, len(want))
        else:
            res, det = "BAD", _t("zip integro ma diverso da archive.org e nessun CRC negli MRA per verificarlo")
    print("\t".join(f[:6] + [res, det]), flush=True)
' "$MS_WORK/mra_crc.idx" 2>>"$MS_LOG"
}

ms_romdb_compact() {  # one line per path, deleted entries dropped ; atomic
   local t="$MS_RDB.new"
   if [ -f "$MS_RDB" ]; then
      awk -F'\t' 'NF >= 5 { if (!($1 in a)) o[++n] = $1; a[$1] = $0 }
         END { for (i = 1; i <= n; i++) { split(a[o[i]], f, "\t"); if (f[5] != "del") print a[o[i]] } }' "$MS_RDB" > "$t" &&
         mv -f -- "$t" "$MS_RDB"
      rm -f -- "$t"
   fi
   if [ -f "$MS_HIST" ] && [ "$(wc -l < "$MS_HIST")" -gt "$MS_HIST_MAX" ]; then
      tail -n "$MS_HIST_MAX" "$MS_HIST" > "$MS_HIST.new" && mv -f -- "$MS_HIST.new" "$MS_HIST"
   fi
   return 0
}

ms_hist() {  # operation result file detail
   mkdir -p "$MS_WORK" 2>/dev/null
   printf '%s\t%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$2" "${3//$'\t'/ }" "${4//$'\t'/ }" >> "$MS_HIST" 2>/dev/null
   return 0
}

ms_hist_run() {  # operation summary : end of an operation
   ms_hist "$1" RIEPILOGO "" "$2"
   ms_romdb_compact
}

ms_romdb_stats() {  # dir -> report of the ROMs of the Insert-Coin list in dir
   local dir="$1" names=() name e st ok=0 bad=0 never=0 missing=0 last=""
   ms_romdb_load
   mapfile -t names < <(ms_rom_list 2>/dev/null)
   for name in "${names[@]}"; do
      if [ ! -e "$dir/$name" ]; then missing=$(( missing + 1 )); continue; fi
      e="${MS_RDB_E[$dir/$name]:-}"
      IFS=$'\t' read -r _ _ _ st _ <<< "$e"
      case "$st" in ok) ok=$(( ok + 1 )) ;; bad) bad=$(( bad + 1 )) ;; *) never=$(( never + 1 )) ;; esac
   done
   [ -f "$MS_HIST" ] && last=$(awk -F'\t' '$2 == "VERIFICA" && $3 == "RIEPILOGO" { l = $1 } END { print l }' "$MS_HIST")
   ms_t "Database ROM: {1}" "$MS_RDB"
   ms_t "Cartella: {1}" "$dir"
   ms_t "ROM nell'elenco Insert-Coin: {1}" "${#names[@]}"
   ms_t "  verificate e corrette: {1}" "$ok"
   ms_t "  non valide (da riscaricare): {1}" "$bad"
   ms_t "  presenti ma mai verificate: {1}" "$never"
   ms_t "  mancanti: {1}" "$missing"
   ms_t "Ultima verifica: {1}" "${last:-$(ms_t "mai")}"
   if [ "$bad" -gt 0 ]; then
      echo
      ms_t "ROM non valide:"
      for name in "${names[@]}"; do
         e="${MS_RDB_E[$dir/$name]:-}"
         IFS=$'\t' read -r _ _ _ st why _ <<< "$e"
         [ "$st" = bad ] && echo "  $name: $why"
      done
   fi
   return 0
}

ms_hist_op() {  # operation keyword of history.log -> MS_T, 12 characters or more
   case "$1" in
      VERIFICA) ms_tv "VERIFICA" ;;
      RISCARICA) ms_tv "RISCARICA" ;;
      DUPLICATI) ms_tv "DUPLICATI" ;;
      MIGRAZIONE) ms_tv "MIGRAZIONE" ;;
      NON_USATE) ms_tv "NON_USATE" ;;
      *) MS_T="$1" ;;
   esac
}

ms_hist_summary() {  # -> RIEPILOGO lines, newest first
   local d op x MS_T
   [ -s "$MS_HIST" ] || { ms_t "Storico vuoto."; return 0; }
   awk -F'\t' '$3 == "RIEPILOGO" { print $1 "\t" $2 "\t" $5 }' "$MS_HIST" | tail -n 200 | ms_tac |
      while IFS=$'\t' read -r d op x; do ms_hist_op "$op"; ms_pad 12 "$MS_T"; printf '%s  %s %s\n' "$d" "$MS_T" "$x"; done
}

ms_hist_errors() {  # -> error events, newest first
   local d op x MS_T
   [ -s "$MS_HIST" ] || { ms_t "Storico vuoto."; return 0; }
   awk -F'\t' '$3 == "ERRORE" { print $1 "\t" $2 "\t" $4 ": " $5 }' "$MS_HIST" | tail -n 300 | ms_tac |
      while IFS=$'\t' read -r d op x; do ms_hist_op "$op"; ms_pad 12 "$MS_T"; printf '%s  %s %s\n' "$d" "$MS_T" "$x"; done
}

ms_tac() { awk '{ l[NR] = $0 } END { for (i = NR; i > 0; i--) print l[i] }'; }

# =============================================================================
#  Verified download of one ROM
#   return 0 = downloaded and verified, 2 = already present, 1 = failed
#   MS_LAST_MSG holds the reason, MS_LAST_CODE=size|md5 when the file differs
#   from the archive.org one
# =============================================================================
ms_check_file() {  # file name -> 0 good, 1 bad (MS_LAST_MSG = reason)
   local f="$1" name="$2" want_size want_md5 got
   want_size="${MS_META_SIZE[$name]:-}"
   want_md5="${MS_META_MD5[$name]:-}"
   MS_LAST_MD5=""; MS_LAST_CODE=""
   if [ ! -s "$f" ]; then MS_LAST_MSG="$(ms_t "file vuoto o mancante")"; return 1; fi
   if [ -n "$want_size" ]; then
      got=$(ms_size "$f")
      if [ "$got" != "$want_size" ]; then MS_LAST_CODE=size; MS_LAST_MSG="$(ms_t "dimensione errata ({1} invece di {2})" "$got" "$want_size")"; return 1; fi
   fi
   if [ "$MS_CFG_VERIFY_MD5" = 1 ] && [ -n "$want_md5" ]; then
      got=$(ms_md5 "$f")
      MS_LAST_MD5="$got"
      if [ "$got" != "$want_md5" ]; then MS_LAST_CODE=md5; MS_LAST_MSG="$(ms_t "MD5 errato")"; return 1; fi
   fi
   if [ "$MS_CFG_VERIFY_ZIP" = 1 ] && ! ms_zip_ok "$f"; then
      MS_LAST_MSG="$(ms_t "archivio zip danneggiato")"; return 1
   fi
   MS_LAST_MSG="ok"
   return 0
}

ms_download_rom() {
   local name="$1" dir="$2" target tmpdir tmp attempt before after
   MS_LAST_MSG=""
   case "$name" in ""|*/*|.*) MS_LAST_MSG="$(ms_t "nome non valido")"; return 1 ;; esac
   target="$dir/$name"
   if [ -s "$target" ]; then MS_LAST_MSG="$(ms_t "gia' presente")"; return 2; fi
   [ -e "$target" ] && rm -f -- "$target"          # zero byte leftover
   tmpdir="$dir/$MS_TMP_NAME"
   mkdir -p "$tmpdir" || { MS_LAST_MSG="$(ms_t "impossibile creare {1}" "$tmpdir")"; return 1; }
   tmp="$tmpdir/$name.part"
   for (( attempt = 1; attempt <= MS_CFG_RETRIES; attempt++ )); do
      rm -f -- "$tmp"
      if ! ms_fetch_progress "$MS_ARCHIVE_URL/$(ms_urlencode "$name")" "$tmp" "${MS_META_SIZE[$name]:-}"; then
         MS_LAST_MSG="$(ms_t "download fallito")"
         ms_log "$name: attempt $attempt: download failed"
         continue
      fi
      before=""
      if [ "$MS_CFG_VERIFY_READBACK" = 1 ] && [ -z "${MS_META_MD5[$name]:-}" ]; then
         before=$(ms_md5 "$tmp")   # no reference MD5: compare with what was received
      fi
      if [ "$MS_CFG_VERIFY_READBACK" = 1 ]; then
         ms_drop_cache              # following checks read back from the device
      fi
      if ! ms_check_file "$tmp" "$name"; then
         ms_log "$name: attempt $attempt: $MS_LAST_MSG"
         continue
      fi
      if [ -n "$before" ]; then
         after=$(ms_md5 "$tmp")
         if [ "$before" != "$after" ]; then
            MS_LAST_MSG="$(ms_t "rilettura diversa dai dati scritti")"
            ms_log "$name: attempt $attempt: read-back mismatch"
            continue
         fi
      fi
      if [ -e "$target" ]; then     # appeared meanwhile: keep the existing one
         rm -f -- "$tmp"; MS_LAST_MSG="$(ms_t "gia' presente")"; return 2
      fi
      if ! mv -f -- "$tmp" "$target"; then
         MS_LAST_MSG="$(ms_t "spostamento in {1} fallito" "$dir")"; break
      fi
      sync
      if [ ! -s "$target" ] || { [ -n "${MS_META_SIZE[$name]:-}" ] && [ "$(ms_size "$target")" != "${MS_META_SIZE[$name]}" ]; }; then
         MS_LAST_MSG="$(ms_t "file finale non valido")"; rm -f -- "$target"; continue
      fi
      rmdir "$tmpdir" 2>/dev/null
      ms_log "$name: downloaded and verified ($attempt)"
      [ -n "$MS_LAST_MD5" ] || MS_LAST_MD5="$before"
      ms_romdb_put "$target" ok "$(ms_t "scaricata e verificata")" "${MS_OP:-DOWNLOAD}" "$MS_LAST_MD5"
      ms_hist "${MS_OP:-DOWNLOAD}" OK "$target" "$(ms_t "scaricata e verificata (tentativo {1})" "$attempt")"
      MS_LAST_MSG="ok"
      return 0
   done
   rm -f -- "$tmp"
   rmdir "$tmpdir" 2>/dev/null
   ms_log "$name: FAILED: $MS_LAST_MSG"
   ms_hist "${MS_OP:-DOWNLOAD}" ERRORE "$target" "$MS_LAST_MSG"
   return 1
}

# Put back originals left in .ms_tmp/old by an interrupted re-download
ms_restore_backups() {
   local dir="$1" f
   [ -d "$dir/$MS_TMP_NAME/old" ] || return 0
   for f in "$dir/$MS_TMP_NAME/old"/*; do
      [ -f "$f" ] || continue
      if [ ! -e "$dir/${f##*/}" ]; then
         mv -f -- "$f" "$dir/${f##*/}" && ms_log "restored interrupted backup ${f##*/}"
      fi
   done
   rmdir "$dir/$MS_TMP_NAME/old" "$dir/$MS_TMP_NAME" 2>/dev/null
   return 0
}

# Common checks before writing to the destination ; sets MS_DEST
ms_prepare_dest() {
   MS_DEST=$(ms_dest_dir)
   if ! ms_target_available "$MS_CFG_TARGET"; then
      MS_LAST_MSG="$(ms_t "{1} ({2}) non e' montato: collegalo o cambia destinazione." "$(ms_device_name "$MS_CFG_TARGET")" "$MS_CFG_TARGET")"
      return 1
   fi
   if ! mkdir -p "$MS_DEST"; then
      MS_LAST_MSG="$(ms_t "impossibile creare {1}" "$MS_DEST")"
      return 1
   fi
   ms_restore_backups "$MS_DEST"
   if ! ms_write_test "$MS_DEST"; then
      MS_LAST_MSG="$(ms_t "test di scrittura/lettura fallito su {1} (dispositivo in sola lettura o difettoso?)" "$MS_DEST")"
      return 1
   fi
   return 0
}

ms_download_all() {  # non-interactive worker, prints progress ; 0 if no failure
   local names=() name i=0 n ok=0 skip=0 fail=0 rc need=0 free failed=() never=0 known_bad=0 e st
   MS_OP=DOWNLOAD
   if ! ms_prepare_dest; then ms_say "$MS_C_RED" "Errore: {1}" "$MS_LAST_MSG"; ms_hist DOWNLOAD ERRORE "" "$MS_LAST_MSG"; return 1; fi
   ms_romdb_load
   ms_status_warnings
   mapfile -t names < <(ms_rom_list)
   n=${#names[@]}
   if [ "$n" -eq 0 ]; then ms_say "$MS_C_RED" "Errore: elenco ROM non disponibile."; return 1; fi
   if ms_meta_load; then
      ms_t "Metadati archive.org caricati: controllo dimensione + MD5 attivo."
   else
      ms_say "$MS_C_YELLOW" "Metadati archive.org non disponibili: solo controllo zip e rilettura."
   fi
   for name in "${names[@]}"; do
      [ -s "$MS_DEST/$name" ] || need=$(( need + ${MS_META_SIZE[$name]:-0} ))
   done
   free=$(ms_free_bytes "$MS_DEST")
   if [ -n "$free" ] && [ "$need" -gt 0 ] && [ "$need" -gt "$free" ]; then
      ms_say "$MS_C_RED" "Spazio insufficiente su {1}: servono {2}, liberi {3}." "$MS_DEST" "$(ms_human "$need")" "$(ms_human "$free")"
      return 1
   fi
   ms_say "$MS_C_BLUE" "Download ROM MAME in {1} ({2} ROM nell'elenco, da scaricare circa {3})" "$MS_DEST" "$n" "$(ms_human "$need")"
   for name in "${names[@]}"; do
      i=$(( i + 1 ))
      if [ -s "$MS_DEST/$name" ]; then
         skip=$(( skip + 1 ))
         e="${MS_RDB_E[$MS_DEST/$name]:-}"; st=""
         [ -n "$e" ] && IFS=$'\t' read -r _ _ _ st _ <<< "$e"
         case "$st" in ok) ;; bad) known_bad=$(( known_bad + 1 )) ;; *) never=$(( never + 1 )) ;; esac
         (( i % 100 == 0 )) && ms_progress $(( i * 100 / n )) "Controllo ROM presenti ({1}/{2})" "$i" "$n"
         continue
      fi
      ms_progress $(( i * 100 / n )) "ROM {1} di {2}: {3}\nscaricate {4} - gia' presenti {5} - errori {6}" "$i" "$n" "$name" "$ok" "$skip" "$fail"
      printf '[%d/%d] %s ... ' "$i" "$n" "$name"
      ms_download_rom "$name" "$MS_DEST"; rc=$?
      case $rc in
         0) ok=$(( ok + 1 )); echo -e "${MS_C_GREEN}OK${MS_C_NC}" ;;
         2) skip=$(( skip + 1 )); ms_t "presente" ;;
         *) fail=$(( fail + 1 )); failed+=("$name"); echo -e "${MS_C_RED}$(ms_t "ERRORE: {1}" "$MS_LAST_MSG")${MS_C_NC}" ;;
      esac
   done
   ms_progress 100 "Fatto"; ms_progress_end
   ms_say "$MS_C_BLUE" "Fine: {1} scaricate e verificate, {2} gia' presenti, {3} errori." "$ok" "$skip" "$fail"
   if [ "$fail" -gt 0 ]; then
      printf '%s\n' "${failed[@]}" > "$MS_WORK/failed.lst"
      ms_t "ROM non scaricate: {1}" "${failed[*]}"
      ms_t "Elenco errori: {1}/failed.lst" "$MS_WORK"
   fi
   if [ "$never" -gt 0 ] || [ "$known_bad" -gt 0 ]; then
      ms_say "$MS_C_YELLOW" "Nel database: {1} ROM presenti mai verificate, {2} segnate non valide (usa 'Verifica integrita' ROM')." "$never" "$known_bad"
   fi
   ms_hist_run DOWNLOAD "$(ms_t "{1}: {2} scaricate, {3} gia' presenti, {4} errori ({5} mai verificate, {6} non valide nel database)" "$MS_DEST" "$ok" "$skip" "$fail" "$never" "$known_bad")"
   if [ "$MS_CFG_DUP_AFTER_DOWNLOAD" = 1 ]; then
      ms_dup_scan && ms_dup_delete
   fi
   [ "$fail" -eq 0 ]
}

# Verify ROMs already present ; writes MS_WORK/bad.lst
#   mode "quick" (default): ROMs whose size and date did not change since an
#   "ok" check in the database are not read again ; "full": read everything
ms_verify_existing() {
   local mode="${1:-quick}" names=() name n=0 bad=0 good=0 unknown=0 cached=0 dest total i=0
   local size mt f p want merged=0 mcand=()
   declare -A cur=()
   dest=$(ms_dest_dir)
   : > "$MS_WORK/bad.lst" 2>/dev/null || { mkdir -p "$MS_WORK"; : > "$MS_WORK/bad.lst"; }
   [ -d "$dest" ] || { ms_say "$MS_C_RED" "{1} non esiste." "$dest"; return 1; }
   ms_meta_load || ms_say "$MS_C_YELLOW" "Metadati archive.org non disponibili: solo test zip."
   mapfile -t names < <(ms_rom_list)
   total=${#names[@]}
   ms_progress 0 "Lettura database e dimensioni dei file..."
   ms_romdb_load
   # size and date of every file with one process
   while IFS='|' read -r size mt f; do
      [ -n "$f" ] && cur["${f##*/}"]="$size|$mt"
   done < <(find "$dest" -maxdepth 1 -type f -exec stat -c '%s|%Y|%n' {} + 2>/dev/null)
   if [ "$mode" = full ]; then
      ms_say "$MS_C_BLUE" "Verifica completa ROM in {1} (rilettura di tutti i file)..." "$dest"
   else
      ms_say "$MS_C_BLUE" "Verifica ROM in {1} (solo nuove o cambiate dall'ultimo controllo)..." "$dest"
   fi
   for name in "${names[@]}"; do
      i=$(( i + 1 ))
      p="$dest/$name"
      [ -e "$p" ] || continue
      n=$(( n + 1 ))
      size=""; mt=""
      if [ -n "${cur[$name]:-}" ]; then size="${cur[$name]%%|*}"; mt="${cur[$name]#*|}"; fi
      want="${MS_META_MD5[$name]:-}"
      if [ "$mode" != full ] && [ -n "$size" ] && ms_romdb_fresh "$p" "$size" "$mt" "$want" &&
         { [ -z "${MS_META_SIZE[$name]:-}" ] || [ "${MS_META_SIZE[$name]}" = "$size" ] || ms_romdb_trusted "$p"; }; then
         good=$(( good + 1 )); cached=$(( cached + 1 ))
         [ -n "${MS_META_SIZE[$name]:-}" ] || unknown=$(( unknown + 1 ))
         (( cached % 50 == 0 )) && ms_progress $(( i * 100 / total )) "Verifica ROM {1}: {2} (gia' controllata)\ncorrette {3} - non valide {4} - dal database {5}" "$n" "$name" "$good" "$bad" "$cached"
         continue
      fi
      ms_progress $(( i * 100 / total )) "Verifica ROM {1}: {2}\ncorrette {3} - non valide {4} - dal database {5}" "$n" "$name" "$good" "$bad" "$cached"
      if ms_check_file "$p" "$name"; then
         good=$(( good + 1 ))
         [ -n "${MS_META_SIZE[$name]:-}" ] || unknown=$(( unknown + 1 ))
         ms_romdb_put "$p" ok "$(ms_t "verificata")" VERIFICA "$MS_LAST_MD5" "$size" "$mt"
      else
         case "$MS_LAST_CODE" in
            size|md5)
               # different from archive.org: maybe a merged / other version, decided below
               mcand+=("$name"$'\t'"$p"$'\t'"$size"$'\t'"$mt"$'\t'"$MS_LAST_MSG"$'\t'"${MS_META_SIZE[$name]:-0}")
               continue ;;
         esac
         bad=$(( bad + 1 ))
         printf '%s\t%s\n' "$name" "$MS_LAST_MSG" >> "$MS_WORK/bad.lst"
         ms_romdb_put "$p" bad "$MS_LAST_MSG" VERIFICA "$MS_LAST_MD5" "$size" "$mt"
         ms_hist VERIFICA ERRORE "$p" "$MS_LAST_MSG"
      fi
   done
   : > "$MS_WORK/merge_kept.txt"
   if [ "${#mcand[@]}" -gt 0 ]; then
      local mname mp msz mmt mwhy res detail
      ms_progress 96 "ROM diverse da archive.org: controllo se sono merge complete (CRC degli MRA)..."
      ms_mra_scan "" >/dev/null 2>&1
      while IFS=$'\t' read -r mname mp msz mmt mwhy _ res detail; do
         [ -n "$mname" ] || continue
         if [ "$res" = KEEP ]; then
            good=$(( good + 1 )); merged=$(( merged + 1 ))
            ms_romdb_put "$mp" ok "$(ms_t "versione diversa da archive.org, tenuta: {1}" "$detail")" MERGE "" "$msz" "$mmt"
            ms_hist VERIFICA TENUTA "$mp" "$(ms_t "versione diversa da archive.org ({1}): {2}" "$mwhy" "$detail")"
            printf '%s\t%s\n' "$mname" "$detail" >> "$MS_WORK/merge_kept.txt"
         else
            bad=$(( bad + 1 ))
            printf '%s\t%s\n' "$mname" "$mwhy; $detail" >> "$MS_WORK/bad.lst"
            ms_romdb_put "$mp" bad "$mwhy; $detail" VERIFICA "" "$msz" "$mmt"
            ms_hist VERIFICA ERRORE "$mp" "$mwhy; $detail"
         fi
      done < <(printf '%s\n' "${mcand[@]}" | ms_merge_classify)
   fi
   ms_progress 100 "Fatto"; ms_progress_end
   if [ "$merged" -gt 0 ]; then
      ms_t "ROM diverse da archive.org ma complete (merge o altra versione): {1}, tenute e mai sostituite:" "$merged"
      awk -F'\t' '{ print "  " $1 " (" $2 ")" }' "$MS_WORK/merge_kept.txt"
   fi
   ms_say "$MS_C_BLUE" "Verificate {1} ROM: {2} corrette, {3} da riscaricare ({4} senza riferimento archive.org)." "$n" "$good" "$bad" "$unknown"
   if [ "$cached" -gt 0 ]; then
      ms_t "Di queste {1} erano gia' state controllate e non sono cambiate (database): non rilette." "$cached"
      ms_t "Per rileggere tutto usa la verifica completa."
   fi
   ms_hist_run VERIFICA "$(ms_t "{1} ({2}): {3} ROM, {4} corrette ({5} dal database), {6} non valide" "$dest" "$mode" "$n" "$good" "$cached" "$bad")"
   [ "$bad" -eq 0 ]
}

ms_redownload_bad() {  # keeps the old file until the new one is verified
   local name reason dest bakdir ok=0 fail=0 n i=0
   dest=$(ms_dest_dir)
   MS_OP=RISCARICA
   ms_prepare_dest || { ms_say "$MS_C_RED" "Errore: {1}" "$MS_LAST_MSG"; return 1; }
   ms_romdb_load
   bakdir="$dest/$MS_TMP_NAME/old"
   mkdir -p "$bakdir" || return 1
   n=$(wc -l < "$MS_WORK/bad.lst" | tr -d ' ')
   while IFS=$'\t' read -r name reason; do
      [ -n "$name" ] || continue
      i=$(( i + 1 ))
      if ms_romdb_trusted "$dest/$name"; then   # merged ROM: never replaced
         ms_t "{1}: tenuta (ROM merge / altra versione), non sostituita" "$name"; continue
      fi
      ms_progress $(( i * 100 / n )) "Nuovo download {1} di {2}: {3}" "$i" "$n" "$name"
      mv -f -- "$dest/$name" "$bakdir/$name" 2>/dev/null
      printf '%s (%s) ... ' "$name" "$reason"
      if ms_download_rom "$name" "$dest"; then
         rm -f -- "$bakdir/$name"; ok=$(( ok + 1 )); echo "OK"
      else
         mv -f -- "$bakdir/$name" "$dest/$name" 2>/dev/null
         fail=$(( fail + 1 )); ms_t "ERRORE: {1} (file originale ripristinato)" "$MS_LAST_MSG"
      fi
   done < "$MS_WORK/bad.lst"
   rmdir "$bakdir" "$dest/$MS_TMP_NAME" 2>/dev/null
   ms_say "$MS_C_BLUE" "Riscaricate: {1}, errori: {2}" "$ok" "$fail"
   ms_hist_run RISCARICA "$(ms_t "{1}: {2} riscaricate, {3} errori (originale tenuto)" "$dest" "$ok" "$fail")"
   [ "$fail" -eq 0 ]
}

# =============================================================================
#  Duplicates
#   Writes MS_WORK/dup_delete.lst (path<TAB>reason, safe to delete) and
#   MS_WORK/dup_report.txt (human readable, incl. items that are only reported)
# =============================================================================
ms_dup_scan() {
   local dest eff d f rel other a b lst rep names_file
   dest=$(ms_dest_dir)
   lst="$MS_WORK/dup_delete.lst"; rep="$MS_WORK/dup_report.txt"
   mkdir -p "$MS_WORK"; : > "$lst"; : > "$rep"
   eff=$(ms_effective_mame_dir)
   names_file="$MS_WORK/romlist.txt"
   ms_rom_list > "$names_file" 2>/dev/null

   ms_progress 0 "Preparazione..."
   {
      ms_t "Controllo duplicati - destinazione: {1}" "$dest"
      ms_t "Cartella usata da MiSTer: {1}" "${eff:-$(ms_t "nessuna")}"
      echo
   } >> "$rep"

   # 1) leftovers: zero byte files, wget copies (name.zip.1), temporary files
   ms_progress 2 "Ricerca file vuoti e residui di download..."
   while IFS= read -r d; do
      while IFS= read -r -d '' f; do
         printf '%s\t%s\n' "$f" "$(ms_t "file vuoto o residuo di download")" >> "$lst"
      done < <(find "$d" -type f \( -size 0 -o -name '*.zip.[0-9]' -o -name '*.zip.[0-9][0-9]' -o -path "*/$MS_TMP_NAME/*.part" -o -path "*/$MS_TMP_NAME/write_test.*" \) -print0 2>/dev/null)
   done < <(ms_all_mame_dirs)

   # 2) same name with different upper/lower case in one folder (ext4 drives)
   ms_progress 8 "Ricerca nomi uguali con maiuscole/minuscole diverse..."
   while IFS= read -r d; do
      find "$d" -maxdepth 1 -type f -print 2>/dev/null | awk -F/ '
         { n = $NF; l = tolower(n); c[l]++; p[l] = p[l] "\t" $0 }
         END { for (l in c) if (c[l] > 1) print substr(p[l], 2) }' |
      while IFS=$'\t' read -r -a group; do
         local keep="" g same=1 lc
         for g in "${group[@]}"; do
            if grep -qxF "${g##*/}" "$names_file"; then keep="$g"; fi
         done
         if [ -z "$keep" ]; then
            for g in "${group[@]}"; do
               lc="${g##*/}"; lc="${lc,,}"
               [ "${g##*/}" = "$lc" ] && keep="$g"
            done
         fi
         [ -n "$keep" ] || keep="${group[0]}"
         a=$(ms_md5 "$keep")
         for g in "${group[@]}"; do
            [ "$g" = "$keep" ] && continue
            [ "$(ms_md5 "$g")" = "$a" ] || same=0
         done
         if [ "$same" = 1 ]; then
            for g in "${group[@]}"; do
               [ "$g" = "$keep" ] || printf '%s\t%s\n' "$g" "$(ms_t "stesso file di {1} (maiuscole/minuscole)" "${keep##*/}")" >> "$lst"
            done
         else
            ms_t "SOLO SEGNALATO: nomi uguali ma contenuto diverso: {1}" "${group[*]}" >> "$rep"
         fi
      done
   done < <(ms_all_mame_dirs)

   # 3) the same ROM in another mame folder (only when the destination is the
   #    folder MiSTer uses, otherwise deleting could remove the copies in use)
   ms_progress 12 "Lettura cartella {1}..." "$dest"
   local -A dsize=()
   local size total i
   if [ -d "$dest" ]; then
      while IFS='|' read -r size f; do
         [ -n "$f" ] && dsize["${f#"$dest"/}"]="$size"
      done < <(ms_list_sizes "$dest")
   fi
   if [ -d "$dest" ] && [ -n "$eff" ] && ms_same_dir "$eff" "$dest"; then
      local cands=() others=()
      while IFS= read -r other; do
         ms_same_dir "$other" "$dest" || others+=("$other")
      done < <(ms_all_mame_dirs)
      for other in "${others[@]}"; do
         ms_progress 15 "Lettura cartella {1}..." "$other"
         while IFS='|' read -r size f; do
            [ -n "$f" ] || continue
            rel="${f#"$other"/}"
            [ "$size" -gt 0 ] 2>/dev/null || continue
            [ -n "${dsize[$rel]:-}" ] || continue
            if [ "${dsize[$rel]}" = "$size" ]; then
               cands+=("$f|$dest/$rel")
            else
               ms_t "SOLO SEGNALATO: {1} diverso da {2}/{3} (dimensione diversa, tenuti entrambi)" "$f" "$dest" "$rel" >> "$rep"
            fi
         done < <(ms_list_sizes "$other")
      done
      total=${#cands[@]}; i=0
      local pair
      for pair in "${cands[@]}"; do
         i=$(( i + 1 ))
         f="${pair%%|*}"; other="${pair#*|}"
         ms_progress $(( 20 + 60 * i / total )) "Confronto copie su altre periferiche ({1}/{2})\n{3}" "$i" "$total" "${f##*/}"
         # never delete the same physical file seen through two paths
         [ "$(stat -c '%d:%i' -- "$f" 2>/dev/null)" = "$(stat -c '%d:%i' -- "$other" 2>/dev/null)" ] && continue
         if [ "$(ms_md5 "$f")" = "$(ms_md5 "$other")" ]; then
            printf '%s\t%s\n' "$f" "$(ms_t "copia identica di {1}" "$other")" >> "$lst"
         else
            ms_t "SOLO SEGNALATO: {1} diverso da {2} (tenuti entrambi)" "$f" "$other" >> "$rep"
         fi
      done
   elif [ -n "$eff" ] && [ -d "$dest" ]; then
      ms_t "Copie su altri dispositivi NON controllate: MiSTer usa {1} e non {2}." "$eff" "$dest" >> "$rep"
      ms_t "Esegui prima 'Migra cartella games/mame'." >> "$rep"
   fi

   # 4) same content under different names in the destination: reported only,
   #    because each .mra asks for a precise zip name. Only files with the same
   #    size are hashed.
   if [ -d "$dest" ]; then
      local same=()
      mapfile -t same < <(ms_list_sizes "$dest" 1 | awk -F'|' '
         { n = $2; l = tolower(n) } l ~ /\.zip$/ && $1 > 0 { print $1 "|" n }' | sort -t'|' -k1,1n | awk -F'|' '
         { s[NR] = $1; p[NR] = $2 }
         END { for (i = 1; i <= NR; i++) if (s[i] == s[i-1] || s[i] == s[i+1]) print p[i] }')
      total=${#same[@]}; i=0
      for f in "${same[@]}"; do
         i=$(( i + 1 ))
         ms_progress $(( 80 + 19 * i / total )) "Confronto ROM con la stessa dimensione ({1}/{2})\n{3}" "$i" "$total" "${f##*/}"
         printf '%s\t%s\n' "$(ms_md5 "$f")" "$f"
      done | sort | awk -F'\t' -v m="$(ms_t "SOLO SEGNALATO: contenuto identico (servono per .mra diversi):")" '
         $1 == last { if (!shown) { print m " " lastp; shown = 1 }
                      print "      " $2; next }
         { last = $1; lastp = $2; shown = 0 }' >> "$rep"
   fi
   ms_progress 100 "Fatto"

   sort -u -o "$lst" "$lst"
   echo >> "$rep"
   if [ -s "$lst" ]; then
      ms_t "File che possono essere eliminati in sicurezza: {1}" "$(wc -l < "$lst" | tr -d ' ')" >> "$rep"
      awk -F'\t' '{print "  " $1 "  (" $2 ")"}' "$lst" >> "$rep"
   else
      ms_t "Nessun duplicato da eliminare." >> "$rep"
   fi
   ms_log "duplicate scan: $(wc -l < "$lst" | tr -d ' ') removable"
   [ -s "$lst" ]
}

ms_dup_delete() {  # deletes what ms_dup_scan marked as safe
   local f reason n=0 d
   [ -s "$MS_WORK/dup_delete.lst" ] || return 0
   while IFS=$'\t' read -r f reason; do
      [ -n "$f" ] && [ -f "$f" ] || continue
      if rm -f -- "$f"; then
         n=$(( n + 1 )); ms_log "deleted duplicate: $f ($reason)"
         ms_romdb_forget "$f" DUPLICATI; ms_hist DUPLICATI ELIMINATO "$f" "$reason"
      fi
   done < "$MS_WORK/dup_delete.lst"
   while IFS= read -r d; do       # clean empty temp folders
      rmdir "$d/$MS_TMP_NAME" 2>/dev/null
   done < <(ms_all_mame_dirs)
   : > "$MS_WORK/dup_delete.lst"
   ms_say "$MS_C_BLUE" "Eliminati {1} file duplicati." "$n"
   ms_hist_run DUPLICATI "$(ms_t "eliminati {1} file duplicati" "$n")"
}

# =============================================================================
#  Migration of a whole mame folder (copy, verify, then delete the source)
# =============================================================================


# .mra analysis engine (python, one pass). Keeps a database (mra_db.json) with
# size+date and the parsed content of every .mra and the CRC list of every zip,
# so later runs only read the files that were added or changed; entries of
# deleted files are dropped. Real .mra files are always taken; symbolic links
# (Insert-Coin builds its menus with them) only when they point to an existing
# .mra, never followed into folders; dead links are listed.
read -r -d '' MS_PY_MRA <<'PYEOF'
import json, os, re, sys, zipfile, time
# usage: scan WORKDIR ROOT DIR...   (ROOT = parent of the mame folder MiSTer uses, or "")
VERSION = 2
work, root, dirs = sys.argv[2], sys.argv[3], sys.argv[4:]
ATTR = re.compile(r"([A-Za-z_]+)\s*=\s*(?:\"([^\"]*)\"|'([^']*)')")
ZIPA = re.compile(r"(?:^|\s)zip\s*=\s*(?:\"([^\"]*)\"|'([^']*)')")
ROM = re.compile(r"<rom\b([^>]*?)(/?)>", re.I)
PART = re.compile(r"<part\b([^>]*?)/?>", re.I)
def say(pct, text):
    print("@P %d %s" % (pct, text), flush=True)
def sig(st):
    return "%d:%d" % (st.st_mtime_ns, st.st_size)
dbp = os.path.join(work, "mra_db.json")
try:
    db = json.load(open(dbp))
    if db.get("version") != VERSION:
        raise ValueError
except Exception:
    db = {"version": VERSION, "mra": {}, "zip": {}}
# 1) find .mra files: real files always, links only if they point to an existing .mra
say(1, _t("Ricerca dei file .mra..."))
dead, seen, count = [], {}, 0
for d in dirs:
    if not os.path.isdir(d):
        continue
    for cur, dn, fn in os.walk(d, followlinks=False):
        for n in dn:
            p = os.path.join(cur, n)
            if os.path.islink(p) and not os.path.exists(p):
                dead.append("%s -> %s" % (p, os.readlink(p)))
        for n in fn:
            count += 1
            if count % 500 == 0:
                say(2, _t("Ricerca dei file .mra: %d file esaminati") % count)
            p = os.path.join(cur, n)
            if os.path.islink(p):
                if not os.path.exists(p):
                    dead.append("%s -> %s" % (p, os.readlink(p)))
                    continue
                if not os.path.isfile(p):
                    continue
            if not n.lower().endswith(".mra"):
                continue
            r = os.path.realpath(p)
            if r in seen and not (seen[r] != r and p == r):
                continue
            seen[r] = p                    # prefer the real file over a link to it

files = [(p, r) for r, p in seen.items()]
# 2) parse only new or changed .mra (database by real path)
old, new = db["mra"], {}
parsed = cached = 0
total = len(files) or 1
for i, (p, r) in enumerate(files, 1):
    if i % 100 == 0:
        say(5 + 60 * i // total, _t("Lettura MRA %d di %d (nuovi o modificati: %d)\\n%s") % (i, len(files), parsed, os.path.basename(p)))
    try:
        s = sig(os.stat(r))
    except OSError:
        continue
    e = old.get(r)
    if e and e.get("sig") == s:
        cached += 1
        e["path"] = p
        new[r] = e
        continue
    parsed += 1
    try:
        txt = open(r, encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    zips = [a or b for a, b in ZIPA.findall(txt)]
    roms = []
    for m in ROM.finditer(txt):
        if m.group(2) == "/":
            continue
        a = {k.lower(): (v1 or v2) for k, v1, v2 in ATTR.findall(m.group(1))}
        end = txt.find("</rom>", m.end())
        body = txt[m.end(): end if end >= 0 else len(txt)]
        need = {}
        for pm in PART.finditer(body):
            pa = {k.lower(): (v1 or v2) for k, v1, v2 in ATTR.findall(pm.group(1))}
            c = pa.get("crc", "").strip().lower()
            z = pa.get("zip") or a.get("zip") or ""
            if c and z:
                need.setdefault(z, set()).add(c.zfill(8))
        roms += [[z, sorted(c)] for z, c in need.items()]
    new[r] = {"sig": s, "path": p, "zips": zips, "roms": roms}
removed = len(set(old) - set(new))
db["mra"] = new
with open(os.path.join(work, "mra_files.lst"), "w") as f:
    for e in new.values():
        f.write(e["path"] + "\n")
with open(os.path.join(work, "mra_deadlinks.txt"), "w") as f:
    for l in dead:
        f.write(l + "\n")
with open(os.path.join(work, "mra_zips.txt"), "w") as f:
    for e in new.values():
        for z in e["zips"]:
            f.write("%s\t%s\n" % (e["path"], z))
idx = set()
for e in new.values():
    for spec, crcs in e["roms"]:
        for z in spec.split("|"):
            z = z.strip().rsplit("/", 1)[-1].lower()
            if z:
                idx.update("%s\t%s" % (z, c) for c in crcs)
with open(os.path.join(work, "mra_crc.idx"), "w") as f:
    for l in sorted(idx):
        f.write(l + "\n")
# 3) CRC check against the zips of the folder MiSTer uses (zip contents cached too)
checked = bad = 0
zold, znew = db["zip"], {}
def crcs(z):
    p = root + z if z.startswith("/") else os.path.join(root, "mame", z)
    if p in znew:
        return znew[p]["crcs"]
    try:
        s = sig(os.stat(p))
    except OSError:
        return None
    e = zold.get(p)
    if not (e and e.get("sig") == s):
        try:
            c = sorted("%08x" % (i.CRC & 0xffffffff) for i in zipfile.ZipFile(p).infolist())
        except Exception:
            c = []
        e = {"sig": s, "crcs": c}
    znew[p] = e
    return e["crcs"]
badf = open(os.path.join(work, "mra_crc_bad.txt"), "w")
if root:
    n = 0
    for e in new.values():
        n += 1
        if n % 100 == 0:
            say(65 + 30 * n // total, _t("Controllo CRC dentro gli zip: MRA %d di %d") % (n, len(new)))
        for spec, want in e["roms"]:
            have, exists = set(), False
            for z in [x.strip() for x in spec.split("|") if x.strip()]:
                h = crcs(z)
                if h is not None:
                    exists = True
                    have.update(h)
            if not exists:
                continue
            checked += 1
            miss = set(want) - have
            if miss:
                bad += 1
                badf.write("%s\t%s\t%d/%d\n" % (os.path.basename(e["path"]), spec, len(want) - len(miss), len(want)))
    db["zip"] = znew
badf.close()
tmp = dbp + ".tmp"
with open(tmp, "w") as f:
    json.dump(db, f)
os.replace(tmp, dbp)
print("@S %d %d %d %d %d %d %d" % (len(new), len(dead), parsed, cached, removed, checked, bad), flush=True)
PYEOF

ms_mra_scan() {  # [mame_root] -> files in MS_WORK, sets MS_MRA_STATS="mra dead parsed cached removed checked bad"
   local py line
   py=$(ms_python); [ -n "$py" ] || { MS_MRA_STATS="0 0 0 0 0 0 0"; return 1; }
   mkdir -p "$MS_WORK"
   MS_MRA_STATS=""
   local dirs=()
   mapfile -t dirs < <(ms_mra_dirs)
   while IFS= read -r line; do
      case "$line" in
         "@P "*) line="${line#@P }"; ms_progress "${line%% *}" "${line#* }" ;;
         "@S "*) MS_MRA_STATS="${line#@S }" ;;
      esac
   done < <("$py" -c "$MS_PY_TR$MS_PY_MRA" scan "$MS_WORK" "${1:-}" "${dirs[@]}" 2>>"$MS_LOG")
   [ -n "$MS_MRA_STATS" ] || { MS_MRA_STATS="0 0 0 0 0 0 0"; return 1; }
   ms_log "mra scan: $MS_MRA_STATS (mra dead parsed cached removed checked bad)"
   MS_MRA_IDX_OK=1
   return 0
}

ms_mra_files() { ms_mra_scan ""; }
ms_mra_crc_index() { ms_mra_scan ""; }

ms_mra_score() {  # zipname file -> "matched/expected" CRCs the .mra files ask for in that zip
   local py
   py=$(ms_python); [ -n "$py" ] && [ -s "$MS_WORK/mra_crc.idx" ] || { echo "0/0"; return 0; }
   "$py" -c '
import sys, zipfile
name = sys.argv[1].lower()
want = set()
for line in open(sys.argv[3]):
    z, _, c = line.rstrip("\n").partition("\t")
    if z == name:
        want.add(c)
try:
    have = {"%08x" % (i.CRC & 0xffffffff) for i in zipfile.ZipFile(sys.argv[2]).infolist()}
except Exception:
    print("-1/%d" % len(want)); sys.exit(0)
print("%d/%d" % (len(want & have), len(want)))
' "$1" "$2" "$MS_WORK/mra_crc.idx" 2>/dev/null || echo "0/0"
}

# Decide which of two different copies of the same ROM to keep.
# Order: zip readable > MD5 of archive.org > CRCs asked by the .mra files >
# bigger file > the one already in the destination. Sets MS_PICK (src|dst)
# and MS_PICK_WHY.
ms_pick_better() {  # src_file dst_file
   local s="$1" d="$2" name="${1##*/}" zs zd want ms md ss sd ssz dsz
   zs=0; zd=0
   ms_zip_ok "$s" && zs=1
   ms_zip_ok "$d" && zd=1
   if [ "$zs" != "$zd" ]; then
      if [ "$zs" = 1 ]; then MS_PICK=src; else MS_PICK=dst; fi
      MS_PICK_WHY="$(ms_t "l'altra copia e' uno zip danneggiato")"; return 0
   fi
   want="${MS_META_MD5[$name]:-}"
   if [ -n "$want" ]; then
      ms=$(ms_md5 "$s"); md=$(ms_md5 "$d")
      if [ "$ms" = "$want" ] && [ "$md" != "$want" ]; then MS_PICK=src; MS_PICK_WHY="$(ms_t "MD5 uguale a quello di Insert-Coin (archive.org)")"; return 0; fi
      if [ "$md" = "$want" ] && [ "$ms" != "$want" ]; then MS_PICK=dst; MS_PICK_WHY="$(ms_t "MD5 uguale a quello di Insert-Coin (archive.org)")"; return 0; fi
   fi
   if [ "${MS_MRA_IDX_OK:-0}" = 1 ]; then
      ss=$(ms_mra_score "$name" "$s"); sd=$(ms_mra_score "$name" "$d")
      if [ "${ss#*/}" != 0 ] && [ "${ss%/*}" != "${sd%/*}" ]; then
         if [ "${ss%/*}" -gt "${sd%/*}" ]; then MS_PICK=src; else MS_PICK=dst; fi
         MS_PICK_WHY="$(ms_t "CRC richiesti dagli MRA: {1} contro {2}" "$ss" "$sd")"; return 0
      fi
   fi
   ssz=$(ms_size "$s"); dsz=$(ms_size "$d")
   if [ "$ssz" -gt "$dsz" ]; then MS_PICK=src; MS_PICK_WHY="$(ms_t "piu' grande ({1} contro {2})" "$(ms_human "$ssz")" "$(ms_human "$dsz")")"; return 0; fi
   if [ "$dsz" -gt "$ssz" ]; then MS_PICK=dst; MS_PICK_WHY="$(ms_t "piu' grande ({1} contro {2})" "$(ms_human "$dsz")" "$(ms_human "$ssz")")"; return 0; fi
   MS_PICK=dst; MS_PICK_WHY="$(ms_t "stessa dimensione e nessun riferimento: tenuta quella gia' presente")"
   return 0
}

ms_migrate() {  # src_dir dst_dir ; writes MS_WORK/migrate_report.txt
   local src="$1" dst="$2" f rel tmp need=0 free moved=0 dups=0 conflicts=0 errors=0 rep
   local replaced=0 discard="$MS_WORK/migrate_discarded.lst" dname
   rep="$MS_WORK/migrate_report.txt"
   mkdir -p "$MS_WORK"; : > "$rep"; : > "$discard"
   MS_MRA_IDX_OK=0
   if [ ! -d "$src" ]; then ms_t "Sorgente {1} inesistente" "$src" | tee -a "$rep"; return 1; fi
   local rsrc rdst
   rsrc=$(ms_realpath "$src")
   rdst=$(ms_realpath "$(dirname "$dst")")/$(basename "$dst")
   if [ "$rsrc" = "$rdst" ]; then ms_t "Sorgente e destinazione coincidono." | tee -a "$rep"; return 1; fi
   case "$rdst/" in "$rsrc/"*)
      ms_t "La destinazione e' dentro la sorgente." | tee -a "$rep"; return 1 ;;
   esac
   mkdir -p "$dst" || { ms_t "Impossibile creare {1}" "$dst" | tee -a "$rep"; return 1; }
   if ms_same_dir "$src" "$dst"; then ms_t "Sorgente e destinazione coincidono." | tee -a "$rep"; return 1; fi
   if ! ms_write_test "$dst"; then ms_t "Test di scrittura/lettura fallito su {1}" "$dst" | tee -a "$rep"; return 1; fi
   ms_restore_backups "$src"
   ms_romdb_load

   ms_t "Analisi di {1} in corso (calcolo spazio necessario)..." "$src"
   local size total=0 count=0
   # one stat call for all files instead of one process per file (slow on MiSTer)
   while IFS='|' read -r size f; do
      [ -n "$f" ] || continue
      total=$(( total + 1 ))
      rel="${f#"$src"/}"
      if [ ! -e "$dst/$rel" ]; then need=$(( need + size )); count=$(( count + 1 ))
      else need=$(( need + size )); fi      # a better copy may replace the existing one
   done < <(find "$src" -path "$src/$MS_TMP_NAME" -prune -o -type f -exec stat -c '%s|%n' {} + 2>/dev/null)
   free=$(ms_free_bytes "$dst")
   if [ -n "$free" ] && [ "$need" -gt "$free" ]; then
      ms_t "Spazio insufficiente su {1}: servono {2}, liberi {3}." "$dst" "$(ms_human "$need")" "$(ms_human "$free")" | tee -a "$rep"
      return 1
   fi
   ms_say "$MS_C_BLUE" "Migrazione {1} -> {2}: {3} file, {4} da copiare ({5})" "$src" "$dst" "$total" "$count" "$(ms_human "$need")"
   ms_t "Ogni file viene copiato, riletto e confrontato: con molti GB puo' richiedere decine di minuti."
   local i=0 idx_built=0
   mkdir -p "$dst/$MS_TMP_NAME" || return 1
   ms_meta_load >/dev/null 2>&1
   dname="$(ms_device_name "$(ms_device_of "$src")") ($src)"

   while IFS= read -r -d '' f; do
      rel="${f#"$src"/}"
      i=$(( i + 1 ))
      if [ ! -s "$f" ]; then rm -f -- "$f"; continue; fi
      if [ -e "$dst/$rel" ]; then
         if [ "$(ms_size "$f")" = "$(ms_size "$dst/$rel")" ] && [ "$(ms_md5 "$f")" = "$(ms_md5 "$dst/$rel")" ]; then
            rm -f -- "$f"; dups=$(( dups + 1 ))
            ms_log "migrate: $rel already in destination, source copy removed"
            ms_romdb_forget "$f" MIGRAZIONE
            continue
         fi
         # two different copies: keep the better one in the destination, the
         # other one stays (or ends up) in the source folder as "discarded"
         conflicts=$(( conflicts + 1 ))
         if [ "$idx_built" = 0 ]; then
            idx_built=1
            ms_progress $(( i * 100 / total )) "Copie diverse trovate: lettura dei CRC richiesti dagli MRA..."
            ms_mra_crc_index
         fi
         ms_progress $(( i * 100 / total )) "File {1} di {2}: confronto {3}\nspostati {4} - gia' presenti {5} - copie diverse {6} - errori {7}" "$i" "$total" "$rel" "$moved" "$dups" "$conflicts" "$errors"
         case "$rel" in
            */*) MS_PICK=dst; MS_PICK_WHY="$(ms_t "file in sottocartella: tenuta quella gia' presente")" ;;
            *)   ms_pick_better "$f" "$dst/$rel" ;;
         esac
         if [ "$MS_PICK" = dst ]; then
            printf '%s\t%s\n' "$f" "$(ms_t "scartata, in {1} tenuta quella migliore: {2}" "$dst" "$MS_PICK_WHY")" >> "$discard"
            ms_t "SCARTATA: {1} ({2})" "$f" "$MS_PICK_WHY" >> "$rep"
            continue
         fi
         # the source copy is better: swap the two files, verifying each copy
         printf '[%d/%d] %s (%s) ... ' "$i" "$total" "$rel" "$(ms_t "sostituisce la copia peggiore")"
         if ms_swap_copies "$f" "$dst/$rel"; then
            replaced=$(( replaced + 1 )); echo "OK"
            ms_romdb_forget "$f" MIGRAZIONE; ms_romdb_forget "$dst/$rel" MIGRAZIONE
            ms_hist MIGRAZIONE SOSTITUITO "$dst/$rel" "$(ms_t "copia di {1} migliore: {2}" "$src" "$MS_PICK_WHY")"
            printf '%s\t%s\n' "$f" "$(ms_t "scartata (era in {1}), sostituita da quella migliore: {2}" "$dst" "$MS_PICK_WHY")" >> "$discard"
            ms_t "SOSTITUITA: {1}/{2} con la copia di {3} ({4})" "$dst" "$rel" "$src" "$MS_PICK_WHY" >> "$rep"
         else
            errors=$(( errors + 1 )); ms_t "ERRORE (file lasciati come prima)"
            ms_t "ERRORE sostituzione: {1}/{2}" "$dst" "$rel" >> "$rep"
            ms_hist MIGRAZIONE ERRORE "$dst/$rel" "$(ms_t "sostituzione con la copia di {1} fallita" "$src")"
         fi
         continue
      fi
      ms_progress $(( i * 100 / total )) "File {1} di {2}: {3}\nspostati {4} - gia' presenti {5} - copie diverse {6} - errori {7}" "$i" "$total" "$rel" "$moved" "$dups" "$conflicts" "$errors"
      printf '[%d/%d] %s ... ' "$i" "$total" "$rel"
      mkdir -p "$(dirname "$dst/$rel")" || { errors=$(( errors + 1 )); ms_t "ERRORE"; continue; }
      tmp="$dst/$MS_TMP_NAME/migrate.part"
      if cp -- "$f" "$tmp" 2>/dev/null; then
         touch -r "$f" "$tmp" 2>/dev/null
         ms_drop_cache
         if [ "$(ms_size "$f")" = "$(ms_size "$tmp")" ] && [ "$(ms_md5 "$f")" = "$(ms_md5 "$tmp")" ] && mv -f -- "$tmp" "$dst/$rel"; then
            sync
            rm -f -- "$f"; moved=$(( moved + 1 )); echo "OK"
            ms_romdb_move "$f" "$dst/$rel" MIGRAZIONE
            continue
         fi
      fi
      rm -f -- "$tmp"
      errors=$(( errors + 1 )); ms_t "ERRORE (sorgente conservata)"
      ms_t "ERRORE copia: {1}" "$f" >> "$rep"
      ms_hist MIGRAZIONE ERRORE "$f" "$(ms_t "copia in {1} fallita, sorgente conservata" "$dst")"
   done < <(find "$src" -path "$src/$MS_TMP_NAME" -prune -o -type f -print0 2>/dev/null)
   ms_progress 100 "Pulizia cartelle vuote..."; ms_progress_end
   rmdir "$dst/$MS_TMP_NAME" 2>/dev/null
   rm -rf -- "${src:?}/$MS_TMP_NAME"

   # remove empty folders of the source, the source itself included: an empty
   # folder with higher priority would still be chosen by MiSTer
   find "$src" -depth -type d 2>/dev/null | while IFS= read -r f; do rmdir -- "$f" 2>/dev/null; done
   {
      ms_t "Spostati e verificati: {1}" "$moved"
      ms_t "Gia' presenti identiche (copia sorgente eliminata): {1}" "$dups"
      ms_t "Copie diverse: {1} (sostituite con quella migliore: {2})" "$conflicts" "$replaced"
      ms_t "Duplicati scartati rimasti in {1}: {2}" "$dname" "$(wc -l < "$discard" | tr -d ' ')"
      ms_t "Errori: {1}" "$errors"
      if [ -d "$src" ]; then ms_t "La cartella {1} contiene ancora file." "$src"; else ms_t "Cartella {1} rimossa (vuota)." "$src"; fi
   } >> "$rep"
   ms_log "migrate $src -> $dst: moved=$moved dups=$dups different=$conflicts replaced=$replaced errors=$errors"
   ms_hist_run MIGRAZIONE "$(ms_t "{1} -> {2}: {3} spostati, {4} gia' presenti, {5} copie diverse ({6} sostituite), {7} errori" "$src" "$dst" "$moved" "$dups" "$conflicts" "$replaced" "$errors")"
   [ "$errors" -eq 0 ]
}

ms_device_of() {  # path -> device root (MS_BASE or MS_MEDIA/usbN, network...)
   case "$1" in
      "$MS_MEDIA"/usb[0-9]*) local r="${1#"$MS_MEDIA"/}"; echo "$MS_MEDIA/${r%%/*}" ;;
      *) echo "$MS_BASE" ;;
   esac
}

# The source copy is better than the destination one: put the source copy in
# the destination and the old destination copy in the source folder, so it
# can be kept or deleted at the end. Every copy is verified with MD5.
ms_swap_copies() {  # src_file dst_file
   local s="$1" d="$2" name="${1##*/}" sd dd new old back ms md
   sd="${s%/*}/$MS_TMP_NAME"; dd="${d%/*}/$MS_TMP_NAME"
   mkdir -p "$sd" "$dd/old" || return 1
   new="$dd/swap_new.part"; old="$dd/old/$name"; back="$sd/swap_back.part"
   ms=$(ms_md5 "$s"); md=$(ms_md5 "$d")
   cp -- "$s" "$new" 2>/dev/null || { rm -f -- "$new"; return 1; }
   ms_drop_cache
   [ "$(ms_md5 "$new")" = "$ms" ] || { rm -f -- "$new"; return 1; }
   mv -f -- "$d" "$old" || { rm -f -- "$new"; return 1; }       # same filesystem: rename
   if ! mv -f -- "$new" "$d"; then mv -f -- "$old" "$d"; rm -f -- "$new"; return 1; fi
   sync
   # old destination copy -> source folder (replaces the source copy, now in $d)
   if cp -- "$old" "$back" 2>/dev/null && ms_drop_cache && [ "$(ms_md5 "$back")" = "$md" ] && mv -f -- "$back" "$s"; then
      rm -f -- "$old"
   else
      # could not bring it back: keep it next to the destination, never lose it
      rm -f -- "$back"
      mv -f -- "$old" "${d%/*}/$MS_TMP_NAME/kept_$name" 2>/dev/null
      ms_log "swap: old copy of $name kept in ${d%/*}/$MS_TMP_NAME/kept_$name"
   fi
   rmdir "$dd/old" "$dd" "$sd" 2>/dev/null
   sync
   return 0
}

ms_delete_discarded() {  # deletes the files listed by the last migration
   local f why n=0
   [ -s "$MS_WORK/migrate_discarded.lst" ] || return 0
   while IFS=$'\t' read -r f why; do
      [ -n "$f" ] && [ -f "$f" ] || continue
      rm -f -- "$f" && { n=$(( n + 1 )); ms_log "deleted discarded duplicate: $f ($why)"; ms_romdb_forget "$f" MIGRAZIONE; ms_hist MIGRAZIONE ELIMINATO "$f" "$why"; }
      rmdir -- "${f%/*}" 2>/dev/null
   done < "$MS_WORK/migrate_discarded.lst"
   : > "$MS_WORK/migrate_discarded.lst"
   ms_romdb_compact
   echo "$n"
}

# =============================================================================
#  ROMs in mame folders that MiSTer does not read (e.g. the SD card after
#  choosing a USB drive)
# =============================================================================
ms_unused_dirs() {  # existing mame folders with files, not used by MiSTer and not the destination
   local d eff dest
   eff=$(ms_effective_mame_dir); dest=$(ms_dest_dir)
   while IFS= read -r d; do
      [ -n "$eff" ] && ms_same_dir "$d" "$eff" && continue
      [ -d "$dest" ] && ms_same_dir "$d" "$dest" && continue
      [ "$(ms_count_files "$d")" -gt 0 ] || continue
      echo "$d"
   done < <(ms_all_mame_dirs)
}

ms_delete_unused() {  # dir mode(dups|all) ; writes MS_WORK/unused_report.txt
   local dir="$1" mode="$2" eff rep f rel size total=0 i=0 del=0 kept=0 list=()
   rep="$MS_WORK/unused_report.txt"
   mkdir -p "$MS_WORK"; : > "$rep"
   eff=$(ms_effective_mame_dir)
   # safety: never touch the folder MiSTer uses or the chosen destination
   if [ ! -d "$dir" ] || { [ -n "$eff" ] && ms_same_dir "$dir" "$eff"; } || { [ -d "$(ms_dest_dir)" ] && ms_same_dir "$dir" "$(ms_dest_dir)"; }; then
      ms_t "Rifiutato: {1} e' la cartella usata da MiSTer o la destinazione scelta." "$dir" >> "$rep"
      return 1
   fi
   ms_progress 0 "Lettura cartella {1}..." "$dir"
   while IFS='|' read -r size f; do [ -n "$f" ] && list+=("$size|$f"); done < <(ms_list_sizes "$dir")
   total=${#list[@]}
   for f in "${list[@]}"; do
      size="${f%%|*}"; f="${f#*|}"; rel="${f#"$dir"/}"
      i=$(( i + 1 ))
      ms_progress $(( i * 100 / total )) "File {1} di {2}: {3}\neliminati {4} - tenuti {5}" "$i" "$total" "$rel" "$del" "$kept"
      if [ "$mode" = all ]; then
         # never delete a file that is the very same file of the active folder (same disk mounted twice)
         if [ -n "$eff" ] && [ -e "$eff/$rel" ] &&
            [ "$(stat -c '%d:%i' -- "$f" 2>/dev/null)" = "$(stat -c '%d:%i' -- "$eff/$rel" 2>/dev/null)" ]; then
            kept=$(( kept + 1 )); ms_t "TENUTO (e' lo stesso file di {1}): {2}" "$eff" "$f" >> "$rep"; continue
         fi
         rm -f -- "$f" && { del=$(( del + 1 )); ms_romdb_forget "$f" NON_USATE; }
         continue
      fi
      # dups: delete only when the active folder has an identical copy
      if [ -n "$eff" ] && [ -f "$eff/$rel" ] && [ "$(ms_size "$eff/$rel")" = "$size" ] &&
         [ "$(stat -c '%d:%i' -- "$f" 2>/dev/null)" != "$(stat -c '%d:%i' -- "$eff/$rel" 2>/dev/null)" ] &&
         [ "$(ms_md5 "$f")" = "$(ms_md5 "$eff/$rel")" ]; then
         rm -f -- "$f" && { del=$(( del + 1 )); ms_romdb_forget "$f" NON_USATE; }
      else
         kept=$(( kept + 1 ))
         ms_t "TENUTO (non presente o diverso in {1}): {2}" "${eff:-$(ms_t "cartella attiva")}" "$f" >> "$rep"
      fi
   done
   find "$dir" -depth -type d 2>/dev/null | while IFS= read -r f; do rmdir -- "$f" 2>/dev/null; done
   ms_progress 100 "Fatto"; ms_progress_end
   {
      echo
      ms_t "Eliminati: {1}   Tenuti: {2}" "$del" "$kept"
      if [ -d "$dir" ]; then ms_t "La cartella {1} contiene ancora file." "$dir"; else ms_t "Cartella {1} rimossa." "$dir"; fi
   } >> "$rep"
   ms_log "delete unused ($mode) $dir: deleted=$del kept=$kept"
   ms_hist_run NON_USATE "$(ms_t "{1} ({2}): {3} eliminati, {4} tenuti" "$dir" "$mode" "$del" "$kept")"
   return 0
}

# =============================================================================
#  MRA check: every zip="..." must exist in the folder MiSTer uses
# =============================================================================
ms_mra_dirs() {  # _Arcade folders to analyse, one per line
   local d dirs=()
   if [ -n "$MS_ARCADE_DIRS" ]; then
      read -r -a dirs <<< "$MS_ARCADE_DIRS"
   else
      dirs=("$MS_BASE/_Arcade")
      while IFS= read -r d; do [ -d "$d/_Arcade" ] && dirs+=("$d/_Arcade"); done < <(ms_list_usb)
   fi
   printf '%s\n' "${dirs[@]}"
}


ms_check_mra() {  # writes MS_WORK/mra_report.txt ; 0 when nothing is missing
   local eff root dirs=() d rep zips mra spec alt found missing=0 total=0 elsewhere=0 z cand
   rep="$MS_WORK/mra_report.txt"
   mkdir -p "$MS_WORK"; : > "$rep"
   eff=$(ms_effective_mame_dir)
   if [ -z "$eff" ]; then
      ms_t "Nessuna cartella mame trovata: MiSTer non trovera' le ROM." >> "$rep"
      return 1
   fi
   root="${eff%/*}"
   mapfile -t dirs < <(ms_mra_dirs)
   zips="$MS_WORK/mra_zips.txt"
   : > "$zips"
   local nmra ndead st=()
   ms_mra_scan "$root"
   read -r -a st <<< "$MS_MRA_STATS"
   nmra=${st[0]}; ndead=${st[1]}
   ms_progress 96 "Controllo delle ROM mancanti..."
   {
      ms_t "Verifica MRA"
      ms_t "Cartella ROM usata da MiSTer: {1}" "$eff"
      ms_t "Cartelle MRA analizzate: {1}" "${dirs[*]}"
      ms_t "File .mra analizzati: {1} (anche tramite collegamenti validi, senza doppioni)" "$nmra"
      ms_t "  letti ora (nuovi o modificati): {1}, dal database: {2}, tolti dal database (eliminati): {3}" "${st[2]}" "${st[3]}" "${st[4]}"
      ms_t "Collegamenti morti saltati: {1}" "$ndead"
      echo
   } >> "$rep"
   declare -A ms_seen=()
   local others=()
   while IFS= read -r d; do
      ms_same_dir "$d" "$eff" || others+=("$d")
   done < <(ms_all_mame_dirs)
   local lines line=0
   lines=$(wc -l < "$zips" | tr -d ' ')
   while IFS=$'\t' read -r mra spec; do
      line=$(( line + 1 ))
      (( line % 25 == 0 )) && ms_progress $(( 10 + 90 * line / lines )) "Controllo ROM richieste dagli MRA ({1}/{2})\n{3}" "$line" "$lines" "${mra##*/}"
      [ -n "$spec" ] || continue
      if [ -n "${ms_seen[$spec]:-}" ]; then
         [ "${ms_seen[$spec]}" = 0 ] && ms_t "MANCANTE: {1}   <- {2}" "$spec" "${mra##*/}" >> "$rep"
         continue
      fi
      total=$(( total + 1 ))
      found=0
      IFS='|' read -r -a alt <<< "$spec"
      for z in "${alt[@]}"; do
         [ -n "$z" ] || continue
         if [ "${z:0:1}" = "/" ]; then cand="$root$z"; else cand="$root/mame/$z"; fi
         if [ -f "$cand" ]; then found=1; break; fi
      done
      ms_seen[$spec]=$found
      if [ "$found" = 0 ]; then
         missing=$(( missing + 1 ))
         ms_t "MANCANTE: {1}   <- {2}" "$spec" "${mra##*/}" >> "$rep"
         for z in "${alt[@]}"; do
            for d in "${others[@]}"; do
               if [ -f "$d/${z#/mame/}" ]; then
                  ms_t "   presente in {1} (cartella NON usata da MiSTer)" "$d" >> "$rep"
                  elsewhere=$(( elsewhere + 1 ))
                  break 2
               fi
            done
         done
      fi
   done < "$zips"
   local crcres="${st[5]} ${st[6]}"
   {
      echo
      ms_t "ROM richieste dagli MRA: {1}, mancanti: {2} (di cui {3} presenti in un'altra cartella mame)." "$total" "$missing" "$elsewhere"
      [ "$elsewhere" -gt 0 ] && ms_t "Usa 'Migra cartella games/mame' per portarle nella cartella usata da MiSTer."
      ms_t "Nota: alcune mancanti possono essere normali (giochi non forniti da Insert-Coin)."
      if [ "${crcres:-}" ]; then
         echo
         ms_t "Controllo CRC (le parti richieste da ogni .mra sono dentro lo zip?): {1} controllati, {2} con CRC diversi." "${crcres% *}" "${crcres#* }"
         if [ "${crcres#* }" != 0 ]; then
            ms_t "Questi zip esistono ma sono una versione diversa da quella che l'MRA si aspetta:"
            head -n 300 "$MS_WORK/mra_crc_bad.txt" | awk -F'\t' -v m="$(ms_t "CRC trovati")" '{print "  " $2 "  " m " " $3 "   <- " $1}'
         fi
      fi
      if [ "$ndead" -gt 0 ]; then
         echo
         ms_t "Collegamenti morti (saltati, puntano a file o cartelle che non esistono):"
         head -n 300 "$MS_WORK/mra_deadlinks.txt" | sed 's/^/  /'
         [ "$ndead" -gt 300 ] && ms_t "  ... e altri {1} (elenco completo: {2}/mra_deadlinks.txt)" "$(( ndead - 300 ))" "$MS_WORK"
      fi
   } >> "$rep"
   ms_progress 100 "Fatto"; ms_progress_end
   MS_MRA_SUMMARY="$(ms_t "MRA: {1} ROM richieste, {2} mancanti ({3} in altre cartelle), CRC diversi: {4}" "$total" "$missing" "$elsewhere" "${crcres#* }")"
   ms_log "$MS_MRA_SUMMARY"
   ms_hist_run MRA "$MS_MRA_SUMMARY"
   [ "$missing" -eq 0 ]
}

# =============================================================================
#  Hooks used by Insert-Coin's update/mame.sh and update/mame_cv1k.sh
# =============================================================================
ms_insertcoin_prepare() {  # 0 = use MS_DEST, 1 = integration off, 2 = unavailable
   ms_config_load
   MS_OP=INSERTCOIN
   [ "$MS_CFG_USE_IN_INSERTCOIN" = 1 ] || return 1
   if ! ms_prepare_dest; then
      echo -e "${MS_C_RED}$(ms_t "MAME: {1} - download ROM MAME saltato." "$MS_LAST_MSG")${MS_C_NC}"
      ms_log "insertcoin: $MS_LAST_MSG"
      return 2
   fi
   ms_status_warnings
   ms_meta_load >/dev/null 2>&1
   return 0
}

ms_insertcoin_dl() {  # same output style as Insert-Coin's dl()
   local rc
   [ -s "$MS_DEST/$1" ] && return 0
   echo -n "downloading $1"
   ms_download_rom "$1" "$MS_DEST"; rc=$?
   case $rc in
      0) echo -e "\r${MS_C_BLUE}*${MS_C_NC} $(ms_t "{1} (verificato)" "$1")                    " ;;
      2) echo -e "\r  $(ms_t "{1} presente" "$1")                    " ;;
      *) echo -e "\r${MS_C_RED}$(ms_t "Errore {1}: {2}" "$1" "$MS_LAST_MSG")${MS_C_NC}                    " ;;
   esac
   return 0
}

# =============================================================================
#  Insert-Coin setup (setup.ini) and update, with the same GUI.
#  The ROM downloads (MAME, Neo Geo, Game & Watch) are done by this script,
#  in the folder MiSTer really uses (micro SD or USB): run.sh is started with
#  mame_rom=0 gnw_rom=0 main_mister=0 and setup.ini is put back right after.
# =============================================================================
MS_IC_INI="${MS_IC_INI:-$MS_IC_DIR/setup.ini}"
MS_NEO_URL="${MS_NEO_URL:-https://archive.org/download/mister-neogeo-pack}"
MS_NEO_META_URL="${MS_NEO_META_URL:-$MS_NEO_URL/mister-neogeo-pack_files.xml}"
MS_NEO_XML_URL="${MS_NEO_XML_URL:-https://raw.githubusercontent.com/funkycochise/Insert-Coin_Res/main/romsets.xml}"
MS_GNW_URL="${MS_GNW_URL:-https://archive.org/download/gw_mister}"
MS_GNW_META_URL="${MS_GNW_META_URL:-$MS_GNW_URL/gw_mister_files.xml}"
MS_MAIN_URL="${MS_MAIN_URL:-https://raw.githubusercontent.com/funkycochise/Main_MiSTer/master/releases/MiSTer}"
MS_REBOOT_CMD="${MS_REBOOT_CMD:-reboot}"

# section key default label  (same keys and defaults as Insert-Coin's setup.py)
MS_IC_KEYS='update insertcoin_menu 1 Crea/aggiorna il menu Insert-Coin (MRA arcade)
update additional_res 0 Risorse aggiuntive (core arcade rbf e MRA extra)
update console_core 0 Aggiorna core console e home computer (rbf)
update mame_rom 0 Scarica ROM MAME (nella cartella scelta: SD o USB)
update neo_rom 0 Scarica ROM Neo Geo (SD o USB)
update gnw_rom 0 Scarica Game & Watch (SD o USB)
update main_mister 0 Aggiorna il Main MiSTer beta (poi riavvio)
update dualsdram 0 Core Single/Dual SDRAM
console psx 1 PlayStation
console s32x 1 Sega 32X
console saturn 1 Sega Saturn
console sgb 1 Super Game Boy
console neogeo 1 Neo Geo
console n64 1 Nintendo 64
console jaguar 1 Atari Jaguar
console cdi 1 Philips CD-i
console pce 1 PC Engine / TurboGrafx
console nes 1 NES
console snes 1 SNES
console megadrive 1 Mega Drive / Genesis
console virtualboy 1 Virtual Boy
console pana3do 1 Panasonic 3DO
clean console_mgl 0 Elimina i vecchi file .mgl delle console
clean obsolete_core 0 Elimina i core obsoleti
clean remove_other 0 Elimina altri file inutili (vecchie versioni)
folder essential 1 Cartella Essential
folder rootfolder 1 Menu Insert-Coin nella radice (non in _Arcade)
folder show_system 1 Cartelle per sistema
folder show_genre 1 Cartelle per genere
folder manufacturer_subfolder 0 Sottocartelle per produttore
folder action 1 Genere: Action
folder beat 1 Genere: Beat em up
folder horizontal 1 Genere: Orizzontali
folder newest 1 Cartella Novita
folder puzzle 1 Genere: Puzzle
folder sport 1 Genere: Sport
folder stg_h 1 Genere: Sparatutto orizzontali
folder stg_v 1 Genere: Sparatutto verticali
folder vertical 1 Genere: Verticali
folder vsf 1 Genere: Picchiaduro
folder rng_h 1 Genere: Run and gun orizzontali
folder rng_v 1 Genere: Run and gun verticali'

ms_ic_keys() {  # [section] -> "section key default label" lines
   if [ -n "${1:-}" ]; then awk -v s="$1" '$1 == s' <<< "$MS_IC_KEYS"; else echo "$MS_IC_KEYS"; fi
}

ms_ic_default() {  # key
   awk -v k="$1" '$2 == k { print $3; exit }' <<< "$MS_IC_KEYS"
}

ms_ic_get() {  # key -> value from setup.ini, default when missing or not valid
   local v d
   d=$(ms_ic_default "$1")
   v=$(ms_ini_get "$MS_IC_INI" "$1")
   if [ "$1" = dualsdram ]; then
      case "$v" in 0|1|2) echo "$v" ;; *) echo "$d" ;; esac
   else
      case "$v" in 0|1) echo "$v" ;; *) echo "$d" ;; esac
   fi
}

# Writes key=value pairs into setup.ini like setup.py does (sections kept,
# missing sections/keys added with the defaults, "key=value" without spaces),
# atomically, with a read back check. Only known keys with valid values.
ms_ic_set() {  # key=value ...
   local py kv k v
   for kv in "$@"; do
      k="${kv%%=*}"; v="${kv#*=}"
      [ -n "$(ms_ic_default "$k")" ] || { MS_LAST_MSG="$(ms_t "opzione sconosciuta: {1}" "$k")"; return 1; }
      case "$k:$v" in dualsdram:[012]|*:[01]) ;; *) MS_LAST_MSG="$(ms_t "valore non valido: {1}" "$kv")"; return 1 ;; esac
   done
   py=$(ms_python); [ -n "$py" ] || { MS_LAST_MSG="$(ms_t "python non disponibile")"; return 1; }
   [ -d "${MS_IC_INI%/*}" ] || { MS_LAST_MSG="$(ms_t "cartella Insert-Coin non trovata ({1})" "${MS_IC_INI%/*}")"; return 1; }
   if ! printf '%s\n' "$MS_IC_KEYS" | "$py" -c '
import configparser, os, sys
ini, pairs = sys.argv[1], sys.argv[2:]
defaults = []
for line in sys.stdin:
    f = line.split()
    if len(f) >= 3:
        defaults.append((f[0], f[1], f[2]))
p = configparser.RawConfigParser()
p.optionxform = str
if os.path.exists(ini):
    p.read(ini, encoding="utf-8")
for sec, key, val in defaults:
    if not p.has_section(sec):
        p.add_section(sec)
    if not p.has_option(sec, key):
        p.set(sec, key, val)
where = {key: sec for sec, key, _ in defaults}
for kv in pairs:
    k, v = kv.split("=", 1)
    p.set(where[k], k, v)
tmp = ini + ".ms_tmp"
with open(tmp, "w", encoding="utf-8") as f:
    for sec in p.sections():
        f.write("[%s]\n" % sec)
        for k, v in p.items(sec):
            f.write("%s=%s\n" % (k.strip(), str(v).strip()))
        f.write("\n")
    f.flush()
    os.fsync(f.fileno())
chk = configparser.RawConfigParser()
chk.optionxform = str
chk.read(tmp, encoding="utf-8")
for kv in pairs:
    k, v = kv.split("=", 1)
    if chk.get(where[k], k) != v:
        sys.exit("read back")
os.replace(tmp, ini)
' "$MS_IC_INI" "$@" 2>>"$MS_LOG"; then
      rm -f -- "$MS_IC_INI.ms_tmp"
      MS_LAST_MSG="$(ms_t "scrittura di setup.ini non riuscita")"
      return 1
   fi
   sync
   ms_log "setup.ini: $*"
   return 0
}

ms_ic_reset() {  # every option back to Insert-Coin's default
   local s k d pairs=()
   while read -r s k d _; do pairs+=("$k=$d"); done <<< "$MS_IC_KEYS"
   ms_ic_set "${pairs[@]}"
}

# A run interrupted (power off...) leaves setup.ini with the ROM options off:
# the original copy is put back at the next start.
ms_ic_recover() {
   [ -f "$MS_IC_INI.ms_orig" ] || return 0
   mv -f -- "$MS_IC_INI.ms_orig" "$MS_IC_INI" && sync && ms_log "setup.ini restored after an interrupted update"
   return 0
}

# ----- Neo Geo / Game & Watch: lists, folders, downloads ---------------------
ms_pack_info() {  # kind -> sets PK_DIR PK_TITLE PK_URL PK_META PK_LIST PK_FN PK_OP PK_ZIP
   case "$1" in
      neo) PK_DIR=NEOGEO; PK_TITLE="Neo Geo"; PK_URL="$MS_NEO_URL"; PK_META="$MS_NEO_META_URL"
           PK_LIST=neogeo.sh; PK_FN=neo; PK_OP=NEOGEO; PK_ZIP=1 ;;
      gnw) PK_DIR="Game And Watch"; PK_TITLE="Game & Watch"; PK_URL="$MS_GNW_URL"; PK_META="$MS_GNW_META_URL"
           PK_LIST=gw.sh; PK_FN=dl; PK_OP=GNW; PK_ZIP=0 ;;
      *) return 1 ;;
   esac
}

ms_pack_list() {  # kind -> file names from Insert-Coin's neogeo.sh / gw.sh
   local src
   ms_pack_info "$1" || return 1
   src="$MS_IC_DIR/update/$PK_LIST"
   if [ ! -f "$src" ]; then
      mkdir -p "$MS_WORK" 2>/dev/null
      src="$MS_WORK/$PK_LIST"
      if ms_fetch "$MS_LIST_URL/$PK_LIST" "$src.new"; then mv -f -- "$src.new" "$src"
      else rm -f -- "$src.new"; [ -f "$src" ] || return 1; fi
   fi
   sed -n "s/^[[:space:]]*${PK_FN}[[:space:]][[:space:]]*\"\\([^\"/]*\\)\".*/\\1/p" "$src" | tr -d '\r' |
      awk 'NF && substr($0, 1, 1) != "." && !seen[$0]++'
}

ms_pack_candidates() {  # folder name -> MiSTer search order (same rule as games/mame)
   local x n="$1"
   for (( x = 0; x <= MS_USB_MAX; x++ )); do
      echo "$MS_MEDIA/usb$x/$n"
      echo "$MS_MEDIA/usb$x/games/$n"
   done
   echo "$MS_MEDIA/network/$n"; echo "$MS_MEDIA/network/games/$n"
   echo "$MS_BASE/cifs/$n"; echo "$MS_BASE/cifs/games/$n"
   echo "$MS_BASE/$n"; echo "$MS_BASE/games/$n"
}

ms_pack_effective() {  # folder name -> folder MiSTer uses now (nothing if none)
   local d
   while IFS= read -r d; do
      [ -d "$d" ] && { echo "$d"; return 0; }
   done < <(ms_pack_candidates "$1")
   return 1
}

ms_pack_rank() {  # folder name, path -> position in the search order (99 = never used)
   local d i=0
   while IFS= read -r d; do
      i=$(( i + 1 ))
      [ "$d" = "$2" ] && { echo "$i"; return 0; }
   done < <(ms_pack_candidates "$1")
   echo 99
}

ms_pack_target() {  # -> device for Neo Geo / Game & Watch (setting, else the MAME one)
   if [ -n "${MS_CFG_PACK_TARGET:-}" ] && ms_valid_target "$MS_CFG_PACK_TARGET"; then
      echo "$MS_CFG_PACK_TARGET"
   else
      echo "$MS_CFG_TARGET"
   fi
}

ms_pack_dest() {  # kind [target] -> folder to fill on that device
   local t="${2:-$(ms_pack_target)}"
   ms_pack_info "$1" || return 1
   if [ -d "$t/$PK_DIR" ]; then echo "$t/$PK_DIR"; else echo "$t/games/$PK_DIR"; fi
}

# 0 = ok to use dest ; sets MS_PACK_FROM when the files of the folder used now
# must be copied first (the new folder takes priority in MiSTer)
ms_pack_plan() {  # kind dest
   local eff rd re
   MS_PACK_FROM=""; MS_LAST_MSG=""
   ms_pack_info "$1" || return 1
   eff=$(ms_pack_effective "$PK_DIR") || return 0
   ms_same_dir "$eff" "$2" && return 0
   rd=$(ms_pack_rank "$PK_DIR" "$2"); re=$(ms_pack_rank "$PK_DIR" "$eff")
   if [ "$rd" -lt "$re" ]; then
      [ -n "$(find "$eff" -mindepth 1 -maxdepth 1 ! -name "$MS_TMP_NAME" -print -quit 2>/dev/null)" ] && MS_PACK_FROM="$eff"
      return 0
   fi
   MS_LAST_MSG="$(ms_t "MiSTer usa gia' {1}, che ha la precedenza su {2}: i file scaricati in {2} non verrebbero visti. Scegli il dispositivo di {1}." "$eff" "$2")"
   return 1
}

ms_pack_copy() {  # src dst : copy every file not yet in dst (verified) ; never deletes
   local py
   py=$(ms_python); [ -n "$py" ] || { ms_t "python non disponibile"; return 1; }
   "$py" -c "$MS_PY_TR"'
import hashlib, os, sys
src, dst, tmpn = sys.argv[1], sys.argv[2], sys.argv[3]
def md5(p):
    h = hashlib.md5()
    with open(p, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()
files = []
for root, dirs, names in os.walk(src):
    dirs[:] = [d for d in dirs if d != tmpn]
    for n in names:
        files.append(os.path.relpath(os.path.join(root, n), src))
ok = skip = err = 0
for i, rel in enumerate(sorted(files), 1):
    s, d = os.path.join(src, rel), os.path.join(dst, rel)
    print("@P %d " % (i * 100 // max(len(files), 1)) + _t("Copia %d di %d: %s") % (i, len(files), rel), flush=True)
    if os.path.exists(d):
        skip += 1
        continue
    t = d + ".ms_copy"
    try:
        os.makedirs(os.path.dirname(d), exist_ok=True)
        with open(s, "rb") as fi, open(t, "wb") as fo:
            for b in iter(lambda: fi.read(1 << 20), b""):
                fo.write(b)
            fo.flush()
            os.fsync(fo.fileno())
        if md5(s) != md5(t):
            raise OSError(_t("copia diversa dall originale"))
        os.replace(t, d)
        ok += 1
    except OSError as e:
        err += 1
        try:
            os.unlink(t)
        except OSError:
            pass
        print(_t("ERRORE copia %s: %s") % (rel, e), flush=True)
print("@C %d %d %d" % (ok, skip, err), flush=True)
sys.exit(1 if err else 0)
' "$1" "$2" "$MS_TMP_NAME" 2>>"$MS_LOG"
}

ms_neo_romsets() {  # dest : romsets.xml of Insert-Coin (old one kept as romsets.bak)
   local d="$1" t="$1/$MS_TMP_NAME/romsets.xml.part"
   mkdir -p "$d/$MS_TMP_NAME" || return 1
   if ! ms_fetch "$MS_NEO_XML_URL" "$t" || ! grep -q "<romsets" "$t" || ! grep -q "</romsets>" "$t"; then
      rm -f -- "$t"; rmdir "$d/$MS_TMP_NAME" 2>/dev/null
      ms_t "romsets.xml: download non riuscito (file attuale tenuto)"
      return 1
   fi
   if [ -f "$d/romsets.xml" ] && cmp -s "$t" "$d/romsets.xml"; then
      rm -f -- "$t"; rmdir "$d/$MS_TMP_NAME" 2>/dev/null
      ms_t "romsets.xml: gia' aggiornato"; return 0
   fi
   [ -f "$d/romsets.xml" ] && [ ! -f "$d/romsets.bak" ] && cp -p -- "$d/romsets.xml" "$d/romsets.bak"
   mv -f -- "$t" "$d/romsets.xml" && sync
   rmdir "$d/$MS_TMP_NAME" 2>/dev/null
   ms_t "romsets.xml: aggiornato ({1}/romsets.xml)" "$d"
   ms_hist "$PK_OP" OK "$d/romsets.xml" "$(ms_t "aggiornato")"
}

# Gauge job: Neo Geo or Game & Watch files into the folder MiSTer uses.
# MS_PACK_COPY_OK=1 allows copying the files of the folder used until now.
ms_pack_job() { ( ms_pack_job_run "$@" ); }   # subshell: archive.org settings changed only there
ms_pack_job_run() {  # kind
   local kind="$1" target dest names=() name i=0 n ok=0 skip=0 fail=0 moved=0 need=0 free rc mame line failed=() cst=()
   ms_pack_info "$kind" || exit 1
   MS_OP="$PK_OP"
   target=$(ms_pack_target)
   if ! ms_target_available "$target"; then
      ms_t "ERRORE: {1} ({2}) non e' montato." "$(ms_device_name "$target")" "$target"; ms_hist "$PK_OP" ERRORE "" "$(ms_t "{1} non montato" "$target")"; exit 1
   fi
   dest=$(ms_pack_dest "$kind" "$target")
   if ! ms_pack_plan "$kind" "$dest"; then ms_t "ERRORE: {1}" "$MS_LAST_MSG"; ms_hist "$PK_OP" ERRORE "$dest" "$MS_LAST_MSG"; exit 1; fi
   if [ -n "$MS_PACK_FROM" ] && [ "${MS_PACK_COPY_OK:-0}" != 1 ]; then
      ms_t "ERRORE: {1} contiene file: vanno prima copiati in {2} (non confermato)." "$MS_PACK_FROM" "$dest"; exit 1
   fi
   mkdir -p "$dest" || { ms_t "ERRORE: impossibile creare {1}" "$dest"; exit 1; }
   if ! ms_write_test "$dest"; then ms_t "ERRORE: test di scrittura/lettura fallito su {1}" "$dest"; exit 1; fi
   if [ -n "$MS_PACK_FROM" ]; then
      ms_t "Copia dei file di {1} in {2} (MiSTer usera' la nuova cartella)..." "$MS_PACK_FROM" "$dest"
      while IFS= read -r line; do
         case "$line" in
            "@P "*) line="${line#@P }"; ms_progress $(( ${line%% *} / 4 )) "${line#* }" ;;
            "@C "*) read -r -a cst <<< "${line#@C }"; ms_t "Copiati {1}, gia' presenti {2}, errori {3}" "${cst[0]}" "${cst[1]}" "${cst[2]}" ;;
            *) echo "$line" ;;
         esac
      done < <(ms_pack_copy "$MS_PACK_FROM" "$dest")
      if [ "${cst[2]:-1}" != 0 ]; then
         ms_t "ERRORE: copia non completa: download annullato, nulla cancellato."
         ms_hist "$PK_OP" ERRORE "$dest" "$(ms_t "copia da {1} non completa" "$MS_PACK_FROM")"; exit 1
      fi
      ms_hist "$PK_OP" COPIA "$dest" "$(ms_t "da {1}: {2} copiati (originali non cancellati)" "$MS_PACK_FROM" "${cst[0]}")"
   fi
   ms_restore_backups "$dest"
   mapfile -t names < <(ms_pack_list "$kind")
   n=${#names[@]}
   [ "$n" -gt 0 ] || { ms_t "ERRORE: elenco {1} non disponibile ({2})" "$PK_TITLE" "$PK_LIST"; exit 1; }
   # archive.org item of this pack
   MS_ARCHIVE_URL="$PK_URL"; MS_META_URL="$PK_META"; MS_ARCHIVE_ITEM="${PK_URL##*/}"
   [ "$PK_ZIP" = 1 ] || MS_CFG_VERIFY_ZIP=0
   if ms_meta_load; then ms_t "Metadati archive.org caricati: controllo dimensione + MD5 attivo."
   else ms_t "Metadati archive.org non disponibili: solo controllo zip e rilettura."; fi
   mame=$(ms_effective_mame_dir 2>/dev/null)
   for name in "${names[@]}"; do
      [ -s "$dest/$name" ] || need=$(( need + ${MS_META_SIZE[$name]:-0} ))
   done
   free=$(ms_free_bytes "$dest")
   if [ -n "$free" ] && [ "$need" -gt "$free" ]; then
      ms_t "ERRORE: spazio insufficiente su {1}: servono {2}, liberi {3}." "$dest" "$(ms_human "$need")" "$(ms_human "$free")"; exit 1
   fi
   ms_t "{1} in {2} ({3} file nell'elenco Insert-Coin)" "$PK_TITLE" "$dest" "$n"
   for name in "${names[@]}"; do
      i=$(( i + 1 ))
      if [ -s "$dest/$name" ]; then skip=$(( skip + 1 )); continue; fi
      ms_progress $(( 25 + i * 74 / n )) "{1} {2} di {3}: {4}\nscaricati {5} - presenti {6} - errori {7}" "$PK_TITLE" "$i" "$n" "$name" "$ok" "$skip" "$fail"
      # Neo Geo ROMs downloaded in the mame folder by old versions: copied, verified
      if [ "$kind" = neo ] && [ -n "$mame" ] && [ -s "$mame/$name" ] && ms_zip_ok "$mame/$name"; then
         if cp -- "$mame/$name" "$dest/$name.ms_copy" && sync && cmp -s "$mame/$name" "$dest/$name.ms_copy" &&
            mv -f -- "$dest/$name.ms_copy" "$dest/$name"; then
            moved=$(( moved + 1 )); ms_t "{1}: copiato da {2}" "$name" "$mame"
            ms_romdb_put "$dest/$name" ok "$(ms_t "copiato da {1}" "$mame")" "$PK_OP"
            continue
         fi
         rm -f -- "$dest/$name.ms_copy"
      fi
      ms_download_rom "$name" "$dest"; rc=$?
      case $rc in
         0) ok=$(( ok + 1 )); echo "$name: OK" ;;
         2) skip=$(( skip + 1 )) ;;
         *) fail=$(( fail + 1 )); failed+=("$name"); ms_t "{1}: ERRORE: {2}" "$name" "$MS_LAST_MSG" ;;
      esac
   done
   [ "$kind" = neo ] && ms_neo_romsets "$dest"
   ms_progress 100 "Fatto"; ms_progress_end
   ms_t "Fine {1}: {2} scaricati e verificati, {3} copiati dalla cartella mame, {4} gia' presenti, {5} errori." "$PK_TITLE" "$ok" "$moved" "$skip" "$fail"
   [ "$fail" -gt 0 ] && ms_t "Non scaricati: {1}" "${failed[*]}"
   ms_hist_run "$PK_OP" "$(ms_t "{1}: {2} scaricati, {3} copiati, {4} presenti, {5} errori" "$dest" "$ok" "$moved" "$skip" "$fail")"
   [ "$fail" -eq 0 ]
}

# ----- Main MiSTer beta ------------------------------------------------------
ms_ic_update_main() {  # downloads, checks (ARM ELF) and installs; old one kept as MiSTer.bak
   local dst="$MS_BASE/MiSTer" tmp="$MS_BASE/MiSTer.ms_new" hdr size
   rm -f -- "$tmp"
   if ! ms_fetch "$MS_MAIN_URL" "$tmp"; then rm -f -- "$tmp"; ms_t "Main MiSTer: download non riuscito (nulla cambiato)"; return 1; fi
   size=$(ms_size "$tmp")
   hdr=$(od -A n -t x1 -N 20 "$tmp" 2>/dev/null | tr -d ' \n')
   # 7f454c46 = ELF, 01 = 32 bit, e_machine (offset 18) 28 00 = ARM
   if [ "${hdr:0:10}" != 7f454c4601 ] || [ "${hdr:36:4}" != 2800 ] || [ "${size:-0}" -lt 500000 ]; then
      rm -f -- "$tmp"; ms_t "Main MiSTer: file scaricato non valido (nulla cambiato)"
      ms_hist MAIN ERRORE "$dst" "$(ms_t "file non valido")"; return 1
   fi
   chmod +x "$tmp"; sync
   if [ -f "$dst" ] && cmp -s "$tmp" "$dst"; then rm -f -- "$tmp"; ms_t "Main MiSTer: gia' aggiornato"; return 0; fi
   [ -f "$dst" ] && cp -p -- "$dst" "$dst.bak"
   if ! mv -f -- "$tmp" "$dst"; then rm -f -- "$tmp"; ms_t "Main MiSTer: installazione non riuscita"; return 1; fi
   sync
   ms_t "Main MiSTer aggiornato (il precedente e' in {1}.bak). Serve un riavvio." "$dst"
   ms_hist MAIN OK "$dst" "$(ms_t "aggiornato, precedente in MiSTer.bak")"
   : > "$MS_WORK/reboot_needed"
   return 0
}


# ----- Insert-Coin files: install / update from the official list ------------
# Same list update_all uses (downloader.ini entry [funkycochise/Insert-Coin]):
# every file is checked by size + MD5 before it replaces the old one. Only the
# Insert-Coin scripts are written; setup.ini / names.ini are never overwritten.
MS_ICDB_URL="${MS_ICDB_URL:-https://raw.githubusercontent.com/funkycochise/Insert-Coin/db/db.json.zip}"
MS_ICDB_PREFIX="${MS_ICDB_PREFIX:-https://raw.githubusercontent.com/funkycochise/Insert-Coin/}"

# shellcheck disable=SC2016
MS_ICDB_PY='import hashlib, json, os, re, sys, zipfile
from urllib.parse import quote
zpath, base, prefix = sys.argv[1], sys.argv[2], sys.argv[3]
def die(msg):
    sys.stderr.write(msg + "\n"); sys.exit(2)
try:
    z = zipfile.ZipFile(zpath)
    info = z.getinfo("db.json")
    if info.file_size > 20 * 1024 * 1024:
        die(_t("elenco troppo grande"))
    d = json.loads(z.read("db.json").decode("utf-8"))
except SystemExit:
    raise
except Exception as e:
    die(_t("elenco illeggibile: %s") % e.__class__.__name__)
if not isinstance(d, dict) or d.get("db_id") != "funkycochise/Insert-Coin":
    die(_t("elenco non di Insert-Coin"))
bu = d.get("base_files_url")
url_ok = re.compile(r"[A-Za-z0-9._~/:%-]+$")
if not isinstance(bu, str) or not bu.startswith(prefix) or not bu.endswith("/") or not url_ok.match(bu):
    die(_t("indirizzo dei file non ammesso"))
files = d.get("files")
if not isinstance(files, dict) or not 1 <= len(files) <= 3000:
    die(_t("elenco file non valido"))
allowed_dirs = ("Scripts/#insertcoin/", "Scripts/#insertcoin_maint/")
allowed_files = ("Scripts/update_all_insertcoin.sh", "Scripts/update_all_insertcoin_legacy.sh", "names.py")
name_ok = re.compile(r"[A-Za-z0-9 #_.,()&+!@=~-]+$")
rbase = os.path.realpath(base)
out = []
for rel in sorted(files):
    v = files[rel]
    parts = rel.split("/") if isinstance(rel, str) else [""]
    if (not isinstance(v, dict) or rel.startswith("/") or "\\" in rel
            or any(p in ("", ".", "..") or not name_ok.match(p) for p in parts)
            or not (rel.startswith(allowed_dirs) or rel in allowed_files)):
        die(_t("percorso non ammesso: %r") % (rel,))
    md5, size = v.get("hash"), v.get("size")
    if not isinstance(md5, str) or not re.match(r"[0-9a-f]{32}$", md5):
        die(_t("MD5 non valido: %s") % rel)
    if not isinstance(size, int) or isinstance(size, bool) or not 0 <= size <= 50 * 1024 * 1024:
        die(_t("dimensione non valida: %s") % rel)
    url = v.get("url", bu + quote(rel, safe="/"))
    if not isinstance(url, str) or not url.startswith(prefix) or not url_ok.match(url):
        die(_t("indirizzo non ammesso: %s") % rel)
    dst = os.path.join(base, rel)
    if not os.path.realpath(dst).startswith(rbase + os.sep):
        die(_t("percorso fuori dalla scheda: %s") % rel)
    if os.path.isdir(dst):
        die(_t("al posto del file c'\''e'\'' una cartella: %s") % rel)
    if not os.path.exists(dst):
        st = "NEW"
    else:
        h = hashlib.md5()
        with open(dst, "rb") as f:
            for b in iter(lambda: f.read(1 << 20), b""):
                h.update(b)
        st = "SAME" if (h.hexdigest() == md5 and os.path.getsize(dst) == size) else "CHANGED"
    out.append("%s\t%s\t%s\t%s\t%d" % (st, url, rel, md5, size))
ts = d.get("timestamp")
print("TS\t%s\t%d" % (ts if isinstance(ts, int) else 0, len(out)))
print("\n".join(out))'

ms_ic_say() {  # message line: the "[ nn%]" status line of the terminal is cleared first
   if [ "${MS_GAUGE:-0}" != 1 ] && [ -t 2 ]; then printf '\r%-78s\r' '' >&2; fi
   echo "$*"
}

ms_ic_installed() { [ -f "$MS_IC_DIR/run.sh" ] && [ -f "$MS_IC_DIR/setup.py" ] && [ -f "$MS_IC_DIR/folders/setup.sh" ]; }

ms_ic_prepare() {  # setup.ini and names.ini: created when missing, missing keys added, values kept
   local py
   [ -d "$MS_IC_DIR" ] || return 1
   ms_ic_set || return 1
   py=$(ms_python); [ -n "$py" ] || return 1
   [ -f "$MS_IC_DIR/names.py" ] || return 0
   ( cd "$MS_IC_DIR" && "$py" -c 'import sys; sys.path.insert(0, "."); import names; names.ensure_names()' ) >/dev/null 2>>"$MS_LOG" ||
      { MS_LAST_MSG="$(ms_t "names.ini non creato")"; return 1; }
   sync
   return 0
}

ms_ic_install() {  # official Insert-Coin files: only new or changed ones ; 0 = everything up to date
   local py w="$MS_WORK/icinst" st url rel md5 size dst tmp ts total todo=0 i=0 new=0 upd=0 nsame=0 fail=0 bk
   mkdir -p "$w" || return 1
   py=$(ms_python); [ -n "$py" ] || { ms_t "Python non trovato: impossibile leggere l'elenco di Insert-Coin."; return 1; }
   rm -f -- "$w/db.json.zip" "$w/plan.tsv" "$w/plan.err"
   ms_progress 2 "Scarico l'elenco ufficiale dei file di Insert-Coin..."
   if ! ms_fetch "$MS_ICDB_URL" "$w/db.json.zip"; then
      ms_ic_say "$(ms_t "Elenco di Insert-Coin non scaricato (connessione internet?). Nulla e' stato cambiato.")"
      ms_hist ICINSTALL ERRORE "$MS_ICDB_URL" "$(ms_t "elenco non scaricato")"; return 1
   fi
   if ! "$py" -c "$MS_PY_TR$MS_ICDB_PY" "$w/db.json.zip" "$MS_BASE" "$MS_ICDB_PREFIX" > "$w/plan.tsv" 2> "$w/plan.err"; then
      ms_ic_say "$(ms_t "Elenco di Insert-Coin rifiutato: {1}. Nulla e' stato cambiato." "$(head -c 200 "$w/plan.err")")"
      ms_hist ICINSTALL ERRORE "$MS_ICDB_URL" "$(ms_t "elenco rifiutato")"; return 1
   fi
   IFS=$'\t' read -r _ ts total < "$w/plan.tsv"
   todo=$(awk -F '\t' 'NR > 1 && $1 != "SAME"' "$w/plan.tsv" | wc -l | tr -d ' ')
   bk="$w/backup_$(date +%Y%m%d_%H%M%S)"
   while IFS=$'\t' read -r st url rel md5 size; do
      [ -n "$rel" ] || continue
      if [ "$st" = SAME ]; then nsame=$(( nsame + 1 )); continue; fi
      i=$(( i + 1 ))
      ms_progress $(( 5 + i * 90 / (todo > 0 ? todo : 1) )) "Insert-Coin: file {1} di {2}\n{3}" "$i" "$todo" "$rel"
      dst="$MS_BASE/$rel"; tmp="$dst.ms_new"
      mkdir -p -- "${dst%/*}" || { fail=$(( fail + 1 )); ms_ic_say "$(ms_t "ERRORE cartella: {1}" "$rel")"; continue; }
      if [ "$size" = 0 ]; then
         : > "$tmp"
      elif ! ms_fetch "$url" "$tmp"; then
         rm -f -- "$tmp"; fail=$(( fail + 1 )); ms_ic_say "$(ms_t "ERRORE download: {1}" "$rel")"; ms_hist ICINSTALL ERRORE "$dst" "download"; continue
      fi
      if [ "$(ms_size "$tmp")" != "$size" ] || [ "$(ms_md5 "$tmp")" != "$md5" ]; then
         rm -f -- "$tmp"; fail=$(( fail + 1 )); ms_ic_say "$(ms_t "ERRORE controllo MD5: {1} (file scartato)" "$rel")"; ms_hist ICINSTALL ERRORE "$dst" "$(ms_t "MD5 diverso")"; continue
      fi
      if [ "$st" = CHANGED ] && [ -f "$dst" ]; then
         mkdir -p -- "$bk/${rel%/*}" 2>/dev/null; [ "${rel%/*}" = "$rel" ] && mkdir -p -- "$bk"
         cp -p -- "$dst" "$bk/$rel" 2>/dev/null
      fi
      if mv -f -- "$tmp" "$dst"; then
         if [ "$st" = NEW ]; then new=$(( new + 1 )); ms_ic_say "$(ms_t "NUOVO: {1}" "$rel")"; else upd=$(( upd + 1 )); ms_ic_say "$(ms_t "AGGIORNATO: {1}" "$rel")"; fi
      else
         rm -f -- "$tmp"; fail=$(( fail + 1 )); ms_ic_say "$(ms_t "ERRORE scrittura: {1}" "$rel")"
      fi
   done < <(tail -n +2 "$w/plan.tsv")
   sync
   ms_progress 97 "Insert-Coin: impostazioni (setup.ini, names.ini)..."
   if ms_ic_installed && ! ms_ic_prepare; then ms_ic_say "$(ms_t "Attenzione: setup.ini / names.ini non preparati ({1})." "$MS_LAST_MSG")"; fail=$(( fail + 1 )); fi
   [ "$fail" -eq 0 ] && printf 'timestamp=%s\nfiles=%s\n' "$ts" "$total" > "$MS_WORK/insertcoin_installed.txt"
   ms_progress 100 "Insert-Coin: fatto"; ms_progress_end
   ms_t "File di Insert-Coin: elenco ufficiale di {1} file." "$total"
   ms_t "Risultato: {1} nuovi, {2} aggiornati, {3} gia' a posto, {4} errori." "$new" "$upd" "$nsame" "$fail"
   [ -d "$bk" ] && ms_t "Le versioni precedenti dei file aggiornati sono in {1}" "$bk"
   ms_hist_run ICINSTALL "$(ms_t "{1} nuovi, {2} aggiornati, {3} uguali, {4} errori" "$new" "$upd" "$nsame" "$fail")"
   [ "$fail" -eq 0 ] && ms_ic_installed
}

ms_ic_install_ui() {  # menu: install / update the Insert-Coin files, then show what was done
   local rc
   ms_run_gauge "$(ms_t "Installa / aggiorna Insert-Coin")" ms_ic_install; rc=$?
   ms_show_output "$(ms_t "File di Insert-Coin: esito")"
   return "$rc"
}

# ----- full update -----------------------------------------------------------
ms_ic_run_upstream() {  # runs Insert-Coin's run.sh with the ROM options off ; output to the terminal + log
   local rc
   [ -x "$MS_IC_DIR/run.sh" ] || [ -f "$MS_IC_DIR/run.sh" ] || { ms_t "run.sh di Insert-Coin non trovato in {1}" "$MS_IC_DIR"; return 1; }
   ms_ic_recover
   ms_ic_prepare || { ms_t "ERRORE: {1}" "${MS_LAST_MSG:-$(ms_t "setup.ini non pronto")}"; return 1; }
   cp -p -- "$MS_IC_INI" "$MS_IC_INI.ms_orig" || return 1
   sync
   trap 'ms_ic_recover' INT TERM HUP
   if ! ms_ic_set mame_rom=0 gnw_rom=0 main_mister=0; then
      ms_ic_recover; trap - INT TERM HUP; ms_t "ERRORE: {1}" "$MS_LAST_MSG"; return 1
   fi
   ( cd "$MS_IC_DIR" && bash ./run.sh ) 2>&1 | tee "$MS_WORK/insertcoin_run.log"
   rc=${PIPESTATUS[0]}
   ms_ic_recover
   trap - INT TERM HUP
   ms_hist INSERTCOIN "$([ "$rc" = 0 ] && echo OK || echo ERRORE)" "$MS_IC_DIR/run.sh" "$(ms_t "uscita {1}" "$rc")"
   return "$rc"
}

ms_ic_update() {  # non interactive: run.sh + our downloads ; MS_WORK/reboot_needed when needed
   local r=0 mame neo gnw main
   mkdir -p "$MS_WORK"; rm -f -- "$MS_WORK/reboot_needed"
   ms_ic_recover
   mame=$(ms_ic_get mame_rom); neo=$(ms_ic_get neo_rom); gnw=$(ms_ic_get gnw_rom); main=$(ms_ic_get main_mister)
   ms_t "=== File di Insert-Coin (elenco ufficiale) ==="
   if ! ms_ic_install; then
      ms_ic_installed || { ms_t "Insert-Coin non installato: aggiornamento annullato."; return 1; }
      r=1; ms_t "Proseguo con i file di Insert-Coin gia' installati."
   fi
   echo; ms_t "=== Aggiornamento Insert-Coin (run.sh) ==="
   ms_ic_run_upstream || { r=1; ms_t "run.sh di Insert-Coin terminato con errori."; }
   if [ "$mame" = 1 ]; then echo; ms_t "=== ROM MAME ==="; ms_download_all || r=1; fi
   if [ "$neo" = 1 ]; then echo; ms_t "=== ROM Neo Geo ==="; ms_pack_job neo || r=1; fi
   if [ "$gnw" = 1 ]; then echo; echo "=== Game & Watch ==="; ms_pack_job gnw || r=1; fi
   if [ "$main" = 1 ]; then echo; echo "=== Main MiSTer beta ==="; ms_ic_update_main || r=1; fi
   ms_hist_run INSERTCOIN "$(ms_t "aggiornamento completo: {1}" "$([ $r = 0 ] && ms_t "senza errori" || ms_t "con errori")")"
   return $r
}

# =============================================================================
#  CRT settings (VGA output of the menu: scripts / console)
#  Main_MiSTer: fb_terminal=2 with no vga_scaler and no direct_video gives a
#  console of 640x240 (menu_pal=1: 288; forced_scandoubler=1: x2) with an
#  8 (or 16) pixel font: big, progressive text on a CRT. The settings are
#  written in a marked [Menu] block at the end of MiSTer.ini (menu core only:
#  cores and games are not touched).
# =============================================================================
MS_MISTER_INI="${MS_MISTER_INI:-$MS_BASE/MiSTer.ini}"
MS_CMD_FIFO="${MS_CMD_FIFO:-/dev/MiSTer_cmd}"
MS_FB_MODE="${MS_FB_MODE:-/sys/module/MiSTer_fb/parameters/mode}"
MS_FONT_DIR="${MS_FONT_DIR:-/usr/share/consolefonts}"
MS_SETFONT="${MS_SETFONT:-setfont}"
MS_MENU_RBF="${MS_MENU_RBF:-$MS_BASE/menu.rbf}"
MS_CRT_WAIT="${MS_CRT_WAIT:-60}"     # seconds to reopen the script after a menu restart
MS_CRT_TEST="${MS_CRT_TEST:-10}"     # seconds to confirm a setting
MS_CRT_B1="; >>> insertcoin_mame_storage: impostazioni CRT (modificare dal menu dello script)"
MS_CRT_B2="; <<< insertcoin_mame_storage: fine impostazioni CRT"

# id fb_terminal menu_pal forced_scandoubler width height label
MS_CRT_PRESETS='15n 2 0 0 640 240 15 kHz NTSC 60 Hz - 640x240p, testo 80x30 (consigliata)
15p 2 1 0 640 288 15 kHz PAL 50 Hz - 640x288p (non piu offerta: rompe la grafica)
31n 2 0 1 640 480 31 kHz VGA 60 Hz - 640x480p, testo 80x30
31p 2 1 1 640 576 31 kHz VGA 50 Hz - 640x576p (non piu offerta: rompe la grafica)'

ms_crt_preset() {  # id -> sets CR_FBT CR_PAL CR_SD CR_W CR_H CR_LABEL
   local line
   line=$(awk -v i="$1" '$1 == i' <<< "$MS_CRT_PRESETS")
   [ -n "$line" ] || return 1
   read -r _ CR_FBT CR_PAL CR_SD CR_W CR_H CR_LABEL <<< "$line"
   CR_LABEL=$(ms_t "$CR_LABEL")
}

# Values the menu core gets now: [MiSTer] then [Menu] sections, in file order
ms_crt_current() {  # -> "fb_terminal menu_pal forced_scandoubler vga_scaler direct_video"
   local py
   py=$(ms_python); [ -n "$py" ] || { echo "1 0 0 0 0"; return 0; }
   "$py" -c '
import sys
v = {"fb_terminal": "1", "menu_pal": "0", "forced_scandoubler": "0", "vga_scaler": "0", "direct_video": "0"}
on = False
try:
    data = open(sys.argv[1], "rb").read().decode("latin-1")
except OSError:
    data = ""
for line in data.splitlines():
    s = line.strip()
    if s.startswith("["):
        name = s[1:].split("]", 1)[0].strip().lower()
        on = name in ("mister", "menu")
        continue
    if not on or "=" not in s or s.startswith(";") or s.startswith("#"):
        continue
    k, val = s.split("=", 1)
    k = k.strip().lower()
    val = val.split(";", 1)[0].split("#", 1)[0].strip()
    if k in v and val.isdigit():
        v[k] = val
print(v["fb_terminal"], v["menu_pal"], v["forced_scandoubler"], v["vga_scaler"], v["direct_video"])
' "$MS_MISTER_INI" 2>>"$MS_LOG"
}

ms_crt_active() {  # -> id of the preset in use, "off" when our block is absent
   local fbt pal sd id
   if ! grep -qF -- "$MS_CRT_B1" "$MS_MISTER_INI" 2>/dev/null; then echo off; return 0; fi
   read -r fbt pal sd _ _ <<< "$(ms_crt_current)"
   for id in 15n 15p 31n 31p; do
      ms_crt_preset "$id"
      [ "$fbt $pal $sd" = "$CR_FBT $CR_PAL $CR_SD" ] && { echo "$id"; return 0; }
   done
   echo custom
}

# Writes (or removes, id=off) our block at the end of MiSTer.ini, atomically.
# The very first original is kept as MiSTer.ini.ms_crt_orig.
ms_crt_write() {  # id
   local py
   if [ "$1" != off ]; then ms_crt_preset "$1" || { MS_LAST_MSG="$(ms_t "impostazione sconosciuta")"; return 1; }; fi
   py=$(ms_python); [ -n "$py" ] || { MS_LAST_MSG="$(ms_t "python non disponibile")"; return 1; }
   [ -f "$MS_MISTER_INI" ] && [ ! -f "$MS_MISTER_INI.ms_crt_orig" ] && cp -p -- "$MS_MISTER_INI" "$MS_MISTER_INI.ms_crt_orig"
   if ! "$py" -c '
import os, sys
ini, b1, b2, mode = sys.argv[1:5]
try:
    data = open(ini, "rb").read().decode("latin-1")
except FileNotFoundError:
    data = ""
nl = "\r\n" if "\r\n" in data else "\n"
out, skip = [], False
for line in data.splitlines():
    if line.strip() == b1:
        skip = True
        continue
    if skip:
        if line.strip() == b2:
            skip = False
        continue
    out.append(line)
while out and not out[-1].strip():
    out.pop()
if mode != "off":
    fbt, pal, sd = sys.argv[5:8]
    out += ["", b1, "[Menu]", "fb_terminal=" + fbt, "menu_pal=" + pal, "forced_scandoubler=" + sd, b2]
text = nl.join(out) + (nl if out else "")
tmp = ini + ".ms_tmp"
with open(tmp, "wb") as f:
    f.write(text.encode("latin-1"))
    f.flush()
    os.fsync(f.fileno())
if open(tmp, "rb").read() != text.encode("latin-1"):
    sys.exit("read back")
os.replace(tmp, ini)
' "$MS_MISTER_INI" "$MS_CRT_B1" "$MS_CRT_B2" "$1" "${CR_FBT:-}" "${CR_PAL:-}" "${CR_SD:-}" 2>>"$MS_LOG"; then
      rm -f -- "$MS_MISTER_INI.ms_tmp"; MS_LAST_MSG="$(ms_t "scrittura di MiSTer.ini non riuscita")"; return 1
   fi
   sync
   ms_log "CRT: MiSTer.ini set to $1"
   ms_hist CRT OK "$MS_MISTER_INI" "$(ms_t "impostazione {1}" "$1")"
   return 0
}

ms_crt_cmd() {  # text -> MiSTer command fifo (never blocks)
   [ -e "$MS_CMD_FIFO" ] || return 1
   printf '%s\n' "$1" | timeout 3 tee -a -- "$MS_CMD_FIFO" > /dev/null 2>&1
}

ms_crt_font() {  # height -> console font like Main_MiSTer (8 below 400 lines, else 16)
   local f=16 i
   [ "$1" -lt 400 ] && f=08
   for i in 1 2; do
      "$MS_SETFONT" -C "/dev/tty$i" "$MS_FONT_DIR/lat1-$f.psfu.gz" >/dev/null 2>&1
   done
   return 0
}

ms_crt_fb_size() {  # -> "width height" of the Linux frame buffer now
   local fmt rb w h
   read -r fmt rb w h _ 2>/dev/null < "$MS_FB_MODE" || return 1
   case "$fmt$rb$w$h" in ""|*[!0-9]*) return 1 ;; esac
   echo "$w $h"
}

ms_crt_preview() {  # width height : live change of the console size
   ms_crt_cmd "fb_cmd1 8888 1 $1 $2" || return 1
   ms_crt_font "$2"
   sleep 0.5
   MS_SHOWS=""; ms_lang_load          # the screen may show other letters now
   return 0
}

ms_crt_needs_restart() {  # id -> 0 when the video timing of the menu changes
   local pal sd
   read -r _ pal sd _ _ <<< "$(ms_crt_current)"
   if [ "$1" = off ]; then
      [ "$(ms_crt_active)" = off ] && return 1
      local tmp="$MS_WORK/crt_check.ini"
      awk -v b1="$MS_CRT_B1" -v b2="$MS_CRT_B2" '$0 == b1 { s = 1; next } s && $0 == b2 { s = 0; next } !s' "$MS_MISTER_INI" > "$tmp"
      local npal nsd
      read -r _ npal nsd _ _ <<< "$(MS_MISTER_INI=$tmp ms_crt_current)"
      rm -f -- "$tmp"
      [ "$pal $sd" != "$npal $nsd" ]
      return
   fi
   ms_crt_preset "$1"
   [ "$pal $sd" != "$CR_PAL $CR_SD" ]
}

# ----- change with a menu restart: automatic return unless confirmed ---------
ms_crt_pending() { [ -f "$MS_WORK/crt_pending" ]; }

ms_crt_restore_prev() {  # back to the MiSTer.ini saved before the test
   [ -f "$MS_WORK/crt_prev.ini" ] || { rm -f -- "$MS_WORK/crt_pending"; return 1; }
   cp -p -- "$MS_WORK/crt_prev.ini" "$MS_MISTER_INI.ms_tmp" && mv -f -- "$MS_MISTER_INI.ms_tmp" "$MS_MISTER_INI"
   sync
   rm -f -- "$MS_WORK/crt_pending"
   ms_hist CRT RIPRISTINO "$MS_MISTER_INI" "$(ms_t "impostazione CRT non confermata: tornato tutto com'era")"
   return 0
}

ms_crt_start_restart_test() {  # id : saves, starts the watchdog, restarts the menu
   mkdir -p "$MS_WORK" || return 1
   if [ -f "$MS_MISTER_INI" ]; then cp -p -- "$MS_MISTER_INI" "$MS_WORK/crt_prev.ini" || return 1
   else : > "$MS_WORK/crt_prev.ini"; fi
   ms_crt_write "$1" || return 1
   echo "$1 $(( $(date +%s) + MS_CRT_WAIT ))" > "$MS_WORK/crt_pending"; sync
   # watchdog, independent from this script (the menu restart may stop it)
   # shellcheck disable=SC2016
   setsid nohup bash -c '
      sleep "$1"
      if [ -f "$2/crt_pending" ]; then
         cp -p -- "$2/crt_prev.ini" "$3.ms_tmp" && mv -f -- "$3.ms_tmp" "$3"; sync
         rm -f -- "$2/crt_pending"
         printf "%s\tCRT\tRIPRISTINO\t%s\t%s\n" "$(date "+%Y-%m-%d %H:%M:%S")" "$3" "$6" >> "$2/history.log"
         [ -e "$4" ] && printf "load_core %s\n" "$5" | timeout 3 tee -a -- "$4" > /dev/null
      fi' _ "$MS_CRT_WAIT" "$MS_WORK" "$MS_MISTER_INI" "$MS_CMD_FIFO" "$MS_MENU_RBF" \
      "$(ms_t "non confermata entro il tempo: tornato tutto com'era")" > /dev/null 2>&1 < /dev/null &
   ms_crt_cmd "load_core $MS_MENU_RBF"
   return 0
}

# At start: a test waiting for confirmation (menu restarted with the new setting)
ms_crt_check_pending() {
   local id dl now
   ms_crt_pending || return 0
   read -r id dl < "$MS_WORK/crt_pending"
   now=$(date +%s)
   if [ -z "$dl" ] || [ "$now" -gt "$dl" ]; then ms_crt_restore_prev; return 0; fi
   ms_crt_preset "$id" 2>/dev/null
   if ms_crt_ask_keep "${CR_LABEL:-$id}"; then
      rm -f -- "$MS_WORK/crt_pending" "$MS_WORK/crt_prev.ini"
      ms_hist CRT CONFERMATA "$MS_MISTER_INI" "$(ms_t "impostazione {1}" "$id")"
   else
      ms_crt_restore_prev
      ms_crt_cmd "load_core $MS_MENU_RBF"
   fi
}

ms_crt_ask_keep() {  # label -> 0 only when confirmed within MS_CRT_TEST seconds
   local a
   if ms_have_dialog; then
      dialog --title "$(ms_t "Impostazioni CRT: prova")" --timeout "$MS_CRT_TEST" --defaultno --yes-label "$(ms_t "Tieni")" --no-label "$(ms_t "Annulla")" \
         --yesno "$(ms_t "Nuova impostazione:\n{1}\n\nSi vede bene? Scegli \"Tieni\" entro {2} secondi per salvarla.\nSe non fai nulla tutto torna come prima." "$1" "$MS_CRT_TEST")" 12 74
      return $?
   fi
   echo; ms_t "Nuova impostazione: {1}" "$1"
   read -r -t "$MS_CRT_TEST" -p "$(ms_tt "Si vede bene? Scrivi s e INVIO entro {1} secondi per tenerla:" "$MS_CRT_TEST") " a || return 1
   case "$a" in [sSyYoOjJ]*) return 0 ;; *) return 1 ;; esac
}

# ----- menu ------------------------------------------------------------------
ms_crt_label() {  # id -> text
   case "$1" in
      off) ms_t "Disattivata (console come su HDMI)" ;;
      custom) ms_t "Personalizzata (valori nel blocco CRT di MiSTer.ini)" ;;
      *) ms_crt_preset "$1" && echo "$CR_LABEL" ;;
   esac
}

ms_crt_apply_ui() {  # id
   local id="$1" vs dv old ow oh
   read -r _ _ _ vs dv <<< "$(ms_crt_current)"
   if [ "$id" != off ] && { [ "$vs" != 0 ] || [ "$dv" != 0 ]; }; then
      ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "In MiSTer.ini e' attivo vga_scaler={1} / direct_video={2}:\nl'uscita VGA copia quella HDMI e la console CRT di MiSTer non si puo' usare.\nPer usare queste impostazioni metti vga_scaler=0 e direct_video=0." "$vs" "$dv")"
      return 1
   fi
   case "$id" in
      31*) ms_ui_yesno_no "$(ms_t "Impostazioni CRT")" "$(ms_t "ATTENZIONE: 31 kHz e' per monitor VGA.\nUn televisore o un monitor arcade solo 15 kHz non lo visualizza e i CRT piu' vecchi possono soffrirne.\n\nIl tuo schermo accetta 31 kHz?")" || return 1 ;;
   esac
   if ms_crt_needs_restart "$id"; then
      ms_ui_yesno "$(ms_t "Impostazioni CRT")" "$(ms_t "Questa scelta cambia la frequenza video del menu:\nil menu di MiSTer si riavvia con la nuova impostazione.\n\nSe lo schermo si vede bene riapri questo script entro {1} secondi e conferma con \"Tieni\".\nSe non lo fai, dopo {1} secondi tutto torna da solo come prima.\n\nProcedo?" "$MS_CRT_WAIT")" || return 1
      if ! ms_crt_start_restart_test "$id"; then ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")"; return 1; fi
      clear 2>/dev/null
      ms_t "Riavvio del menu con: {1}" "$(ms_crt_label "$id")"
      ms_t "Riapri lo script entro {1} secondi per confermare." "$MS_CRT_WAIT"
      sleep 3
      return 0
   fi
   if [ "$id" = off ]; then
      ms_ui_yesno "$(ms_t "Impostazioni CRT")" "$(ms_t "Togliere le impostazioni CRT da MiSTer.ini?\nLa console tornera' come su HDMI dal prossimo avvio del menu.")" || return 1
      ms_crt_write off || { ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")"; return 1; }
      ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Impostazioni CRT tolte. Valgono dal prossimo avvio del menu.")"
      return 0
   fi
   ms_crt_preset "$id"
   old=$(ms_crt_fb_size)
   if [ -z "$old" ] || ! ms_crt_preview "$CR_W" "$CR_H"; then
      ms_ui_yesno_no "$(ms_t "Impostazioni CRT")" "$(ms_t "Prova dal vivo non disponibile (MiSTer non risponde ai comandi video).\nSalvare comunque \"{1}\"? Vale dal prossimo avvio del menu." "$CR_LABEL")" || return 1
      ms_crt_write "$id" || { ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")"; return 1; }
      return 0
   fi
   if ms_crt_ask_keep "$CR_LABEL"; then
      if ms_crt_write "$id"; then
         ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Salvata: {1}\n(blocco [Menu] in fondo a MiSTer.ini: vale solo per il menu e gli script, non per i core)." "$CR_LABEL")"
         return 0
      fi
      ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")"
   fi
   read -r ow oh <<< "$old"
   ms_crt_preview "$ow" "$oh"
   ms_hist CRT ANNULLATA "$MS_MISTER_INI" "$(ms_t "prova {1} non confermata: nulla cambiato" "$id")"
   ms_ui_msg "$(ms_t "Impostazioni CRT")" "$(ms_t "Nessuna modifica: tutto e' tornato come prima.")"
   return 1
}

ms_menu_crt() {
   local c cur
   ms_crt_check_pending
   while true; do
      cur=$(ms_crt_active)
      c=$(ms_ui_menu "$(ms_t "Impostazioni CRT (uscita VGA)")" "$(ms_t "Testo grande e progressivo sul CRT per menu e script (HDMI: stessa risoluzione video, testo piu' grande).\nAttuale: {1}\nOgni scelta si prova per {2} secondi: senza conferma tutto torna come prima.\nLe modalita' PAL 50 Hz (288 e 576 righe) non sono offerte: sul MiSTer rompono la grafica." "$(ms_crt_label "$cur")" "$MS_CRT_TEST")" \
         15n "$(ms_crt_label 15n)" \
         31n "$(ms_crt_label 31n)" \
         off "$(ms_t "Disattiva (come prima, console come su HDMI)")" \
         0 "$(ms_t "Indietro")") || break
      case "$c" in
         0) break ;;
         *) ms_crt_apply_ui "$c" ;;
      esac
   done
}

read -r -d '' MS_PY_UI <<'PYUIEOF'
# msui: dialog-compatible windows with USB mouse support.
# Usage: same options as dialog for the widgets the script uses:
#   --msgbox --yesno --infobox --textbox --gauge --menu --checklist --mixedform
# and --langmenu text code name [code name ...] (choice of the language, with flags)
# Draws on /dev/tty (MS_UI_TTY; else the terminal of stdin/stdout), result on stderr, exit codes like dialog:
# 0 OK/Yes, 1 Cancel/No, 3 Extra button, 255 Esc / timeout, 99 internal error.
# Mouse: real mice from /proc/bus/input/devices (/dev/input/mouseN, else
# /dev/input/mice; MS_MOUSE_DEV forces one; MS_MOUSE=0 disables), cursor = light
# orange block; over SSH the terminal's own mouse (xterm SGR reports) works too.
import os
import sys
import time
import select
import socket
import struct
import termios
import fcntl
import signal
import re
import base64
import ctypes
import mmap
import zlib



def _load_texts():
    """texts of the chosen language: file written by the script (MS_LANG_FILE,
    lines "italian<TAB>translation", \\n = new line); no file = Italian"""
    d = {}
    path = os.environ.get("MS_LANG_FILE", "")
    if path:
        try:
            with open(path, encoding="utf-8") as f:
                for line in f:
                    k, tab, v = line.rstrip("\n").partition("\t")
                    if tab and v:
                        d[k.replace("\\n", "\n")] = v.replace("\\n", "\n")
        except (OSError, UnicodeDecodeError):
            pass
    return d


TEXTS = _load_texts()


def _t(s):
    """the text in the chosen language, the Italian one when there is no translation"""
    return TEXTS.get(s, s)


# ----------------------------------------------------------------------------
# Chinese and Japanese characters take two cells: every length on the screen is
# counted in cells with these functions, never with len()
WIDE = "\u1100-\u115f\u2e80-\u303e\u3041-\ua4cf\uac00-\ud7a3\uf900-\ufaff\ufe30-\ufe6f\uff00-\uff60\uffe0-\uffe6\U0001f300-\U0001f64f\U0001f900-\U0001f9ff\U00020000-\U0003fffd"
WIDE_RE = re.compile("[" + WIDE + "]")
ATOM_RE = re.compile(" +|[" + WIDE + "]|[^ " + WIDE + "]+")
NO_START = "\u3001\u3002\uff0c\uff0e\uff1a\uff1b\uff1f\uff01\uff09\u300d\u300f\u3011\u300b\u30fc\u3083\u3085\u3087\u3063\u30e3\u30e5\u30e7\u30c3\u30a1\u30a3\u30a5\u30a7\u30a9"
NO_END = "\uff08\u300c\u300e\u3010\u300a"


def dw(s):
    """cells the text takes on the screen"""
    return len(s) + (len(WIDE_RE.findall(s)) if WIDE_RE.search(s) else 0)


def dcut(s, w):
    """the beginning of the text, at most w cells"""
    if w <= 0:
        return ""
    if not WIDE_RE.search(s):
        return s[:w]
    n = 0
    for i, ch in enumerate(s):
        n += dw(ch)
        if n > w:
            return s[:i]
    return s


def dskip(s, w):
    """the text without its first w cells (half a character = a space)"""
    if not WIDE_RE.search(s):
        return s[w:]
    n = 0
    for i, ch in enumerate(s):
        if n >= w:
            return " " * (n - w) + s[i:]
        n += dw(ch)
    return " " * max(0, n - w)


def dleft(s, w):
    return s + " " * max(0, w - dw(s))


def dright(s, w):
    return " " * max(0, w - dw(s)) + s


ESC = "\x1b"
# attributes: (fg, bg, bold)  colours 0..7, 8 = orange (cursor), 9 = white and
# 10 = yellow (backgrounds of the flags)
A_SCREEN = (7, 4, False)
A_WIN = (0, 7, False)
A_BORDER = (7, 7, True)
A_BORDER2 = (0, 7, False)
A_TITLE = (4, 7, True)
A_BTN = (0, 7, False)
A_BTN_ON = (7, 4, True)
A_BTN_KEY = (1, 7, True)
A_BTN_KEY_ON = (3, 4, True)
A_ITEM = (0, 7, False)
A_ITEM_ON = (7, 4, True)
A_TAG = (1, 7, True)
A_TAG_ON = (3, 4, True)
A_SHADOW = (0, 0, False)
A_FIELD = (7, 4, True)
A_FIELD_OFF = (0, 6, False)
A_CUR = (0, 8, False)
A_TCUR = (0, 7, False)       # text caret: black on white (the mouse is orange)
A_BAR = (7, 4, True)
A_ARROW = (2, 7, True)

KEYS = {
    "[A": "up", "[B": "down", "[C": "right", "[D": "left",
    "OA": "up", "OB": "down", "OC": "right", "OD": "left",
    "[5~": "pgup", "[6~": "pgdn", "[1~": "home", "[7~": "home", "[H": "home", "OH": "home",
    "[4~": "end", "[8~": "end", "[F": "end", "OF": "end", "[2~": "ins", "[3~": "del", "[Z": "btab",
    "[[A": "f1", "[[B": "f2", "[[C": "f3", "[[D": "f4", "[[E": "f5",
    "OP": "f1", "OQ": "f2", "OR": "f3", "OS": "f4",
    "[11~": "f1", "[12~": "f2", "[13~": "f3", "[14~": "f4", "[15~": "f5", "[17~": "f6",
    "[18~": "f7", "[19~": "f8", "[20~": "f9", "[21~": "f10", "[23~": "f11", "[24~": "f12",
}
KEY_PREFIXES = set()
for _k in KEYS:
    for _i in range(1, len(_k)):
        KEY_PREFIXES.add(_k[:_i])
SGR_RE = re.compile(r"\[<(\d+);(\d+);(\d+)([Mm])")


def ascii_mode():
    """plain + - | borders: asked for, or a Linux console that is not in UTF-8 mode"""
    v = os.environ.get("MS_UI_ASCII", "")
    if v in ("0", "1"):
        return v == "1"
    if os.environ.get("TERM", "") == "linux":
        # python itself turns a C locale into C.UTF-8 (PEP 538): the script passes the real one
        loc = os.environ.get("MS_UI_LOCALE")
        if loc is None:
            loc = os.environ.get("LC_ALL") or os.environ.get("LC_CTYPE") or os.environ.get("LANG") or ""
        return "utf" not in loc.lower()
    return False


class Quit(Exception):
    def __init__(self, code, out=""):
        Exception.__init__(self, code)
        self.code = code
        self.out = out


# ----------------------------------------------------------------------------
LOADER = "import msui; msui.entry()"


def pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except OSError:
        return True


def same_tty(pid, rdev):
    if not rdev:
        return False
    try:
        for fdn in os.listdir("/proc/%d/fd" % pid):
            try:
                st = os.stat("/proc/%d/fd/%s" % (pid, fdn))
            except OSError:
                continue
            if st.st_rdev in rdev:
                return True
    except OSError:
        pass
    return False


def kill_orphans(rdev=None):
    """a window left behind by a script that was killed (no parent any more)
    keeps reading the mouse and the keys: end it. Only our own engine
    processes whose parent is gone (ppid 1) are touched."""
    me = os.getpid()
    try:
        names = os.listdir("/proc")
    except OSError:
        return
    for n in names:
        if not n.isdigit() or int(n) == me:
            continue
        try:
            with open("/proc/%s/cmdline" % n, "rb") as f:
                cmd = f.read()
            with open("/proc/%s/stat" % n) as f:
                st = f.read()
            ppid = int(st.rsplit(")", 1)[1].split()[1])
        except (OSError, ValueError, IndexError):
            continue
        if LOADER.encode() not in cmd:
            continue
        owner = 0
        try:
            with open("/proc/%s/environ" % n, "rb") as f:
                for kv in f.read().split(b"\0"):
                    if kv.startswith(b"MS_UI_SCRIPT_PID="):
                        owner = int(kv.split(b"=", 1)[1] or 0)
        except (OSError, ValueError):
            pass
        try:
            mine = int(os.environ.get("MS_UI_SCRIPT_PID", "0") or 0)
        except ValueError:
            mine = 0
        if (ppid == 1 or (owner > 1 and not pid_alive(owner))
                or (mine > 1 and owner != mine and same_tty(int(n), rdev))):
            # gone script, or a window of another run (older version included)
            # drawing on our own screen: two windows there = two mouse cursors
            try:
                os.kill(int(n), signal.SIGTERM)
            except OSError:
                pass


class MouseOwner:
    """only the newest window shows and uses the mouse cursor: a window
    opened while another one is still running (e.g. a question during a
    progress bar) takes the mouse, and gives it back when it closes"""

    def __init__(self):
        self.path = os.environ.get("MS_MOUSE_OWNER", "/tmp/msui_mouse.owner")
        self.prev = 0
        self.last = 0.0
        self.ok = True
        try:
            with open(self.path) as f:
                self.prev = int(f.read().strip() or 0)
        except (OSError, ValueError):
            self.prev = 0
        self.write(os.getpid())

    def write(self, pid):
        try:
            tmp = "%s.%d" % (self.path, os.getpid())
            with open(tmp, "w") as f:
                f.write("%d\n" % pid)
            os.replace(tmp, self.path)
        except OSError:
            pass

    def mine(self):
        now = time.time()
        if now - self.last < 0.2:
            return self.ok
        self.last = now
        try:
            with open(self.path) as f:
                pid = int(f.read().strip() or 0)
        except (OSError, ValueError):
            pid = 0
        self.ok = pid in (0, os.getpid()) or not pid_alive(pid)
        if self.ok and pid != os.getpid():
            self.write(os.getpid())
        return self.ok

    def release(self):
        try:
            with open(self.path) as f:
                pid = int(f.read().strip() or 0)
        except (OSError, ValueError):
            return
        if pid != os.getpid():
            return
        if self.prev and self.prev != os.getpid() and pid_alive(self.prev):
            self.write(self.prev)
        else:
            try:
                os.unlink(self.path)
            except OSError:
                pass


def vt_number(fds):
    """number of the Linux console the window is on (2 = /dev/tty2). When it can
    not be told from the terminal itself: the console on the screen, else 0."""
    for fd in fds:
        try:
            rd = os.fstat(fd).st_rdev
            if os.isatty(fd) and os.major(rd) == 4 and 0 < os.minor(rd) < 64:
                return os.minor(rd)
        except OSError:
            pass
    try:
        with open("/sys/class/tty/tty0/active") as f:
            m = re.match(r"tty([0-9]+)$", f.read().strip())
        return int(m.group(1)) if m else 0
    except OSError:
        return 0


class GpmQuiet:
    """keeps gpm (the console mouse daemon) quiet while a window is open.

    gpm draws its own pointer on the Linux console, selects text with the left
    button and pastes it (as typed keys!) with the others. It never hands clicks
    to the console. A program that connects to its socket /dev/gpmctl gets the
    mouse for its own console instead. We ask for no events (eventMask 0) and
    pass none on (defaultMask 0): gpm then does nothing at all on this console,
    and writes nothing to us. The mouse is read by us as without gpm. When the
    connection is closed, also because we were killed, gpm goes on as before."""

    def __init__(self, vc):
        self.sock = None
        path = os.environ.get("MS_GPM_SOCKET", "/dev/gpmctl")
        if not path or not os.path.exists(path):
            return
        so = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            so.settimeout(0.5)
            so.connect(path)
            # Gpm_Connect: eventMask, defaultMask, minMod, maxMod, pid, vc
            so.sendall(struct.pack("=HHHHii", 0, 0, 0, 0xFFFF, os.getpid(), vc))
            so.setblocking(False)
            self.sock = so
        except OSError:
            so.close()

    def fileno(self):
        return self.sock.fileno()

    def drain(self):
        """called when the socket is readable: normally gpm has gone away"""
        try:
            if self.sock.recv(4096):
                return
        except (BlockingIOError, InterruptedError):
            return
        except OSError:
            pass
        self.close()

    def close(self):
        if self.sock is not None:
            self.sock.close()
            self.sock = None


VIRTUAL_MICE = re.compile(r"mrext|virtual|uinput|touchpad|remote", re.I)


def mouse_paths():
    """the real mice only. /dev/input/mice mixes in every mouse, also virtual
    ones made by other programs (MiSTer Extensions "mrext-mouse" and
    "mrext-touchpad"): their events moved the pointer as well. So each real
    mouse is read from its own /dev/input/mouseN; /dev/input/mice only when no
    real mouse is listed."""
    if os.environ.get("MS_MOUSE", "1") == "0":
        return []
    if os.environ.get("MS_MOUSE_DEV"):
        return [os.environ["MS_MOUSE_DEV"]]
    d = os.environ.get("MS_INPUT_DIR", "/dev/input")
    out = []
    try:
        with open(os.environ.get("MS_INPUT_DEVICES", "/proc/bus/input/devices"), errors="replace") as f:
            blocks = f.read().split("\n\n")
    except OSError:
        blocks = []
    for b in blocks:
        m = re.search(r'^N: Name="(.*)"', b, re.M)
        h = re.search(r"^H: Handlers=(.*)$", b, re.M)
        if not m or not h or VIRTUAL_MICE.search(m.group(1)):
            continue
        for hd in h.group(1).split():
            if re.match(r"mouse[0-9]+$", hd) and os.path.exists(os.path.join(d, hd)):
                out.append(os.path.join(d, hd))
    return out or [os.path.join(d, "mice")]


class Mouse:
    """one USB mouse (PS/2 protocol of /dev/input/mouseN or mice, IntelliMouse wheel when possible)."""

    def __init__(self, path=None):
        self.fd = None
        self.psz = 3
        self.buf = b""
        self.btn = 0
        self.fx = self.fy = 0
        sp = os.environ.get("MS_MOUSE_SPEED", "3")
        sp = int(sp) if sp in ("1", "2", "3", "4", "5") else 3
        self.sx = (14, 10, 7, 5, 3)[sp - 1]
        self.sy = self.sx * 2
        if path is None:
            return
        try:
            self.fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
        except OSError:
            try:
                self.fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
                return
            except OSError:
                self.fd = None
                return
        if os.environ.get("MS_MOUSE_IMPS", "1") == "1":
            self._imps()

    def _imps(self):
        # IntelliMouse handshake: sample rate 200,100,80 then "get id" -> 3 = wheel
        try:
            os.write(self.fd, bytes([0xF3, 200, 0xF3, 100, 0xF3, 80, 0xF2]))
        except OSError:
            return
        got = b""
        end = time.time() + 0.3
        while time.time() < end and len(got) < 8:
            r, _, _ = select.select([self.fd], [], [], 0.05)
            if r:
                try:
                    got += os.read(self.fd, 8 - len(got))
                except OSError:
                    break
        if got[:7] == b"\xfa" * 7 and len(got) >= 8 and got[7] in (3, 4):
            self.psz = 4
        elif got[:7] == b"\xfa" * 7 and len(got) >= 8:
            self.psz = 3
        else:
            self.buf = b""   # unexpected answer: keep the plain 3 byte protocol

    def read(self, ui):
        """-> list of events ('move'|'down'|'up'|'wheel', button/delta)"""
        ev = []
        try:
            data = os.read(self.fd, 4096)
        except (OSError, TypeError):
            return ev
        if not data:
            return ev
        self.buf += data
        while len(self.buf) >= self.psz:
            b0 = self.buf[0]
            if not b0 & 0x08:         # not the first byte of a packet: resync
                self.buf = self.buf[1:]
                continue
            pk, self.buf = self.buf[:self.psz], self.buf[self.psz:]
            dx = pk[1] - 256 if b0 & 0x10 else pk[1]
            dy = pk[2] - 256 if b0 & 0x20 else pk[2]
            if self.psz == 4:
                w = pk[3] & 0x0F
                if w & 0x08:
                    w -= 16
                if w:
                    ev.append(("wheel", 1 if w > 0 else -1))
            if dx or dy:
                self.fx += dx
                self.fy -= dy
                mx = int(self.fx / self.sx)
                my = int(self.fy / self.sy)
                if mx or my:
                    self.fx -= mx * self.sx
                    self.fy -= my * self.sy
                    ui.move_mouse(ui.mx + mx, ui.my + my)
                    ev.append(("move", 0))
            nb = b0 & 0x07
            for bit, name in ((1, 1), (2, 3), (4, 2)):
                if nb & bit and not self.btn & bit:
                    ev.append(("down", name))
                elif self.btn & bit and not nb & bit:
                    ev.append(("up", name))
            self.btn = nb
        return ev

    def close(self):
        if self.fd is not None:
            try:
                os.close(self.fd)
            except OSError:
                pass


def fbcon_blink(v):
    """set the Linux framebuffer console cursor blink (0/1); -> old value or None"""
    path = os.environ.get("MS_FBCON_BLINK", "/sys/class/graphics/fbcon/cursor_blink")
    try:
        with open(path) as f:
            old = f.read().strip()
        with open(path, "w") as f:
            f.write("%s\n" % v)
        return old
    except OSError:
        return None


def is_vt(fd):
    """True on a Linux virtual console (/dev/ttyN, e.g. tty2 on the MiSTer)"""
    try:
        return re.match(r"/dev/tty[0-9]+$", os.ttyname(fd)) is not None
    except OSError:
        return False


def open_tty():
    """the terminal to draw on and read keys from.
    /dev/tty needs a controlling terminal: scripts started from the MiSTer menu
    (agetty on tty2) may have none (ENXIO), so fall back to the terminal that
    stdin / stdout / fd 3 are connected to (e.g. /dev/tty2)."""
    path = os.environ.get("MS_UI_TTY", "")
    if path:
        return os.open(path, os.O_RDWR | os.O_NOCTTY)
    try:
        return os.open("/dev/tty", os.O_RDWR | os.O_NOCTTY)
    except OSError as e:
        first = e
    for fd in (0, 1, 3, 2):
        try:
            if not os.isatty(fd):
                continue
        except OSError:
            continue
        try:
            return os.open(os.ttyname(fd), os.O_RDWR | os.O_NOCTTY)
        except OSError:
            pass
        try:
            if fcntl.fcntl(fd, fcntl.F_GETFL) & os.O_ACCMODE == os.O_RDWR:
                return os.dup(fd)
        except OSError:
            pass
    raise first


A_KEYF = (1, 0, True)       # the "F" of the function keys: bright red on black
A_KEYN = (7, 0, True)       # the number: white on black


def draw_keybar(ui, keys, y, a_label):
    """bottom bar "F1Aiuto F2Disco ...": red F, white number, label; the free
    space is spread between the keys. -> [(x, width, "fN")] for mouse clicks"""
    cols = ui.cols
    ui.fill(0, y, cols, 1, a_label)
    need = sum(1 + len(n) + dw(label) for n, label in keys)
    spare = max(0, cols - need)
    rects = []
    x = 0
    for i, (n, label) in enumerate(keys):
        w = 1 + len(n) + dw(label) + spare // len(keys) + (1 if i < spare % len(keys) else 0)
        w = min(w, cols - x)
        if w <= 0:
            break
        ui.put(x, y, "F", A_KEYF, w)
        ui.put(x + 1, y, n, A_KEYN, max(0, w - 1))
        ui.put(x + 1 + len(n), y, label, a_label, max(0, w - 1 - len(n)))
        rects.append((x, w, "f" + n))
        x += w
    return rects


# ----------------------------------------------------------------------------
# The Linux console has no Chinese / Japanese characters (512 glyphs at most, all
# one cell wide). They are drawn as dots straight on the screen (/dev/fb0), over
# cells that the console keeps empty. The dots come from GNU Unifont (MS_GLYPHS).
U32 = ctypes.c_uint32


class FbBits(ctypes.Structure):
    _fields_ = [("offset", U32), ("length", U32), ("msb_right", U32)]


class FbVar(ctypes.Structure):
    _fields_ = [("xres", U32), ("yres", U32), ("xvirt", U32), ("yvirt", U32), ("xoff", U32), ("yoff", U32), ("bpp", U32), ("gray", U32),
                ("red", FbBits), ("green", FbBits), ("blue", FbBits), ("transp", FbBits), ("rest", U32 * 20)]


class FbFix(ctypes.Structure):
    _fields_ = [("id", ctypes.c_char * 16), ("start", ctypes.c_ulong), ("mem_len", U32), ("type", U32), ("type_aux", U32), ("visual", U32),
                ("xpan", ctypes.c_uint16), ("ypan", ctypes.c_uint16), ("ywrap", ctypes.c_uint16), ("line", U32),
                ("mmio", ctypes.c_ulong), ("mmio_len", U32), ("accel", U32), ("cap", ctypes.c_uint16), ("res", ctypes.c_uint16 * 2)]


def load_glyphs():
    """{character: 32 bytes} ; file: one line "zh <data>" and one "ja <data>" (the
    same character may look different), the language in use wins"""
    got = {}
    try:
        with open(os.environ.get("MS_GLYPHS", ""), "rb") as f:
            for line in f:
                lang, _, data = line.strip().partition(b" ")
                got[lang.decode("ascii")] = zlib.decompress(base64.b64decode(data))
    except (OSError, ValueError, zlib.error):
        return {}
    d = {}
    for lang in sorted(got, key=lambda x: x == os.environ.get("MS_UI_LANG", "")):
        b = got[lang]
        for i in range(0, len(b) - 33, 34):
            d[chr(b[i] << 8 | b[i + 1])] = b[i + 2:i + 34]
    return d


def open_dots(fd, rows, cols):
    """-> Dots, or None when this terminal is not the screen or its cells are too small"""
    if not (is_vt(fd) or os.environ.get("MS_FB_DEV")):
        return None
    try:
        return Dots(fd, rows, cols)
    except (OSError, ValueError, OverflowError):
        return None


class Dots:
    PALETTE = ((0, 0, 0), (170, 0, 0), (0, 170, 0), (170, 85, 0), (0, 0, 170), (170, 0, 170), (0, 170, 170), (170, 170, 170),
               (85, 85, 85), (255, 85, 85), (85, 255, 85), (255, 255, 85), (85, 85, 255), (255, 85, 255), (85, 255, 255), (255, 255, 255))

    def __init__(self, tty, rows, cols):
        self.vt = vt_number((tty,)) if is_vt(tty) else 0
        self.fd = os.open(os.environ.get("MS_FB_DEV") or "/dev/fb0", os.O_RDWR | os.O_CLOEXEC)
        self.mem = None
        try:
            self.v, f = FbVar(), FbFix()
            fcntl.ioctl(self.fd, 0x4600, self.v, True)
            fcntl.ioctl(self.fd, 0x4602, f, True)
            self.line = f.line
            self.n = self.v.bpp // 8
            self.cw, self.ch = self.v.xres // cols, self.v.yres // rows
            self.k = min(self.cw // 8, self.ch // 16)
            if self.n not in (2, 3, 4) or self.k < 1 or self.v.red.length == 0:
                raise ValueError("screen %dx%d %d bit" % (self.v.xres, self.v.yres, self.v.bpp))
            try:
                self.mem = mmap.mmap(self.fd, f.mem_len)
            except (OSError, ValueError):
                self.mem = None                      # then with pwrite
            self.glyphs = load_glyphs()
            if not self.glyphs:
                raise ValueError("no glyphs")
        except Exception:
            self.close()
            raise
        self.pal = list(self.PALETTE)
        self.cache = {}
        self.stale = False

    def close(self):
        if self.mem is not None:
            self.mem.close()
            self.mem = None
        if self.fd >= 0:
            os.close(self.fd)
            self.fd = -1

    def read_palette(self, tty, flags):
        """the colours the console is using now (ours included)"""
        try:
            b = fcntl.ioctl(tty, 0x4B70, bytes(48))              # GIO_CMAP
            self.pal = [tuple(b[i:i + 3]) for i in range(0, 48, 3)]
        except OSError:
            self.pal = list(self.PALETTE)
            self.pal[5] = (255, 179, 71)
            if flags:
                self.pal[6], self.pal[3] = (255, 255, 255), (255, 208, 0)
        self.cache = {}

    def cell(self, ch):
        """what the console itself writes in the cell"""
        if ch == "":
            return " "
        return " " if ch in self.glyphs else ("?" if WIDE_RE.match(ch) else ch)

    def colour(self, n):
        c = 0
        for val, b in zip(self.pal[n], (self.v.red, self.v.green, self.v.blue)):
            c |= (val >> (8 - b.length)) << b.offset
        if self.v.transp.length:
            c |= ((1 << self.v.transp.length) - 1) << self.v.transp.offset
        return c.to_bytes(4, "little")[:self.n]

    def half(self, ch, right, a):
        """the dot rows of the left / right cell of a character"""
        key = (ch, right, a)
        got = self.cache.get(key)
        if got is None:
            fg, bg, bold = a
            fg = 0 if fg == 8 else fg
            fc = self.colour(fg + 8 if bold else fg)
            bc = self.colour({8: 5, 9: 6, 10: 3}.get(bg, bg))
            k = self.k
            side = self.cw - 8 * k                               # empty dots, all outside
            top = (self.ch - 16 * k) // 2
            empty = bc * self.cw
            got = [empty] * top
            g = self.glyphs[ch]
            for r in range(16):
                n = g[2 * r + right]
                row = b"".join((fc if n >> i & 1 else bc) * k for i in range(7, -1, -1))
                got += [row + bc * side if right else bc * side + row] * k
            got += [empty] * (self.ch - len(got))
            self.cache[key] = got
        return got

    def visible(self):
        """False while another console is on the screen"""
        if not self.vt:
            return True
        try:
            with open("/sys/class/tty/tty0/active") as f:
                return f.read().strip() == "tty%d" % self.vt
        except OSError:
            return True

    def runs(self, row, x0, x1):
        """the drawn characters between two columns -> [(x, [halves])]"""
        out = []
        x = x0
        while x < x1:
            ch, a = row[x]
            if ch >= "\u1100" and ch in self.glyphs and x + 1 < len(row) and row[x + 1][0] == "":
                halves = [self.half(ch, 0, a), self.half(ch, 1, row[x + 1][1])]
                if out and out[-1][0] + len(out[-1][1]) == x:
                    out[-1][1].extend(halves)
                else:
                    out.append((x, halves))
                x += 2
            else:
                x += 1
        return out

    def draw(self, rows, spots):
        if not self.visible():
            self.stale = True
            return
        if self.stale or (not spots and not self.intact(rows)):
            spots = [(y, 0, len(row)) for y, row in enumerate(rows)]
            self.stale = False
        for y, x0, x1 in spots:
            for x, halves in self.runs(rows[y], x0, x1):
                for r in range(self.ch):
                    self.poke(x, y, r, b"".join([h[r] for h in halves]))

    def where(self, x, y, r):
        return (y * self.ch + r + self.v.yoff) * self.line + (x * self.cw + self.v.xoff) * self.n

    def poke(self, x, y, r, data):
        pos = self.where(x, y, r)
        if self.mem is not None:
            self.mem[pos:pos + len(data)] = data
        else:
            os.pwrite(self.fd, data, pos)

    def intact(self, rows):
        """False when the console has painted over our characters (messages of the
        kernel, screen blanked and back...): looks at a few of them"""
        seen = 0
        for y, row in enumerate(rows):
            for x, halves in self.runs(row, 0, len(row))[:1]:
                r = self.ch // 2
                for q in (r, r - 3, r + 3):
                    want = b"".join([h[q] for h in halves])
                    pos = self.where(x, y, q)
                    got = self.mem[pos:pos + len(want)] if self.mem is not None else os.pread(self.fd, len(want), pos)
                    if got != want:
                        return False
                seen += 1
                if seen >= 6:
                    return True
        return True


def font_letters(fd):
    """False when the console font lacks the accented letters of the languages"""
    need = "\u00e0\u00e2\u00e7\u00e8\u00e9\u00ea\u00ee\u00f4\u00fb\u00f9\u00e1\u00ed\u00f3\u00fa\u00f1\u00bf\u00a1\u00e4\u00f6\u00fc\u00df\u00c4\u00d6\u00dc\u00c9\u00c0"
    try:
        n = 16384
        buf = ctypes.create_string_buffer(4 * n)
        desc = bytearray(struct.pack("@HP", n, ctypes.addressof(buf)))
        fcntl.ioctl(fd, 0x4B66, desc, True)                      # GIO_UNIMAP
        n = struct.unpack("@HP", desc)[0]
        have = {struct.unpack_from("@HH", buf.raw, 4 * i)[0] for i in range(n)}
    except (OSError, ValueError):
        return True
    return not have or all(ord(c) in have for c in need)


def probe():
    """--probe: what this terminal can show -> "utf8=0|1 cjk=0|1" """
    fd = open_tty()
    linux = os.environ.get("TERM", "") == "linux" or is_vt(fd)
    utf8 = cjk = 1
    if linux:
        if is_vt(fd):
            try:
                with open("/sys/module/vt/parameters/default_utf8") as f:
                    utf8 = int(f.read().strip() in ("1", "Y"))
            except OSError:
                utf8 = 0
            utf8 = int(utf8 and font_letters(fd))
        r, c, _, _ = struct.unpack("hhhh", fcntl.ioctl(fd, termios.TIOCGWINSZ, b"\0" * 8))
        dots = open_dots(fd, r, c) if r > 0 and c > 0 else None
        cjk = int(dots is not None)
        if dots is not None:
            dots.close()
    sys.stdout.write("utf8=%d cjk=%d\n" % (utf8, cjk))
    return 0


class UI:
    def __init__(self, flags=False):
        self.fd = open_tty()
        self.old = termios.tcgetattr(self.fd)
        new = termios.tcgetattr(self.fd)
        new[0] &= ~(termios.IXON | termios.ICRNL | termios.INLCR | termios.IGNCR | termios.ISTRIP | termios.BRKINT)
        new[3] &= ~(termios.ECHO | termios.ICANON | termios.ISIG | termios.IEXTEN)
        new[6][termios.VMIN] = 0
        new[6][termios.VTIME] = 0
        termios.tcsetattr(self.fd, termios.TCSANOW, new)
        self.linux = os.environ.get("TERM", "") == "linux" or is_vt(self.fd)
        self.ascii = ascii_mode()
        self.rows, self.cols = self.size()
        self.prev = None
        self.flags = flags
        self.wide = False           # wide characters on the screen
        self.dots = None            # draws the Chinese / Japanese characters on a Linux console
        self.inbuf = ""
        self.pending = b""
        self.mx, self.my = self.cols // 2, self.rows // 2
        self.mouse_seen = False
        self.bg = None              # callable drawing what lies behind a modal window
        self.ppid = os.getppid()
        try:
            self.script_pid = int(os.environ.get("MS_UI_SCRIPT_PID", "0"))
        except ValueError:
            self.script_pid = 0
        rdev = set()
        for f in (self.fd, 0, 1):
            try:
                if os.isatty(f):
                    rdev.add(os.fstat(f).st_rdev)
            except OSError:
                pass
        rdev.discard(os.makedev(5, 0))       # /dev/tty itself says nothing
        rdev.discard(0)
        kill_orphans(rdev)
        self.mice = [mo for mo in (Mouse(p) for p in mouse_paths()) if mo.fd is not None]
        self.owner = MouseOwner() if self.mice else None
        # only when we have a mouse to read ourselves, else gpm keeps its pointer
        self.gpm = GpmQuiet(vt_number((self.fd, 0, 1))) if self.linux and self.mice else None
        self.last_click = (0, -1, -1)
        start = ESC + "[0m" + ESC + "[?25l"
        if self.linux:
            start += ESC + "]P5FFB347"          # palette 5 (magenta) = light orange
            if flags:                           # 6 (cyan) = white, 3 (brown) = yellow
                start += ESC + "]P6FFFFFF" + ESC + "]P3FFD000"
            start += ESC + "[?1c"               # console cursor shape "none": only our cursors are seen
            self.blink_old = fbcon_blink(0)
            self.dots = open_dots(self.fd, self.rows, self.cols)
        else:
            start += ESC + "[?1000h" + ESC + "[?1002h" + ESC + "[?1006h"
        self.write(start)
        if self.dots is not None:
            self.dots.read_palette(self.fd, self.flags)
        self.clear_buf()

    def size(self):
        try:
            r, c, _, _ = struct.unpack("hhhh", fcntl.ioctl(self.fd, termios.TIOCGWINSZ, b"\0" * 8))
        except OSError:
            r = c = 0
        if r < 10 or c < 40:
            r, c = 25, 80
        return r, c

    def write(self, s):
        b = s.encode("utf-8", "replace")
        while b:
            try:
                n = os.write(self.fd, b)
            except BlockingIOError:
                time.sleep(0.01)
                continue
            b = b[n:]

    def close(self, clear=False):
        end = ESC + "[0m"
        if self.linux:
            end += ESC + "]R" + ESC + "[?0c"
            if getattr(self, "blink_old", None) is not None:
                fbcon_blink(self.blink_old)
                self.blink_old = None
        else:
            end += ESC + "[?1006l" + ESC + "[?1002l" + ESC + "[?1000l"
        if clear:
            end += ESC + "[2J" + ESC + "[H"
        else:
            end += ESC + "[%d;1H" % self.rows
        end += ESC + "[?25h"
        try:
            self.write(end)
            termios.tcsetattr(self.fd, termios.TCSADRAIN, self.old)
        except OSError:
            pass
        if self.dots is not None:
            self.dots.close()
        for mo in self.mice:
            mo.close()
        if self.gpm is not None:
            self.gpm.close()
        if self.owner is not None:
            self.owner.release()

    # ---- screen buffer
    def clear_buf(self):
        self.caret = None           # (x, y) of a text caret drawn by a widget
        self.buf = [[(" ", A_SCREEN) for _ in range(self.cols)] for _ in range(self.rows)]
        if self.bg is not None:
            self.bg()

    def put(self, x, y, s, a, maxw=None):
        if y < 0 or y >= self.rows:
            return
        if maxw is not None:
            s = dcut(s, maxw)
        row = self.buf[y]
        if WIDE_RE.search(s):
            self.put_wide(row, x, s, a)
            return
        for i, ch in enumerate(s):
            xx = x + i
            if 0 <= xx < self.cols:
                if ch < " " or ch == "\x7f":
                    ch = " "
                row[xx] = (ch, a)

    def put_wide(self, row, x, s, a):
        """a wide character = its cell + a cell with "" beside it"""
        self.wide = True
        for ch in s:
            if ch < " " or ch == "\x7f":
                ch = " "
            w = dw(ch)
            if w == 2 and not (0 <= x and x + 1 < self.cols):
                for xx in (x, x + 1):
                    if 0 <= xx < self.cols:
                        row[xx] = (" ", a)
            elif 0 <= x < self.cols:
                row[x] = (ch, a)
                if w == 2:
                    row[x + 1] = ("", a)
            x += w

    @staticmethod
    def mend(row):
        """no half characters: a window or a shadow may cover one of the two cells"""
        for x, (ch, a) in enumerate(row):
            if ch == "":
                if x == 0 or not WIDE_RE.match(row[x - 1][0] or " "):
                    row[x] = (" ", a)
            elif ch >= "\u1100" and WIDE_RE.match(ch) and (x + 1 >= len(row) or row[x + 1][0] != ""):
                row[x] = (" ", a)

    def fill(self, x, y, w, h, a, ch=" "):
        for yy in range(y, y + h):
            self.put(x, yy, ch * w, a)

    def hl(self):
        return "-" if self.ascii else "\u2500"

    def box(self, x, y, w, h, a1, a2, title=""):
        if self.ascii:
            tl, tr, bl, br, hz, vt = "+", "+", "+", "+", "-", "|"
        else:
            tl, tr, bl, br, hz, vt = "\u250c", "\u2510", "\u2514", "\u2518", "\u2500", "\u2502"
        self.put(x, y, tl + hz * (w - 2), a1)
        self.put(x + w - 1, y, tr, a2)
        for yy in range(y + 1, y + h - 1):
            self.put(x, yy, vt, a1)
            self.put(x + w - 1, yy, vt, a2)
        self.put(x, y + h - 1, bl, a1)
        self.put(x + 1, y + h - 1, hz * (w - 2) + br, a2)
        if title:
            t = " " + dcut(title, w - 6) + " "
            self.put(x + (w - dw(t)) // 2, y, t, A_TITLE)

    def window(self, x, y, w, h, title):
        self.fill(x, y, w, h, A_WIN)
        self.box(x, y, w, h, A_BORDER, A_BORDER2, title)
        for yy in range(y + 1, y + h + 1):           # shadow
            self.put(x + w, yy, "  ", A_SHADOW)
        self.put(x + 2, y + h, " " * w, A_SHADOW)

    def sgr(self, a):
        fg, bg, bold = a
        s = ESC + "[0"
        if bold:
            s += ";1"
        s += ";3%d" % (0 if fg == 8 else fg)
        if bg >= 8:
            # the Linux console has 8 backgrounds only: palette entries 5, 6 and 3 (see __init__)
            s += (";45", ";46", ";43")[bg - 8] if self.linux else (";48;5;215", ";48;5;231", ";48;5;220")[bg - 8]
        else:
            s += ";4%d" % bg
        return s + "m"

    def flush(self):
        rows = [list(r) for r in self.buf]
        if self.wide:
            for row in rows:
                self.mend(row)
        if self.owner is not None and not self.owner.mine():
            self.mouse_seen = False          # another window has the mouse now
        if self.mouse_seen and 0 <= self.my < self.rows and 0 <= self.mx < self.cols:
            ch, _ = rows[self.my][self.mx]
            rows[self.my][self.mx] = (ch, A_CUR)
            if not self.linux:               # one character, one colour
                if ch == "":
                    rows[self.my][self.mx - 1] = (rows[self.my][self.mx - 1][0], A_CUR)
                elif self.mx + 1 < self.cols and rows[self.my][self.mx + 1][0] == "":
                    rows[self.my][self.mx + 1] = ("", A_CUR)
        rows = [tuple(r) for r in rows]
        out = []
        spots = []                           # (y, first, last + 1): what was written again
        for y, row in enumerate(rows):
            if self.prev is not None and self.prev[y] == row:
                continue
            x0, x1 = 0, len(row)
            if self.dots is not None and self.prev is not None:
                # only the cells that changed, or the drawn characters would flicker
                old = self.prev[y]
                while row[x0] == old[x0]:
                    x0 += 1
                while row[x1 - 1] == old[x1 - 1]:
                    x1 -= 1
                if row[x0][0] == "":
                    x0 -= 1
                if x1 < len(row) and row[x1][0] == "":
                    x1 += 1
            spots.append((y, x0, x1))
            out.append(ESC + "[%d;%dH" % (y + 1, x0 + 1))
            cur = None
            for ch, a in row[x0:x1]:
                if a != cur:
                    out.append(self.sgr(a))
                    cur = a
                if self.linux and (ch == "" or ch >= "\u1100"):
                    ch = self.dots.cell(ch) if self.dots is not None else ("?" if ch == "" or WIDE_RE.match(ch) else ch)
                out.append(ch)
        # the terminal's own cursor stays hidden and parked: on the text caret,
        # else still in the bottom right corner. It never follows the mouse: the
        # MiSTer console redraws it late (blink timer), which looked like a second
        # mouse pointer trailing behind ours
        if self.caret is not None:
            px, py = self.caret
        else:
            px, py = self.cols - 1, self.rows - 1
        px = max(0, min(self.cols - 1, px))
        py = max(0, min(self.rows - 1, py))
        if out or (px, py) != getattr(self, "parked", None):
            out.append(ESC + "[0m" + ESC + "[?25l" + ESC + "[%d;%dH" % (py + 1, px + 1))
            self.write("".join(out))
            self.parked = (px, py)
        self.prev = rows
        if self.dots is not None:
            self.dots.draw(rows, spots)

    def resized(self):
        r, c = self.size()
        if (r, c) != (self.rows, self.cols):
            self.rows, self.cols = r, c
            self.prev = None
            if self.dots is not None:
                self.dots.close()
                self.dots = open_dots(self.fd, r, c)
                if self.dots is not None:
                    self.dots.read_palette(self.fd, self.flags)
            self.mx = min(self.mx, c - 1)
            self.my = min(self.my, r - 1)
            return True
        return False

    def move_mouse(self, x, y):
        self.mx = max(0, min(self.cols - 1, x))
        self.my = max(0, min(self.rows - 1, y))
        self.mouse_seen = True

    # ---- input
    def events(self, timeout):
        """-> list of events: ('key', name|char) or ('mouse', kind, button, x, y)"""
        fds = [self.fd]
        fds += [mo.fd for mo in self.mice]
        if self.gpm is not None and self.gpm.sock is not None:
            fds.append(self.gpm)
        try:
            r, _, _ = select.select(fds, [], [], timeout)
        except InterruptedError:
            return []
        ev = []
        if os.getppid() != self.ppid or (self.script_pid > 1 and not pid_alive(self.script_pid)):
            # the script is gone: never stay behind (it would keep the mouse and the keys)
            self.close()
            os._exit(255)
        if self.gpm in r:
            self.gpm.drain()
        for mo in self.mice:
            if mo.fd not in r:
                continue
            mev = mo.read(self)
            if self.owner is None or self.owner.mine():
                for kind, b in mev:
                    ev.append(self._mouse_ev(kind, b, self.mx, self.my))
        if self.fd in r:
            try:
                data = os.read(self.fd, 1024)
            except OSError:
                data = b""
            if data:
                self.pending += data
                try:
                    txt = self.pending.decode("utf-8")
                    self.pending = b""
                except UnicodeDecodeError as e:
                    if e.reason == "unexpected end of data":
                        txt = self.pending[:e.start].decode("utf-8", "replace")
                        self.pending = self.pending[e.start:]
                    else:
                        txt = self.pending.decode("utf-8", "replace")
                        self.pending = b""
                self.inbuf += txt
        ev += self._parse_keys()
        # pressing the wheel (middle button) does nothing: the wheel only scrolls
        return [e for e in ev if not (e[0] == "mouse" and e[1] in ("down", "up", "dbl") and e[2] == 2)]

    def _mouse_ev(self, kind, b, x, y):
        if kind == "down" and b == 1:
            now = time.time()
            t, lx, ly = self.last_click
            self.last_click = (now, x, y)
            if now - t < 0.45 and (lx, ly) == (x, y):
                self.last_click = (0, -1, -1)
                return ("mouse", "dbl", 1, x, y)
        return ("mouse", kind, b, x, y)

    def _parse_keys(self):
        ev = []
        s = self.inbuf
        while s:
            c = s[0]
            if c != ESC:
                s = s[1:]
                if c in ("\r", "\n"):
                    ev.append(("key", "enter"))
                elif c == "\t":
                    ev.append(("key", "tab"))
                elif c in ("\x7f", "\x08"):
                    ev.append(("key", "bs"))
                elif c == "\x03":
                    ev.append(("key", "esc"))
                elif c == "\x15":
                    ev.append(("key", "ctrl-u"))
                elif c < " ":
                    ev.append(("key", "ctrl-" + chr(ord(c) + 96)))
                else:
                    ev.append(("key", c))
                continue
            rest = s[1:]
            m = SGR_RE.match(rest)
            if m:
                s = rest[m.end():]
                b, x, y, t = int(m.group(1)), int(m.group(2)) - 1, int(m.group(3)) - 1, m.group(4)
                self.move_mouse(x, y)
                if b & 128 or (b & 64 and b & 2):
                    # side buttons (back / forward) and the sideways wheel: ignored,
                    # only the left / right buttons and the up / down wheel are used
                    ev.append(("mouse", "move", 0, x, y))
                elif b & 64:
                    ev.append(self._mouse_ev("wheel", -1 if b & 1 else 1, x, y))
                elif b & 32:
                    ev.append(("mouse", "move", 0, x, y))
                else:
                    btn = (1, 2, 3)[b & 3] if b & 3 != 3 else 1
                    ev.append(self._mouse_ev("down" if t == "M" else "up", btn, x, y))
                continue
            best = None
            for k in KEYS:
                if rest.startswith(k) and (best is None or len(k) > len(best)):
                    best = k
            if best:
                ev.append(("key", KEYS[best]))
                s = rest[len(best):]
                continue
            if rest == "" or rest in KEY_PREFIXES or rest.startswith("[<"):
                # maybe an incomplete sequence: wait a moment for the rest
                r, _, _ = select.select([self.fd], [], [], 0.06)
                if r:
                    try:
                        more = os.read(self.fd, 1024).decode("utf-8", "replace")
                    except OSError:
                        more = ""
                    if more:
                        s += more
                        continue
            ev.append(("key", "esc"))
            s = rest
        self.inbuf = ""
        return ev


# ----------------------------------------------------------------------------
def fix_text(t):
    t = t.replace("\\n", "\n").replace("\t", "        ")
    return t


def wrap_wide(para, width):
    """a line may end between any two Chinese / Japanese characters, but never
    before a closing mark nor after an opening one"""
    atoms = []
    for a in ATOM_RE.findall(para):
        if atoms and (a in NO_START or atoms[-1][-1] in NO_END) and a[0] != " " and atoms[-1][-1] != " ":
            atoms[-1] += a
        else:
            atoms.append(a)
    out = []
    line = ""
    for a in atoms:
        if dw(line) + dw(a) <= width:
            line += a
            continue
        if line.strip():
            out.append(line.rstrip())
            line = ""
            if a[0] == " ":
                continue
        while dw(a) > width:
            out.append(dcut(a, width))
            a = a[len(out[-1]):]
        line += a if dw(line) + dw(a) <= width else a.lstrip()
    out.append(line)
    return out


def wrap_para(para, width):
    if WIDE_RE.search(para):
        return wrap_wide(para, max(2, width))
    if len(para) <= width:
        return [para]
    out = []
    line = ""
    for word in para.split(" "):
        while len(word) > width:
            if line:
                out.append(line)
                line = ""
            out.append(word[:width])
            word = word[width:]
        if not line:
            line = word
        elif len(line) + 1 + len(word) <= width:
            line += " " + word
        else:
            out.append(line)
            line = word
    out.append(line)
    return out


def wrap(text, width):
    out = []
    for para in fix_text(text).split("\n"):
        out += wrap_para(para, width)
    return out


def wrap_report(line, width):
    """like wrap_para, the spaces at the beginning are kept"""
    if dw(line) <= width:
        return [line]
    text = line.lstrip(" ")
    n = min(len(line) - len(text), width // 2)
    rows = wrap_para(text, width - n)
    return [" " * n + rows[0]] + rows[1:]


def key_pos(label):
    """index of the letter that presses the button: the first one, or for Chinese
    and Japanese the one in brackets at the end: xx(Y)"""
    if len(label) > 3 and label[-1] == ")" and label[-3] == "(" and WIDE_RE.match(label):
        return len(label) - 2
    return 0


class Buttons:
    def __init__(self, labels):
        self.labels = labels           # [(label, code)]
        self.sel = 0
        self.rects = []

    def draw(self, ui, x, y, w, focus=True):
        n = len(self.labels)
        bw = [dw(l) + 4 for l, _ in self.labels]
        gap = max(2, (w - sum(bw)) // (n + 1))
        tot = sum(bw) + gap * (n - 1)
        xx = x + max(0, (w - tot) // 2)
        self.rects = []
        for i, (l, code) in enumerate(self.labels):
            on = focus and i == self.sel
            a = A_BTN_ON if on else A_BTN
            ui.put(xx, y, "<" + " " + l + " " + ">", a)
            k = key_pos(l)
            if not WIDE_RE.match(l[k:k + 1]):
                ui.put(xx + 2 + dw(l[:k]), y, l[k:k + 1], A_BTN_KEY_ON if on else A_BTN_KEY)
            self.rects.append((xx, y, bw[i], code))
            xx += bw[i] + gap

    def hit(self, x, y):
        for i, (bx, by, bw, code) in enumerate(self.rects):
            if y == by and bx <= x < bx + bw:
                return i
        return -1

    def hotkey(self, ch):
        for i, (l, _) in enumerate(self.labels):
            k = key_pos(l)
            if l[k:k + 1].lower() == ch.lower():
                return i
        return -1


class Base:
    """Common window: title, text (scrollable), buttons."""

    def __init__(self, ui, opts, text, h, w):
        self.ui = ui
        self.o = opts
        self.title = opts.get("title", "")
        self.text = text
        self.req_h, self.req_w = h, w
        self.deadline = None
        if opts.get("timeout"):
            try:
                self.deadline = time.time() + int(opts["timeout"])
            except ValueError:
                pass
        self.tscroll = 0

    def need(self, w):
        return None             # rows the content needs (None = keep the requested height)

    def geom(self, min_h=6):
        ui = self.ui
        w = self.req_w if self.req_w > 0 else 76
        w = max(30, min(w, ui.cols - 4))
        h = self.req_h if self.req_h > 0 else 20
        n = self.need(w)
        if n is not None:
            h = min(h, n)       # no big empty windows (easier to read on a CRT)
        h = max(min_h, min(h, ui.rows - 2))
        x = (ui.cols - w) // 2
        y = max(0, (ui.rows - h) // 2 - 1)
        return x, y, w, h

    def run(self):
        ui = self.ui
        while True:
            ui.resized()
            ui.clear_buf()
            self.draw()
            ui.flush()
            to = 0.5
            if self.deadline is not None:
                left = self.deadline - time.time()
                if left <= 0:
                    raise Quit(255)
                to = min(to, left)
            for ev in ui.events(to):
                r = self.handle(ev)
                if r is not None:
                    return r

    def draw_text(self, x, y, w, maxh, lines=None):
        if lines is None:
            lines = wrap(self.text, w)
        self.tlines = len(lines)
        self.tmax = max(0, len(lines) - maxh)
        self.tscroll = max(0, min(self.tscroll, self.tmax))
        for i, l in enumerate(lines[self.tscroll:self.tscroll + maxh]):
            self.ui.put(x, y + i, l, A_WIN, w)
        if self.tscroll > 0:
            self.ui.put(x + w - 5, y, "(-)", A_ARROW)
        if self.tscroll < self.tmax:
            self.ui.put(x + w - 5, y + maxh - 1, "(+)", A_ARROW)
        self.trect = (x, y, w, maxh)

    def scroll_text(self, ev):
        if ev[0] == "key" and ev[1] in ("up", "down", "pgup", "pgdn") and getattr(self, "tmax", 0) > 0:
            d = {"up": -1, "down": 1, "pgup": -5, "pgdn": 5}[ev[1]]
            self.tscroll = max(0, min(self.tmax, self.tscroll + d))
            return True
        if ev[0] == "mouse" and ev[1] == "wheel":
            self.tscroll = max(0, min(getattr(self, "tmax", 0), self.tscroll - ev[2] * 3))
            return True
        return False


class MsgBox(Base):
    def __init__(self, ui, opts, text, h, w, kind):
        Base.__init__(self, ui, opts, text, h, w)
        self.kind = kind
        if kind == "yesno":
            yes, no = opts.get("yes-label", _t("Si") if ui.ascii or TEXTS else "S\u00ec"), opts.get("no-label", _t("No"))
            if WIDE_RE.match(yes) and WIDE_RE.match(no):      # letters that can be typed
                yes, no = yes + "(Y)", no + "(N)"
            self.btn = Buttons([(yes, 0), (no, 1)])
            if opts.get("defaultno"):
                self.btn.sel = 1
        else:
            self.btn = Buttons([(opts.get("ok-label", "OK"), 0)])

    def need(self, w):
        n = len(wrap(self.text, w - 4))
        return n + 2 if self.kind == "infobox" else n + 4

    def draw(self):
        x, y, w, h = self.geom(min_h=3 if self.kind == "infobox" else 6)
        ui = self.ui
        ui.window(x, y, w, h, self.title)
        if self.kind == "infobox":
            self.draw_text(x + 2, y + 1, w - 4, h - 2)
            return
        self.draw_text(x + 2, y + 1, w - 4, h - 4)
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)
        if self.deadline is not None:
            ui.put(x + w - 8, y + h - 1, " %3ds " % max(0, int(self.deadline - time.time() + 0.99)), A_TITLE)

    def handle(self, ev):
        if self.scroll_text(ev):
            return None
        if ev[0] == "key":
            k = ev[1]
            if k == "enter" or k == " ":
                raise Quit(self.btn.labels[self.btn.sel][1])
            if k == "esc":
                raise Quit(255)
            if k in ("left", "btab"):
                self.btn.sel = (self.btn.sel - 1) % len(self.btn.labels)
            elif k in ("right", "tab"):
                self.btn.sel = (self.btn.sel + 1) % len(self.btn.labels)
            elif len(k) == 1:
                i = self.btn.hotkey(k)
                if i >= 0:
                    raise Quit(self.btn.labels[i][1])
        elif ev[0] == "mouse" and ev[1] in ("down", "dbl") and ev[2] == 1:
            i = self.btn.hit(ev[3], ev[4])
            if i >= 0:
                self.btn.sel = i
                raise Quit(self.btn.labels[i][1])
        elif ev[0] == "mouse" and ev[1] == "down" and ev[2] == 3:
            raise Quit(255)
        return None


class ListBox(Base):
    """--menu and --checklist"""

    def __init__(self, ui, opts, text, h, w, lh, items, check):
        Base.__init__(self, ui, opts, text, h, w)
        self.items = items              # [tag, label, on]
        self.check = check
        self.req_lh = lh
        self.sel = 0
        self.top = 0
        self.focus = 0                  # 0 = list, 1 = buttons
        self.clicked = -1               # item chosen by a previous click (a 2nd click confirms it)
        di = opts.get("default-item")
        if di is not None:
            for i, it in enumerate(items):
                if it[0] == di:
                    self.sel = i
        self.btn = Buttons([(opts.get("ok-label", "OK"), 0), (opts.get("cancel-label", _t("Annulla")), 1)])
        # MS_UI_FLAG="tag:language": flag in the top right corner, a click on it chooses that tag
        tag, _, lang = os.environ.get("MS_UI_FLAG", "").partition(":")
        self.flag = (tag, lang) if lang in SMALL_FLAGS and any(it[0] == tag for it in items) else None
        self.flag_rect = None

    def text_lines(self, w):
        if self.flag is None:
            return wrap(self.text, w - 4)
        lines = []                      # beside the flag (3 rows) shorter lines, below it the full width
        for para in fix_text(self.text).split("\n"):
            lines += wrap(para, w - 4 - (SMALL_FLAG_W + 2 if len(lines) < 3 else 0))
        return lines + [""] * (3 - len(lines))

    def need(self, w):
        lh = min(len(self.items), self.req_lh if self.req_lh > 0 else len(self.items))
        return len(self.text_lines(w)) + max(1, lh) + 6

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=8)
        ui.window(x, y, w, h, self.title)
        tl = self.text_lines(w)
        avail = h - 4 - 2                # minus buttons area and list border
        lh = min(len(self.items), self.req_lh if self.req_lh > 0 else len(self.items))
        th = len(tl)
        if th + lh > avail:
            th = max(1, min(th, avail - max(3, min(lh, avail - 1))))
            lh = max(1, avail - th)
        lh = max(1, min(lh, avail - 1)) if avail > 1 else 1
        if self.flag is None:
            self.draw_text(x + 2, y + 1, w - 4, th)
        else:
            if len(tl) <= th:
                self.draw_text(x + 2, y + 1, w - 4, th, tl)
            else:
                self.draw_text(x + 2, y + 1, w - 4 - SMALL_FLAG_W - 2, th)
            self.flag_rect = (x + w - 2 - SMALL_FLAG_W, y + 1, SMALL_FLAG_W, min(3, th))
            draw_flag(ui, self.flag_rect[0], y + 1, SMALL_FLAGS[self.flag[1]][:th])
        lw = w - 4
        ly = y + 1 + th
        ui.box(x + 2, ly, lw, lh + 2, A_BORDER2, A_BORDER)
        tagw = max([dw(it[0]) for it in self.items] + [1])
        if self.check:
            tagw = 0
        self.lh = lh
        self.sel = max(0, min(self.sel, len(self.items) - 1))
        if self.sel < self.top:
            self.top = self.sel
        if self.sel >= self.top + lh:
            self.top = self.sel - lh + 1
        self.rows = []
        for i in range(lh):
            n = self.top + i
            if n >= len(self.items):
                break
            tag, label, on = self.items[n]
            cur = (n == self.sel)
            ya = ly + 1 + i
            ia = A_ITEM_ON if cur and self.focus == 0 else A_ITEM
            ui.fill(x + 3, ya, lw - 2, 1, A_ITEM)
            if self.check:
                mark = "[X]" if on else "[ ]"
                ui.put(x + 4, ya, mark, A_TAG_ON if cur and self.focus == 0 else A_TAG)
                ui.put(x + 8, ya, " " + label + " ", ia, lw - 8)
            else:
                ui.put(x + 4, ya, dleft(tag, tagw), A_TAG_ON if cur and self.focus == 0 else A_TAG)
                ui.put(x + 4 + tagw + 1, ya, " " + label + " ", ia, lw - tagw - 5)
            self.rows.append((ya, n))
        if self.top > 0:
            ui.put(x + lw - 4, ly, "(-)", A_ARROW)
        if self.top + lh < len(self.items):
            ui.put(x + lw - 4, ly + lh + 1, "(+)", A_ARROW)
        self.lrect = (x + 3, ly + 1, lw - 2, lh)
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2, focus=True)

    def result(self):
        if self.check:
            tags = [it[0] for it in self.items if it[2]]
            if self.o.get("separate-output"):
                return "".join(t + "\n" for t in tags)
            return " ".join('"%s"' % t for t in tags)
        return self.items[self.sel][0] if self.items else ""

    def finish(self, code):
        if code == 0:
            raise Quit(0, self.result())
        raise Quit(code)

    def handle(self, ev):
        n = len(self.items)
        if ev[0] == "key":
            k = ev[1]
            if k == "esc":
                raise Quit(255)
            if k == "enter":
                self.finish(self.btn.labels[self.btn.sel][1])
            if k in ("left", "right", "tab", "btab"):
                d = -1 if k in ("left", "btab") else 1
                self.btn.sel = (self.btn.sel + d) % len(self.btn.labels)
            elif k == "up":
                self.sel = max(0, self.sel - 1)
            elif k == "down":
                self.sel = min(n - 1, self.sel + 1)
            elif k == "pgup":
                self.sel = max(0, self.sel - max(1, self.lh - 1))
            elif k == "pgdn":
                self.sel = min(n - 1, self.sel + max(1, self.lh - 1))
            elif k == "home":
                self.sel = 0
            elif k == "end":
                self.sel = n - 1
            elif k == " " and self.check and n:
                self.items[self.sel][2] = not self.items[self.sel][2]
            elif len(k) == 1 and n:
                # like dialog: a key selects the next item whose tag starts with it
                kk = k.lower()
                order = list(range(self.sel + 1, n)) + list(range(0, self.sel + 1))
                key_of = (lambda it: it[1][:1]) if self.check else (lambda it: it[0][:1])
                for i in order:
                    if key_of(self.items[i]).lower() == kk:
                        self.sel = i
                        self.focus = 0
                        break
                else:
                    i = self.btn.hotkey(k)
                    if i >= 0:
                        self.finish(self.btn.labels[i][1])
            return None
        if ev[0] == "mouse":
            kind, b, mx, my = ev[1], ev[2], ev[3], ev[4]
            if kind == "wheel":
                self.sel = max(0, min(n - 1, self.sel - b))
                return None
            if kind in ("down", "dbl") and b == 3:
                raise Quit(255)
            if kind not in ("down", "dbl") or b != 1:
                return None
            i = self.btn.hit(mx, my)
            if i >= 0:
                self.btn.sel = i
                self.finish(self.btn.labels[i][1])
            if self.flag_rect is not None:
                fx, fy, fw, fh = self.flag_rect
                if fx <= mx < fx + fw and fy <= my < fy + fh:
                    raise Quit(0, self.flag[0])
            lx, ly, lw, lh = self.lrect
            if lx <= mx < lx + lw:
                for ya, idx in self.rows:
                    if ya == my:
                        self.focus = 0
                        if self.check:
                            self.sel = idx
                            self.items[idx][2] = not self.items[idx][2]
                        elif kind == "dbl" or idx == self.clicked:
                            self.sel = idx
                            self.finish(0)
                        else:
                            self.sel = idx
                            self.clicked = idx
                        return None
                if my == ly - 1 and self.top > 0:
                    self.sel = max(0, self.top - 1)
                elif my == ly + lh:
                    self.sel = min(n - 1, self.top + lh)
        return None


# Flags drawn with coloured cells only (spaces), so they do not depend on the
# characters of the console font (only the small stars are a "*"). One letter = one cell.
FLAG_COLOURS = {"G": 2, "W": 9, "R": 1, "B": 4, "K": 0, "Y": 10}
BIG_FLAG_W, BIG_FLAG_H, SMALL_FLAG_W = 16, 6, 9
BIG_FLAGS = {
    "it": ["GGGGGWWWWWWRRRRR"] * 6,
    "en": ["WWBBBWRRRRWBBBWW",
           "BBWWBWRRRRWBWWBB",
           "RRRRRRRRRRRRRRRR",
           "RRRRRRRRRRRRRRRR",
           "BBWWBWRRRRWBWWBB",
           "WWBBBWRRRRWBBBWW"],
    "es": ["RRRRRRRRRRRRRRRR"] + ["YYYYYYYYYYYYYYYY"] * 4 + ["RRRRRRRRRRRRRRRR"],
    "fr": ["BBBBBWWWWWWRRRRR"] * 6,
    "de": ["KKKKKKKKKKKKKKKK"] * 2 + ["RRRRRRRRRRRRRRRR"] * 2 + ["YYYYYYYYYYYYYYYY"] * 2,
    "zh": ["RRRRRRRsRRRRRRRR",
           "RRRYYRRRRsRRRRRR",
           "RYYYYYYRRsRRRRRR",
           "RRYYYYRsRRRRRRRR",
           "RRRRRRRRRRRRRRRR",
           "RRRRRRRRRRRRRRRR"],
    "ja": ["WWWWWWWWWWWWWWWW",
           "WWWWWWRRRRWWWWWW",
           "WWWWWRRRRRRWWWWW",
           "WWWWWRRRRRRWWWWW",
           "WWWWWWRRRRWWWWWW",
           "WWWWWWWWWWWWWWWW"],
}
SMALL_FLAGS = {
    "it": ["GGGWWWRRR"] * 3,
    "en": ["WBBWRWBBW", "RRRRRRRRR", "WBBWRWBBW"],
    "es": ["RRRRRRRRR", "YYYYYYYYY", "RRRRRRRRR"],
    "fr": ["BBBWWWRRR"] * 3,
    "de": ["KKKKKKKKK", "RRRRRRRRR", "YYYYYYYYY"],
    "zh": ["RYYRsRRRR", "RRRRRsRRR", "RRRRsRRRR"],
    "ja": ["WWWRRRWWW", "WWRRRRRWW", "WWWRRRWWW"],
}


def draw_flag(ui, x, y, rows):
    for j, row in enumerate(rows):
        for i, c in enumerate(row):
            if c == "s":                            # a small star
                ui.put(x + i, y + j, "*", (3, 1, True))
            else:
                ui.put(x + i, y + j, " ", (0, FLAG_COLOURS[c], False))


class LangMenu(Base):
    """--langmenu: one big flag for each language, three in a row (four when they are many).
    Arrows / number / first letter + Enter, or a click on the flag."""

    CW, CH = BIG_FLAG_W + 2, BIG_FLAG_H + 2         # one flag with its frame

    def __init__(self, ui, opts, text, items):
        Base.__init__(self, ui, opts, text, 24, 76)
        self.items = items              # [(code, name)]
        self.sel = 0
        for i, it in enumerate(items):
            if it[0] == opts.get("default-item"):
                self.sel = i
        self.btn = Buttons([("OK", 0)])
        self.rects = []
        self.per = self.per_row(items)

    @staticmethod
    def per_row(items):
        return 4 if len(items) > 6 else 3

    @classmethod
    def fits(cls, ui, items, text):
        per = cls.per_row(items)
        rows = (len(items) + per - 1) // per
        return (ui.cols >= per * cls.CW + 6 and ui.rows >= rows * cls.CH + len(wrap(text, 72)) + 6
                and all(it[0] in BIG_FLAGS for it in items))

    def need(self, w):
        return (len(self.items) + self.per - 1) // self.per * self.CH + len(wrap(self.text, w - 4)) + 4

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom()
        ui.window(x, y, w, h, self.title)
        lines = wrap(self.text, w - 4)
        for i, l in enumerate(lines):
            ui.put(x + (w - dw(l)) // 2, y + 1 + i, l, A_WIN)
        self.rects = []
        y0 = y + 1 + len(lines)
        for i, (code, name) in enumerate(self.items):
            line, col = divmod(i, self.per)
            n = min(self.per, len(self.items) - line * self.per)
            gap = 2 if self.per == 3 else 0
            fx = x + (w - (n * self.CW + (n - 1) * gap)) // 2 + col * (self.CW + gap)
            fy = y0 + line * self.CH
            on = i == self.sel
            if on:                                  # solid frame: seen well also on a CRT
                ui.fill(fx, fy, self.CW, self.CH, A_BTN_ON)
            draw_flag(ui, fx + 1, fy + 1, BIG_FLAGS[code])
            lab = " %d %s " % (i + 1, name)
            ui.put(fx + (self.CW - dw(lab)) // 2, fy + self.CH - 1, lab, A_BTN_ON if on else A_ITEM)
            self.rects.append((fx, fy, self.CW, self.CH))
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)

    def choose(self):
        raise Quit(0, self.items[self.sel][0])

    def handle(self, ev):
        n = len(self.items)
        if ev[0] == "key":
            k = ev[1]
            if k == "esc":
                raise Quit(255)
            if k in ("enter", " "):
                self.choose()
            if k in ("left", "btab"):
                self.sel = (self.sel - 1) % n
            elif k in ("right", "tab"):
                self.sel = (self.sel + 1) % n
            elif k == "up" and self.sel >= self.per:
                self.sel -= self.per
            elif k == "down" and self.sel // self.per < (n - 1) // self.per:
                self.sel = min(n - 1, self.sel + self.per)
            elif k in ("home", "pgup"):
                self.sel = 0
            elif k in ("end", "pgdn"):
                self.sel = n - 1
            elif len(k) == 1:
                for i, (_, name) in enumerate(self.items):
                    if k == str(i + 1) or name[:1].lower() == k.lower():
                        self.sel = i
                        break
        elif ev[0] == "mouse":
            if ev[1] == "wheel":
                self.sel = max(0, min(n - 1, self.sel - ev[2]))
            elif ev[1] in ("down", "dbl") and ev[2] == 3:
                raise Quit(255)
            elif ev[1] in ("down", "dbl") and ev[2] == 1:
                if self.btn.hit(ev[3], ev[4]) >= 0:
                    self.choose()
                for i, (fx, fy, fw, fh) in enumerate(self.rects):
                    if fx <= ev[3] < fx + fw and fy <= ev[4] < fy + fh:
                        self.sel = i
                        self.choose()
        return None


class TextBox(Base):
    def __init__(self, ui, opts, path, h, w):
        try:
            with open(path, "rb") as f:
                data = f.read(4 * 1024 * 1024)
            txt = data.decode("utf-8", "replace")
        except OSError as e:
            txt = _t("Impossibile leggere %s: %s") % (path, e.strerror)
        txt = txt.replace("\r\n", "\n").expandtabs(8)
        Base.__init__(self, ui, opts, "", h, w)
        self.lines = txt.split("\n")
        if self.lines and self.lines[-1] == "":
            self.lines.pop()
        if os.environ.get("MS_UI_WRAP") == "1":       # reports: long lines on more rows
            self.lines = [r for l in self.lines for r in wrap_report(l, max(26, min(w, ui.cols - 4) - 4))]
        self.top = 0
        self.left = 0
        self.btn = Buttons([(opts.get("exit-label", _t("Esci")), 0)])

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=8)
        ui.window(x, y, w, h, self.title)
        vh = h - 4
        self.vh = vh
        self.tmax = max(0, len(self.lines) - vh)
        self.top = max(0, min(self.top, self.tmax))
        for i, l in enumerate(self.lines[self.top:self.top + vh]):
            ui.put(x + 2, y + 1 + i, dcut(dskip(l, self.left), w - 4), A_WIN)
        pct = 100 if self.tmax == 0 else self.top * 100 // self.tmax
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        ui.put(x + w - 8, y + h - 3, " %3d%% " % pct, A_TITLE)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)

    def handle(self, ev):
        if ev[0] == "key":
            k = ev[1]
            d = {"up": -1, "down": 1, "pgup": -(self.vh - 1), "pgdn": self.vh - 1, " ": self.vh - 1}.get(k)
            if d is not None:
                self.top += d
            elif k == "home" or k == "g":
                self.top = 0
            elif k == "end" or k == "G":
                self.top = self.tmax
            elif k == "left":
                self.left = max(0, self.left - 8)
            elif k == "right":
                self.left += 8
            elif k in ("enter", "esc", "q") or (len(k) == 1 and self.btn.hotkey(k) >= 0):
                raise Quit(0)
        elif ev[0] == "mouse":
            if ev[1] == "wheel":
                self.top -= ev[2] * 3
            elif ev[1] in ("down", "dbl") and ev[2] == 1 and self.btn.hit(ev[3], ev[4]) >= 0:
                raise Quit(0)
            elif ev[1] == "down" and ev[2] == 3:
                raise Quit(0)
        return None


class Gauge(Base):
    def __init__(self, ui, opts, text, h, w, pct):
        Base.__init__(self, ui, opts, text, h, w)
        self.pct = pct
        self.inbuf = b""
        self.block = None
        os.set_blocking(0, False)

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=7)
        ui.window(x, y, w, h, self.title)
        self.draw_text(x + 2, y + 1, w - 4, h - 4)
        bw = w - 8
        bx, by = x + 4, y + h - 2
        ui.box(bx - 1, by - 1, bw + 2, 3, A_BORDER2, A_BORDER) if h >= 7 else None
        fill = bw * self.pct // 100
        lab = "%d%%" % self.pct
        bar = lab.center(bw)
        for i, ch in enumerate(bar):
            ui.put(bx + i, by, ch, A_BAR if i < fill else A_WIN)

    def run(self):
        ui = self.ui
        eof = False
        while not eof:
            ui.resized()
            ui.clear_buf()
            self.draw()
            ui.flush()
            r, _, _ = select.select([0], [], [], 0.2)
            if r:
                try:
                    d = os.read(0, 65536)
                except BlockingIOError:
                    d = b""
                except OSError:
                    d = b""
                    eof = True
                if r and not d:
                    eof = True
                self.inbuf += d
                self.parse()
            ui.events(0)          # keeps the mouse cursor moving
        raise Quit(0)

    def parse(self):
        while b"\n" in self.inbuf:
            line, self.inbuf = self.inbuf.split(b"\n", 1)
            line = line.decode("utf-8", "replace")
            if self.block is not None:
                if line == "XXX":
                    if self.block:
                        try:
                            self.pct = max(0, min(100, int(self.block[0])))
                        except ValueError:
                            pass
                        self.text = "\n".join(self.block[1:])
                    self.block = None
                else:
                    self.block.append(line)
            elif line == "XXX":
                self.block = []
            else:
                try:
                    self.pct = max(0, min(100, int(line.strip())))
                except ValueError:
                    pass


class Form(Base):
    """--mixedform: label ly lx item iy ix flen ilen itype (bit 0 = hidden, bit 1 = read only)"""

    def __init__(self, ui, opts, text, h, w, fh, fields):
        Base.__init__(self, ui, opts, text, h, w)
        self.fields = fields
        self.cur = 0
        self.focus = 0
        for f in fields:
            f["pos"] = len(f["val"])
        labels = [(opts.get("ok-label", "OK"), 0)]
        if opts.get("extra-button"):
            labels.append((opts.get("extra-label", "Extra"), 3))
        labels.append((opts.get("cancel-label", _t("Annulla")), 1))
        self.btn = Buttons(labels)
        self.editable = [i for i, f in enumerate(fields) if not f["type"] & 2]
        if self.editable:
            self.cur = self.editable[0]

    def need(self, w):
        maxfy = max([f["ly"] for f in self.fields] + [f["iy"] for f in self.fields] + [1])
        return len(wrap(self.text, w - 4)) + maxfy + 5

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom(min_h=8)
        ui.window(x, y, w, h, self.title)
        maxfy = max([f["ly"] for f in self.fields] + [f["iy"] for f in self.fields] + [1])
        th = max(1, h - 5 - maxfy)
        self.draw_text(x + 2, y + 1, w - 4, th)
        fy0 = y + 1 + th
        self.frects = []
        for i, f in enumerate(self.fields):
            ui.put(x + 1 + f["lx"], fy0 + f["ly"] - 1, f["label"], A_WIN)
            fx, fyy = x + 1 + f["ix"], fy0 + f["iy"] - 1
            fl = max(1, min(f["flen"], w - 2 - f["ix"]))
            on = (i == self.cur and self.focus == 0)
            a = A_FIELD if on else A_FIELD_OFF
            v = f["val"]
            shown = ("*" * len(v)) if f["type"] & 1 else v
            if f["type"] & 1 and not self.o.get("insecure"):
                shown = ""
            off = max(0, f["pos"] - fl + 1) if on else 0
            ui.put(fx, fyy, dleft(dcut(shown[off:], fl), fl), a)
            if on:
                cx = fx + dw(shown[off:f["pos"]])
                if f["type"] & 1 and not self.o.get("insecure"):
                    cx = fx
                if cx < fx + fl:
                    ch = ui.buf[fyy][cx][0] if 0 <= cx < ui.cols and 0 <= fyy < ui.rows else " "
                    ui.put(cx, fyy, ch, A_TCUR)
                    ui.caret = (cx, fyy)
            self.frects.append((fx, fyy, fl, i))
        ui.put(x + 1, y + h - 3, ui.hl() * (w - 2), A_BORDER2)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2, focus=self.focus == 1)

    def result(self):
        return "".join(f["val"] + "\n" for f in self.fields)

    def press(self, code):
        if code == 0 or code == 3:
            raise Quit(code, self.result())
        raise Quit(code)

    def handle(self, ev):
        f = self.fields[self.cur] if self.fields else None
        if ev[0] == "key":
            k = ev[1]
            if k == "esc":
                raise Quit(255)
            if k == "enter":
                self.press(self.btn.labels[self.btn.sel][1] if self.focus == 1 else 0)
            if k == "tab":
                if self.focus == 0:
                    self.focus = 1
                    self.btn.sel = 0
                elif self.btn.sel < len(self.btn.labels) - 1:
                    self.btn.sel += 1
                else:
                    self.focus = 0
                return None
            if k == "btab":
                self.focus = 1 - self.focus
                return None
            if self.focus == 1:
                if k in ("left", "right"):
                    d = -1 if k == "left" else 1
                    self.btn.sel = (self.btn.sel + d) % len(self.btn.labels)
                elif k in ("up", "down"):
                    self.focus = 0
                return None
            if f is None:
                return None
            if k in ("up", "down"):
                if self.editable:
                    i = self.editable.index(self.cur) if self.cur in self.editable else 0
                    i = (i + (1 if k == "down" else -1)) % len(self.editable)
                    self.cur = self.editable[i]
            elif k == "left":
                f["pos"] = max(0, f["pos"] - 1)
            elif k == "right":
                f["pos"] = min(len(f["val"]), f["pos"] + 1)
            elif k == "home":
                f["pos"] = 0
            elif k == "end":
                f["pos"] = len(f["val"])
            elif k == "bs":
                if f["pos"] > 0:
                    f["val"] = f["val"][:f["pos"] - 1] + f["val"][f["pos"]:]
                    f["pos"] -= 1
            elif k == "del":
                f["val"] = f["val"][:f["pos"]] + f["val"][f["pos"] + 1:]
            elif k == "ctrl-u":
                f["val"] = ""
                f["pos"] = 0
            elif len(k) == 1 and not f["type"] & 2 and len(f["val"]) < f["ilen"]:
                f["val"] = f["val"][:f["pos"]] + k + f["val"][f["pos"]:]
                f["pos"] += 1
            return None
        if ev[0] == "mouse" and ev[1] in ("down", "dbl"):
            if ev[2] == 3:
                raise Quit(255)
            if ev[2] != 1:
                return None
            mx, my = ev[3], ev[4]
            i = self.btn.hit(mx, my)
            if i >= 0:
                self.btn.sel = i
                self.press(self.btn.labels[i][1])
            for fx, fyy, fl, idx in self.frects:
                if my == fyy and fx <= mx < fx + fl and idx in self.editable:
                    self.cur = idx
                    self.focus = 0
                    ff = self.fields[idx]
                    ff["pos"] = min(len(ff["val"]), mx - fx)
        return None


# ----------------------------------------------------------------------------
WIDGETS = ("--msgbox", "--yesno", "--infobox", "--textbox", "--gauge", "--menu", "--checklist", "--mixedform", "--langmenu")
FLAG_OPTS = ("defaultno", "insecure", "separate-output", "extra-button", "no-collapse", "cr-wrap", "clear", "stdout")
VAL_OPTS = ("title", "backtitle", "yes-label", "no-label", "ok-label", "cancel-label", "extra-label",
            "exit-label", "timeout", "default-item", "colors")


def to_int(s, d=0):
    try:
        return int(s)
    except (TypeError, ValueError):
        return d


def parse(argv):
    opts = {}
    i = 0
    widget = None
    while i < len(argv):
        a = argv[i]
        if a in WIDGETS:
            widget = a[2:]
            i += 1
            break
        if a.startswith("--") and a[2:] in FLAG_OPTS:
            opts[a[2:]] = True
            i += 1
        elif a.startswith("--") and a[2:] in VAL_OPTS and i + 1 < len(argv):
            opts[a[2:]] = argv[i + 1]
            i += 2
        else:
            i += 1          # unknown option: ignored
    return opts, widget, argv[i:]


def build(ui, opts, widget, a):
    if widget in ("msgbox", "yesno", "infobox"):
        return MsgBox(ui, opts, a[0] if a else "", to_int(a[1:2] and a[1]), to_int(a[2:3] and a[2]), widget)
    if widget == "textbox":
        return TextBox(ui, opts, a[0] if a else "", to_int(a[1:2] and a[1]), to_int(a[2:3] and a[2]))
    if widget == "gauge":
        return Gauge(ui, opts, a[0] if a else "", to_int(a[1:2] and a[1]), to_int(a[2:3] and a[2]),
                     max(0, min(100, to_int(a[3] if len(a) > 3 else 0))))
    if widget == "menu":
        items = [[a[i], a[i + 1], False] for i in range(4, len(a) - 1, 2)]
        return ListBox(ui, opts, a[0], to_int(a[1]), to_int(a[2]), to_int(a[3]), items, False)
    if widget == "langmenu":
        items = [(a[i], a[i + 1]) for i in range(1, len(a) - 1, 2)]
        if LangMenu.fits(ui, items, a[0]):
            return LangMenu(ui, opts, a[0], items)
        # small screen: plain list, the tag is what the script reads
        return ListBox(ui, opts, a[0], 22, 76, 0, [[c, n, False] for c, n in items], False)
    if widget == "checklist":
        items = [[a[i], a[i + 1], a[i + 2].lower() in ("on", "1", "yes")] for i in range(4, len(a) - 2, 3)]
        return ListBox(ui, opts, a[0], to_int(a[1]), to_int(a[2]), to_int(a[3]), items, True)
    if widget == "mixedform":
        fields = []
        for i in range(4, len(a) - 8, 9):
            fields.append({"label": a[i], "ly": to_int(a[i + 1]), "lx": to_int(a[i + 2]), "val": a[i + 3],
                           "iy": to_int(a[i + 4]), "ix": to_int(a[i + 5]), "flen": to_int(a[i + 6]),
                           "ilen": to_int(a[i + 7]) or 128, "type": to_int(a[i + 8])})
        return Form(ui, opts, a[0], to_int(a[1]), to_int(a[2]), to_int(a[3]), fields)
    return None


def main(argv):
    if argv[:1] == ["--probe"]:
        return probe()
    if argv[:1] == ["--filemanager"]:
        import msfm
        return msfm.main(argv[1:])
    if argv[:1] == ["--edit"] and len(argv) == 2:
        import msed
        return msed.main(argv[1:])
    opts, widget, args = parse(argv)
    if widget is None:
        return 99
    ui = UI(flags=widget == "langmenu" or (widget == "menu" and bool(os.environ.get("MS_UI_FLAG"))))
    code, out = 255, ""

    def on_term(sig, frm):
        signal.signal(signal.SIGTERM, signal.SIG_IGN)   # once is enough: a second one
        signal.signal(signal.SIGHUP, signal.SIG_IGN)    # must not stop the cleaning up
        raise Quit(255)
    signal.signal(signal.SIGTERM, on_term)
    signal.signal(signal.SIGHUP, on_term)
    try:
        w = build(ui, opts, widget, args)
        if w is None:
            code = 99
        elif widget == "infobox":
            ui.clear_buf()
            w.draw()
            ui.flush()
            code = 0
        else:
            w.run()
    except Quit as q:
        code, out = q.code, q.out
    finally:
        ui.close(clear=(widget != "infobox" and opts.get("clear", False)))
    if out:
        sys.stderr.write(out)
        sys.stderr.flush()
    return code


def entry():
    """called by the script; an internal error never reaches stderr (that is the result channel)"""
    try:
        code = main(sys.argv[1:])
    except Exception:
        import traceback
        log = os.environ.get("MS_UI_LOG", "")
        if log:
            try:
                with open(log, "a") as f:
                    f.write("msui: internal error\n" + traceback.format_exc())
            except OSError:
                pass
        code = 99
    sys.exit(code)


if __name__ == "__main__":
    entry()
PYUIEOF
read -r -d '' MS_PY_FM <<'PYFMEOF'
# msfm: "Gestione risorse" - two panel file manager for MiSTer.
# Left panel: micro SD, right panel: one USB device at a time (any panel can
# switch device). Copy / cut / paste / delete / rename / new folder, text
# viewer and editor, USB format. Every copy, move, delete and format is
# confirmed with OK first. Mouse (msui) and keyboard.
import os

import time
import stat
import errno
import hashlib

import msui
from msui import Quit, MsgBox, ListBox, Form, TextBox, Buttons, wrap, _t, dw, dcut, dskip, dleft, dright

A_PANEL = (7, 4, False)
A_PANEL_HDR = (3, 4, True)
A_PANEL_DIR = (7, 4, True)
A_PANEL_SEL = (0, 6, False)
A_PANEL_SEL_OFF = (0, 7, False)
A_MARK = (3, 4, True)
A_STATUS = (0, 6, False)
A_KEYS = (0, 6, False)
A_TOP = (0, 7, False)
A_TOP_HI = (4, 7, True)

CHUNK = 1024 * 1024
TMP_PREFIX = ".msfm_tmp_"
FAT_MAX = 4 * 1024 * 1024 * 1024 - 1
# MiSTer system files on the SD: deleting / moving them needs a second confirmation
SYSTEM_NAMES = {"linux", "mister", "menu.rbf", "mister.ini", "boot.rbf", "scripts", "config", "saves"}

ERRS = {
    errno.ENOSPC: _t("spazio esaurito sulla destinazione"),
    errno.EACCES: _t("permesso negato"),
    errno.EPERM: _t("operazione non permessa"),
    errno.EROFS: _t("disco in sola lettura"),
    errno.EIO: _t("errore di lettura/scrittura (disco rovinato o staccato?)"),
    errno.ENOENT: _t("file o cartella non trovato"),
    errno.EEXIST: _t("esiste gia'"),
    errno.ENAMETOOLONG: _t("nome troppo lungo"),
    errno.EINVAL: _t("nome non valido per questo disco (caratteri come : * ? \" < > | non sono ammessi su FAT/exFAT)"),
    errno.ENOTEMPTY: _t("cartella non vuota"),
    errno.EXDEV: _t("dischi diversi"),
    errno.EBUSY: _t("in uso"),
    errno.EFBIG: _t("file troppo grande per questo disco (FAT32: massimo 4 GB per file)"),
}


def errtext(e):
    if isinstance(e, OSError):
        return ERRS.get(e.errno, e.strerror or str(e))
    return str(e)


def human(n):
    n = float(n)
    for u in ("B", "K", "M", "G", "T"):
        if n < 1024 or u == "T":
            if u == "B":
                return "%d B" % n
            return ("%.1f %s" if n < 10 else "%.0f %s") % (n, u)
        n /= 1024.0
    return "?"


def env_path(name, default):
    return os.environ.get(name, default)


# ----------------------------------------------------------------------------
# devices
def read_mounts():
    res = []
    try:
        with open(env_path("MS_MOUNTS_FILE", "/proc/mounts")) as f:
            for line in f:
                p = line.split()
                if len(p) >= 3:
                    res.append((p[0], p[1].replace("\\040", " "), p[2]))
    except OSError:
        pass
    return res


def devices():
    """-> [(label, root, source_device, fstype)] : SD first, then each USB mount (a disk mounted twice once)"""
    base = env_path("MS_BASE", "/media/fat")
    media = env_path("MS_MEDIA", "/media")
    mounts = read_mounts()
    fs_of = {}
    for src, mp, fs in mounts:
        fs_of.setdefault(mp, (src, fs))
    sd_src, sd_fs = fs_of.get(base, ("", ""))
    res = [(_t("SD interna"), base, sd_src, sd_fs)]
    seen = set()
    usb = []
    for src, mp, fs in mounts:
        if not mp.startswith(media + "/usb"):
            continue
        n = mp[len(media) + 4:]
        if not n.isdigit() or src in seen or not os.path.isdir(mp):
            continue
        seen.add(src)
        usb.append((int(n), "USB %s" % n, mp, src, fs))
    for _, label, mp, src, fs in sorted(usb):
        res.append((label, mp, src, fs))
    return res


def fs_type(path):
    """fstype of the mount holding path"""
    best, fs = "", ""
    rp = os.path.realpath(path)
    for _, mp, t in read_mounts():
        rmp = os.path.realpath(mp)
        if (rp == rmp or rp.startswith(rmp.rstrip("/") + "/")) and len(rmp) > len(best):
            best, fs = rmp, t
    return fs


def free_space(path):
    try:
        st = os.statvfs(path)
        return st.f_bavail * st.f_frsize
    except OSError:
        return -1


def is_text_file(path):
    """True for a text file (any extension or none): no NUL bytes, valid utf-8 or latin-1 text"""
    try:
        with open(path, "rb") as f:
            data = f.read(65536)
    except OSError:
        return False
    if b"\0" in data:
        return False
    bad = sum(1 for b in data if b < 32 and b not in (9, 10, 12, 13, 27))
    return bad == 0 or bad * 100 < len(data) // 100


# ----------------------------------------------------------------------------
class Entry:
    __slots__ = ("name", "isdir", "size", "mtime", "islink")

    def __init__(self, name, isdir, size, mtime, islink):
        self.name, self.isdir, self.size, self.mtime, self.islink = name, isdir, size, mtime, islink


class Panel:
    def __init__(self, root, label):
        self.set_root(root, label)

    def set_root(self, root, label):
        self.root = os.path.realpath(root)
        self.label = label
        self.cwd = self.root
        self.cur = 0
        self.top = 0
        self.marked = set()
        self.reload()

    def inside(self, p):
        rp = os.path.realpath(p)
        return rp == self.root or rp.startswith(self.root.rstrip("/") + "/")

    def reload(self, keep=None):
        ents = []
        err = ""
        try:
            names = os.listdir(self.cwd)
        except OSError as e:
            names = []
            err = errtext(e)
        for n in names:
            if n.startswith(TMP_PREFIX):
                continue
            p = os.path.join(self.cwd, n)
            try:
                lst = os.lstat(p)
            except OSError:
                continue
            islink = stat.S_ISLNK(lst.st_mode)
            isdir = stat.S_ISDIR(lst.st_mode)
            ents.append(Entry(n, isdir, 0 if isdir else lst.st_size, lst.st_mtime, islink))
        ents.sort(key=lambda e: (not e.isdir, e.name.lower()))
        if self.cwd != self.root:
            ents.insert(0, Entry("..", True, 0, 0, False))
        self.ents = ents
        self.err = err
        self.marked = set(n for n in self.marked if any(e.name == n for e in ents))
        if keep is not None:
            for i, e in enumerate(ents):
                if e.name == keep:
                    self.cur = i
        self.cur = max(0, min(self.cur, len(ents) - 1))

    def current(self):
        return self.ents[self.cur] if self.ents else None

    def chdir(self, path, keep=None):
        if not self.inside(path) or not os.path.isdir(path):
            return False
        try:
            os.listdir(path)
        except OSError:
            return False
        self.cwd = os.path.realpath(path)
        self.cur = 0
        self.top = 0
        self.marked = set()
        self.reload(keep)
        return True

    def up(self):
        if self.cwd == self.root:
            return
        old = os.path.basename(self.cwd)
        self.chdir(os.path.dirname(self.cwd), keep=old)

    def selection(self):
        """names of the marked entries, or of the entry under the cursor"""
        if self.marked:
            return [e.name for e in self.ents if e.name in self.marked]
        e = self.current()
        if e is None or e.name == "..":
            return []
        return [e.name]

    def shown_path(self):
        rel = os.path.relpath(self.cwd, self.root)
        return self.label + ":" + ("/" if rel == "." else "/" + rel)


# ----------------------------------------------------------------------------
class Stop(Exception):
    pass


class Progress:
    """progress window drawn over the file manager; Esc / Interrompi stops after the current file"""

    def __init__(self, fm, title):
        self.fm = fm
        self.title = title
        self.text = ""
        self.pct = 0
        self.stop = False
        self.last = 0
        self.btn = Buttons([(_t("Interrompi"), 1)])

    def update(self, pct, text, force=False):
        self.pct = max(0, min(100, int(pct)))
        self.text = text
        now = time.time()
        if not force and now - self.last < 0.15:
            self.poll()
            return
        self.last = now
        ui = self.fm.ui
        ui.resized()
        ui.clear_buf()
        w = min(76, ui.cols - 4)
        h = 9
        x = (ui.cols - w) // 2
        y = (ui.rows - h) // 2
        ui.window(x, y, w, h, self.title)
        for i, l in enumerate(wrap(self.text, w - 4)[:3]):
            ui.put(x + 2, y + 1 + i, l, msui.A_WIN, w - 4)
        bw = w - 8
        fill = bw * self.pct // 100
        bar = ("%d%%" % self.pct).center(bw)
        for i, ch in enumerate(bar):
            ui.put(x + 4 + i, y + 5, ch, msui.A_BAR if i < fill else msui.A_WIN)
        self.btn.draw(ui, x + 1, y + h - 2, w - 2)
        ui.flush()
        self.poll()

    def poll(self):
        for ev in self.fm.ui.events(0):
            if ev[0] == "key" and ev[1] in ("esc", "enter"):
                self.stop = True
            elif ev[0] == "mouse" and ev[1] in ("down", "dbl") and ev[2] == 1 and self.btn.hit(ev[3], ev[4]) >= 0:
                self.stop = True
        if self.stop:
            raise Stop()


class FileManager:
    KEYS = [("1", _t("Aiuto")), ("2", _t("Disco")), ("3", _t("Vedi")), ("4", _t("Modif.")), ("5", _t("Copia")),
            ("6", _t("Sposta")), ("7", _t("Crea")), ("8", _t("Elimina")), ("9", _t("Menu")), ("10", _t("Esci"))]

    def __init__(self, ui):
        self.ui = ui
        os.chdir("/")                    # never keep a USB device busy
        devs = devices()
        sd = devs[0]
        right = devs[1] if len(devs) > 1 else devs[0]
        self.left = Panel(sd[1], sd[0])
        self.right = Panel(right[1], right[0])
        self.active = 0 if len(devs) > 1 else 0
        self.clip = None                 # ("copy"|"cut", [abs paths])
        self.msg = "" if len(devs) > 1 else _t("Nessuna chiavetta USB: a destra c'e' la SD. F2 = scegli disco.")
        self.keyrects = []
        self.prects = []

    # ---- helpers
    def panels(self):
        return (self.left, self.right)

    def act(self):
        return self.panels()[self.active]

    def other(self):
        return self.panels()[1 - self.active]

    def modal(self, w):
        self.ui.bg = self.draw
        try:
            w.run()
            return 0, ""
        except Quit as q:
            return q.code, q.out
        finally:
            self.ui.bg = None

    def ask(self, title, text, defaultno=True, yes="OK", no=_t("Annulla")):
        o = {"title": title, "yes-label": yes, "no-label": no}
        if defaultno:
            o["defaultno"] = True
        return self.modal(MsgBox(self.ui, o, text, 22, 74, "yesno"))[0] == 0

    def info(self, title, text):
        self.modal(MsgBox(self.ui, {"title": title}, text, 22, 74, "msgbox"))

    def menu(self, title, text, items, default=None):
        o = {"title": title}
        if default is not None:
            o["default-item"] = default
        rc, out = self.modal(ListBox(self.ui, o, text, 22, 70, 14, [[t, l, False] for t, l in items], False))
        return out if rc == 0 else None

    def input(self, title, text, label, value, maxlen=255):
        f = [{"label": label, "ly": 1, "lx": 1, "val": value, "iy": 1, "ix": dw(label) + 2,
              "flen": 62 - dw(label), "ilen": maxlen, "type": 0}]
        rc, out = self.modal(Form(self.ui, {"title": title}, text, 12, 72, 1, f))
        if rc != 0:
            return None
        return out[:-1] if out.endswith("\n") else out

    # ---- drawing
    def draw(self):
        ui = self.ui
        cols, rows = ui.cols, ui.rows
        ui.fill(0, 0, cols, rows, A_PANEL)
        ui.fill(0, 0, cols, 1, A_TOP)
        ui.put(1, 0, _t("Gestione risorse"), A_TOP_HI)
        ui.put(max(19, dw(_t("Gestione risorse")) + 3), 0, _t("tasto destro = menu   doppio clic = apri   Tab = pannello"), A_TOP, cols - 20)
        pw = cols // 2
        ph = rows - 4
        self.prects = []
        for i, p in enumerate(self.panels()):
            self.draw_panel(p, i * pw, 1, pw if i == 0 else cols - pw, ph, i == self.active)
        # status line
        p = self.act()
        sel = [e for e in p.ents if e.name in p.marked]
        if sel:
            st = _t("Selezionati: %d (%s)") % (len(sel), human(sum(e.size for e in sel)))
        else:
            e = p.current()
            st = "" if e is None else ("%s  %s" % (e.name, _t("<CARTELLA>") if e.isdir else human(e.size)))
        fr = free_space(p.cwd)
        st += _t("   Libero: %s") % (human(fr) if fr >= 0 else "?")
        if self.clip:
            st += _t("   Appunti: %d da %s") % (len(self.clip[1]), _t("copiare") if self.clip[0] == "copy" else _t("spostare"))
        ui.fill(0, rows - 3, cols, 1, A_STATUS)
        ui.put(1, rows - 3, st, A_STATUS, cols - 2)
        ui.fill(0, rows - 2, cols, 1, A_PANEL)
        if self.msg:
            ui.put(1, rows - 2, self.msg, (3, 4, True), cols - 2)
        # function keys (clickable)
        self.keyrects = msui.draw_keybar(ui, self.KEYS, rows - 1, A_KEYS)

    def draw_panel(self, p, x, y, w, h, active):
        ui = self.ui
        ui.fill(x, y, w, h, A_PANEL)
        ui.box(x, y, w, h, (7, 4, True), (7, 4, True))
        t = " " + p.shown_path() + " "
        if dw(t) > w - 4:
            t = " ..." + dskip(t, dw(t) - (w - 8))
        ui.put(x + 2, y, t, A_PANEL_SEL if active else A_PANEL_HDR, w - 4)
        inner = w - 2
        sizew, datew = 7, 8
        namew = inner - sizew - datew - 3
        ui.put(x + 1, y + 1, dleft(_t(" Nome"), namew + 1) + dright(_t("Dimens."), sizew) + dleft(_t("  Data"), datew + 2), A_PANEL_HDR, inner)
        lh = h - 3
        p.lh = lh
        if p.cur < p.top:
            p.top = p.cur
        if p.cur >= p.top + lh:
            p.top = p.cur - lh + 1
        rows = []
        for i in range(lh):
            n = p.top + i
            yy = y + 2 + i
            if n >= len(p.ents):
                break
            e = p.ents[n]
            cur = (n == p.cur)
            if cur:
                a = A_PANEL_SEL if active else A_PANEL_SEL_OFF
            else:
                a = A_PANEL_DIR if e.isdir else A_PANEL
            mark = e.name in p.marked
            ui.fill(x + 1, yy, inner, 1, a)
            ui.put(x + 1, yy, "*" if mark else " ", (1, a[1], True) if cur else A_MARK)
            name = ("/" + e.name) if e.isdir and e.name != ".." else e.name
            if e.islink:
                name = "@" + name
            if dw(name) > namew:
                name = dcut(name, namew - 1) + "~"
            ui.put(x + 2, yy, name, (3, a[1], True) if mark and not cur else a, namew)
            if e.name == "..":
                sz = "<SU>"
            elif e.isdir:
                sz = "<DIR>"
            else:
                sz = human(e.size)
            ui.put(x + 2 + namew, yy, sz.rjust(sizew), a)
            if e.mtime:
                ui.put(x + 3 + namew + sizew, yy, time.strftime("%d/%m/%y", time.localtime(e.mtime)), a)
            rows.append((yy, n))
        if p.err:
            ui.put(x + 2, y + 2, _t("Errore: %s") % p.err, (1, 7, True), inner - 2)
        if p.top > 0:
            ui.put(x + w - 5, y + 1, "(-)", (2, 4, True))
        if p.top + lh < len(p.ents):
            ui.put(x + w - 5, y + h - 1, "(+)", (2, 4, True))
        self.prects.append((x, y, w, h, rows))

    # ---- main loop
    def run(self):
        ui = self.ui
        while True:
            ui.resized()
            ui.clear_buf()
            self.draw()
            ui.flush()
            for ev in ui.events(1.0):
                if self.handle(ev) == "quit":
                    return
            # devices plugged / unplugged: follow them
            self.check_devices()

    def check_devices(self):
        roots = [d[1] for d in devices()]
        for p in self.panels():
            if os.path.realpath(p.root) not in [os.path.realpath(r) for r in roots]:
                sd = devices()[0]
                p.set_root(sd[1], sd[0])
                self.msg = _t("Il disco del pannello e' stato scollegato: torno alla SD.")
            elif not os.path.isdir(p.cwd):
                p.chdir(p.root)

    def handle(self, ev):
        p = self.act()
        if ev[0] == "key":
            self.msg = ""
            k = ev[1]
            n = len(p.ents)
            if k in ("f10", "esc"):
                return "quit"
            elif k == "tab":
                self.active = 1 - self.active
            elif k == "up":
                p.cur = max(0, p.cur - 1)
            elif k == "down":
                p.cur = min(n - 1, p.cur + 1)
            elif k == "pgup":
                p.cur = max(0, p.cur - max(1, p.lh - 1))
            elif k == "pgdn":
                p.cur = min(n - 1, p.cur + max(1, p.lh - 1))
            elif k == "home":
                p.cur = 0
            elif k == "end":
                p.cur = n - 1
            elif k == "left" and self.active == 1:
                self.active = 0
            elif k == "right" and self.active == 0:
                self.active = 1
            elif k == "enter":
                self.open_entry(p)
            elif k == "bs":
                p.up()
            elif k in (" ", "ins"):
                self.toggle_mark(p)
                p.cur = min(n - 1, p.cur + 1)
            elif k == "+":
                p.marked = set(e.name for e in p.ents if e.name != "..")
            elif k == "-":
                p.marked = set()
            elif k == "*":
                p.marked = set(e.name for e in p.ents if e.name != ".." and e.name not in p.marked)
            elif k in ("f1", "?"):
                self.help()
            elif k == "f2":
                self.choose_device()
            elif k == "f3":
                self.view()
            elif k == "f4":
                self.edit()
            elif k == "f5":
                self.transfer("copy", [os.path.join(p.cwd, s) for s in p.selection()], self.other().cwd)
            elif k == "f6":
                self.transfer("cut", [os.path.join(p.cwd, s) for s in p.selection()], self.other().cwd)
            elif k == "f7":
                self.mkdir()
            elif k in ("f8", "del"):
                self.delete()
            elif k == "f9":
                self.context_menu()
            elif k == "ctrl-r":
                for q in self.panels():
                    q.reload(q.current().name if q.current() else None)
            elif len(k) == 1 and k.isprintable():
                kk = k.lower()     # jump to the next name starting with that letter
                order = list(range(p.cur + 1, n)) + list(range(0, p.cur + 1))
                for i in order:
                    if p.ents[i].name.lower().startswith(kk):
                        p.cur = i
                        break
            return None
        if ev[0] == "mouse":
            kind, b, mx, my = ev[1], ev[2], ev[3], ev[4]
            if kind == "wheel":
                for i, (x, y, w, h, rows) in enumerate(self.prects):
                    if x <= mx < x + w:
                        q = self.panels()[i]
                        q.cur = max(0, min(len(q.ents) - 1, q.cur - b * 3))
                return None
            if kind not in ("down", "dbl"):
                return None
            self.msg = ""
            if my == self.ui.rows - 1 and b == 1:
                for x, kw, key in self.keyrects:
                    if x <= mx < x + kw:
                        return self.handle(("key", key))
                return None
            for i, (x, y, w, h, rows) in enumerate(self.prects):
                if not (x <= mx < x + w and y <= my < y + h):
                    continue
                self.active = i
                q = self.panels()[i]
                for yy, n in rows:
                    if yy == my:
                        if b == 1 and mx == x + 1 and q.ents[n].name != "..":
                            q.cur = n
                            self.toggle_mark(q)          # click on the mark column
                            return None
                        q.cur = n
                        if b == 1 and kind == "dbl":
                            self.open_entry(q)
                        elif b == 3:
                            self.context_menu()
                        return None
                if b == 3:
                    self.context_menu()
                elif my == y and b == 1:
                    self.choose_device()
                return None
        return None

    def toggle_mark(self, p):
        e = p.current()
        if e is None or e.name == "..":
            return
        if e.name in p.marked:
            p.marked.discard(e.name)
        else:
            p.marked.add(e.name)

    def open_entry(self, p):
        e = p.current()
        if e is None:
            return
        if e.name == "..":
            p.up()
        elif e.isdir and not e.islink:
            if not p.chdir(os.path.join(p.cwd, e.name)):
                self.msg = _t("Impossibile aprire la cartella.")
        else:
            path = os.path.join(p.cwd, e.name)
            if e.islink:
                self.info(_t("Collegamento"), _t("%s e' un collegamento simbolico: non viene aperto.") % e.name)
            elif is_text_file(path):
                self.edit()
            else:
                self.info(_t("File"), _t("%s\n\nDimensione: %s\nNon e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo.") % (e.name, human(e.size)))

    def help(self):
        self.info(_t("Gestione risorse: aiuto"), (
            _t("MOUSE: clic = scegli, doppio clic = apri, tasto destro = menu\n"
            "(Copia, Taglia, Incolla, Elimina, Rinomina...), clic sulla colonna\n"
            "a sinistra del nome = seleziona, rotella = scorri (premerla non fa nulla),\n"
            "clic sul titolo del pannello = cambia disco.\n\n"
            "TASTIERA: frecce, Invio = apri, Backspace = cartella sopra,\n"
            "Tab = altro pannello, Spazio/Ins = seleziona, + tutto, - niente,\n"
            "* inverti, lettera = vai al nome.\n"
            "F2 disco  F3 vedi  F4 modifica testo  F5 copia nell'altro pannello\n"
            "F6 sposta nell'altro pannello  F7 nuova cartella  F8 elimina\n"
            "F9 menu  F10/Esc esci.\n\n"
            "Ogni copia, spostamento, cancellazione e formattazione chiede OK.\n"
            "Le copie vengono rilette e confrontate con l'originale; spostando\n"
            "su un altro disco l'originale si cancella solo a copia verificata.")))

    # ---- device choice
    def choose_device(self):
        p = self.act()
        items = []
        devs = devices()
        for i, (label, root, src, fs) in enumerate(devs):
            fr = free_space(root)
            items.append((str(i + 1), _t("%-10s %-14s %-6s libero %s").replace("%-10s", "%s", 1) % (dleft(label, 10), root, fs or "?", human(fr) if fr >= 0 else "?")))
        items.append(("F", _t("Formatta una chiavetta / disco USB...")))
        c = self.menu(_t("Scegli il disco"), _t("Disco da mostrare nel pannello %s:") % (_t("sinistro") if self.active == 0 else _t("destro")), items)
        if c is None:
            return
        if c == "F":
            self.format_menu()
            return
        d = devs[int(c) - 1]
        p.set_root(d[1], d[0])

    # ---- context menu
    def context_menu(self):
        p = self.act()
        e = p.current()
        sel = p.selection()
        items = []
        if sel:
            items += [("c", _t("Copia (%d)") % len(sel)), ("x", _t("Taglia (%d)") % len(sel))]
        if self.clip:
            items.append(("v", _t("Incolla qui (%d da %s)") % (len(self.clip[1]), _t("copiare") if self.clip[0] == "copy" else _t("spostare"))))
        if sel:
            items.append(("5", _t("Copia nell'altro pannello (F5)")))
            items.append(("6", _t("Sposta nell'altro pannello (F6)")))
            items.append(("d", _t("Elimina (%d)") % len(sel)))
        if e is not None and e.name != "..":
            items.append(("r", _t("Rinomina")))
            if not e.isdir:
                items.append(("e", _t("Modifica come testo (F4)")))
                items.append(("w", _t("Vedi (F3)")))
        items += [("n", _t("Nuova cartella (F7)")), ("t", _t("Nuovo file di testo")),
                  ("a", _t("Seleziona tutto")), ("u", _t("Deseleziona tutto"))]
        if self.clip:
            items.append(("z", _t("Svuota appunti")))
        items.append(("k", _t("Cambia disco (F2) / Formatta USB")))
        c = self.menu(_t("Menu"), p.shown_path(), items)
        if c is None:
            return
        paths = [os.path.join(p.cwd, s) for s in sel]
        if c == "c":
            self.clip = ("copy", paths)
            self.msg = _t("Copiati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla.") % len(paths)
        elif c == "x":
            self.clip = ("cut", paths)
            self.msg = _t("Tagliati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla.") % len(paths)
        elif c == "v":
            mode, src = self.clip
            if self.transfer(mode, src, p.cwd) and mode == "cut":
                self.clip = None
        elif c == "5":
            self.transfer("copy", paths, self.other().cwd)
        elif c == "6":
            self.transfer("cut", paths, self.other().cwd)
        elif c == "d":
            self.delete()
        elif c == "r":
            self.rename()
        elif c == "e":
            self.edit()
        elif c == "w":
            self.view()
        elif c == "n":
            self.mkdir()
        elif c == "t":
            self.new_text()
        elif c == "a":
            p.marked = set(x.name for x in p.ents if x.name != "..")
        elif c == "u":
            p.marked = set()
        elif c == "z":
            self.clip = None
        elif c == "k":
            self.choose_device()

    # ---- simple operations
    def valid_name(self, name):
        if not name or name in (".", "..") or "/" in name or "\0" in name:
            return False
        return len(name.encode("utf-8")) <= 255

    def mkdir(self):
        p = self.act()
        name = self.input(_t("Nuova cartella"), _t("Cartella dentro %s") % p.shown_path(), _t("Nome:"), "")
        if name is None:
            return
        name = name.strip()
        if not self.valid_name(name):
            self.info(_t("Nuova cartella"), _t("Nome non valido."))
            return
        try:
            os.mkdir(os.path.join(p.cwd, name))
            os.sync()
            p.reload(name)
        except OSError as e:
            self.info(_t("Nuova cartella"), _t("Impossibile creare %s:\n%s") % (name, errtext(e)))

    def new_text(self):
        p = self.act()
        name = self.input(_t("Nuovo file di testo"), _t("File dentro %s (qualsiasi estensione, anche nessuna)") % p.shown_path(), _t("Nome:"), _t("nuovo.txt"))
        if name is None:
            return
        name = name.strip()
        if not self.valid_name(name):
            self.info(_t("Nuovo file"), _t("Nome non valido."))
            return
        path = os.path.join(p.cwd, name)
        if os.path.lexists(path):
            self.info(_t("Nuovo file"), _t("%s esiste gia'.") % name)
            return
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o644)
            os.close(fd)
            os.sync()
        except OSError as e:
            self.info(_t("Nuovo file"), _t("Impossibile creare %s:\n%s") % (name, errtext(e)))
            return
        p.reload(name)
        self.edit()

    def rename(self):
        p = self.act()
        e = p.current()
        if e is None or e.name == "..":
            return
        new = self.input(_t("Rinomina"), _t("Nuovo nome per %s") % e.name, _t("Nome:"), e.name)
        if new is None or new == e.name:
            return
        new = new.strip()
        if not self.valid_name(new):
            self.info(_t("Rinomina"), _t("Nome non valido."))
            return
        dst = os.path.join(p.cwd, new)
        if os.path.lexists(dst) and new.lower() != e.name.lower():
            self.info(_t("Rinomina"), _t("%s esiste gia': scegli un altro nome.") % new)
            return
        if not self.system_ok([os.path.join(p.cwd, e.name)], _t("rinominare")):
            return
        try:
            os.rename(os.path.join(p.cwd, e.name), dst)
            os.sync()
            p.reload(new)
        except OSError as ex:
            self.info(_t("Rinomina"), _t("Impossibile rinominare:\n%s") % errtext(ex))

    def view(self):
        p = self.act()
        e = p.current()
        if e is None or e.isdir:
            return
        path = os.path.join(p.cwd, e.name)
        if not is_text_file(path):
            self.info(_t("Vedi"), _t("%s non e' un file di testo.") % e.name)
            return
        self.modal(TextBox(self.ui, {"title": e.name}, path, self.ui.rows - 2, self.ui.cols - 4))

    def edit(self):
        p = self.act()
        e = p.current()
        if e is None or e.isdir or e.name == "..":
            return
        path = os.path.join(p.cwd, e.name)
        if e.islink:
            self.info(_t("Modifica"), _t("%s e' un collegamento: non viene modificato.") % e.name)
            return
        if not is_text_file(path):
            self.info(_t("Modifica"), _t("%s non e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo.") % e.name)
            return
        if e.size > 2 * 1024 * 1024:
            self.info(_t("Modifica"), _t("%s e' troppo grande per l'editor (massimo 2 MB).") % e.name)
            return
        import msed
        self.ui.bg = None
        msed.Editor(self.ui, path).run()
        p.reload(e.name)

    # ---- system files on the SD
    def system_ok(self, paths, what):
        base = os.path.realpath(env_path("MS_BASE", "/media/fat"))
        sysf = [x for x in paths if os.path.dirname(os.path.realpath(x)) == base and os.path.basename(x).lower() in SYSTEM_NAMES]
        if not sysf:
            return True
        return self.ask(_t("ATTENZIONE: file di sistema"),
                        _t("Stai per %s file di sistema della MiSTer:\n%s\n\nSenza questi file la MiSTer puo' non avviarsi o perdere le impostazioni.\nSei proprio sicuro?") % (what, "\n".join(os.path.basename(x) for x in sysf)))

    # ---- plan of a copy / move
    def scan(self, paths):
        """-> (files [(src, rel, size)], dirs [(src, rel)], links [src], total bytes)"""
        files, dirs, links = [], [], []
        total = 0
        for src in paths:
            base = os.path.dirname(src.rstrip("/"))
            try:
                st = os.lstat(src)
            except OSError:
                continue
            if stat.S_ISLNK(st.st_mode):
                links.append(src)
            elif stat.S_ISDIR(st.st_mode):
                dirs.append((src, os.path.relpath(src, base)))
                for dp, dn, fn in os.walk(src):
                    keep = []
                    for d in sorted(dn):
                        full = os.path.join(dp, d)
                        if os.path.islink(full):
                            links.append(full)
                        else:
                            keep.append(d)
                            dirs.append((full, os.path.relpath(full, base)))
                    dn[:] = keep
                    for f in sorted(fn):
                        full = os.path.join(dp, f)
                        try:
                            fst = os.lstat(full)
                        except OSError:
                            continue
                        if stat.S_ISLNK(fst.st_mode):
                            links.append(full)
                        elif stat.S_ISREG(fst.st_mode) and not f.startswith(TMP_PREFIX):
                            files.append((full, os.path.relpath(full, base), fst.st_size))
                            total += fst.st_size
            elif stat.S_ISREG(st.st_mode):
                files.append((src, os.path.basename(src), st.st_size))
                total += st.st_size
        return files, dirs, links, total

    def transfer(self, mode, paths, dest):
        """copy / move paths into dest, with every check. True when done (even partially)."""
        verb = _t("Copia") if mode == "copy" else _t("Sposta")
        paths = [x for x in paths if os.path.lexists(x)]
        if not paths:
            self.info(verb, _t("Niente da %s: seleziona prima uno o piu' file.") % (_t("copiare") if mode == "copy" else _t("spostare")))
            return False
        dest = os.path.realpath(dest)
        for src in paths:
            rs = os.path.realpath(src)
            if os.path.isdir(rs) and (dest == rs or dest.startswith(rs + "/")):
                self.info(verb, _t("Non puoi mettere la cartella %s dentro se stessa.") % os.path.basename(src))
                return False
        same_dir = all(os.path.realpath(os.path.dirname(x.rstrip("/"))) == dest for x in paths)
        if same_dir and mode == "cut":
            self.info(verb, _t("Origine e destinazione sono la stessa cartella: niente da spostare."))
            return False
        if mode == "cut" and not self.system_ok(paths, _t("spostare")):
            return False
        files, dirs, links, total = self.scan(paths)
        fr = free_space(dest)
        try:
            same_fs = all(os.stat(x).st_dev == os.stat(dest).st_dev for x in paths)
        except OSError:
            same_fs = False
        need = 0 if (mode == "cut" and same_fs) else total
        dfs = fs_type(dest)
        big = [f for f in files if f[2] > FAT_MAX] if dfs in ("vfat", "msdos", "fat") else []
        txt = _t("%s:\n  %d file, %d cartelle, %s\nda:  %s\na:   %s\n\nSpazio libero sulla destinazione: %s") % (
            _t("Copia") if mode == "copy" else _t("Spostamento"), len(files), len(dirs), human(total),
            os.path.dirname(paths[0].rstrip("/")), dest, human(fr) if fr >= 0 else "?")
        if mode == "cut" and not same_fs:
            txt += _t("\nGli originali vengono cancellati solo dopo la copia verificata.")
        if same_dir:
            txt += _t("\nStessa cartella: le copie avranno il nome \"... - copia\".")
        if links:
            txt += _t("\n%d collegamenti simbolici vengono saltati (FAT/exFAT non li supporta).") % len(links)
        if big:
            txt += _t("\nATTENZIONE: %d file piu' grandi di 4 GB non possono andare su FAT32: verranno saltati.") % len(big)
        if fr >= 0 and need > fr:
            self.info(verb, txt + _t("\n\nSPAZIO INSUFFICIENTE: servono %s, liberi %s.\nOperazione annullata.") % (human(need), human(fr)))
            return False
        if not self.ask(_t("%s: conferma") % verb, txt + _t("\n\nProcedo?"), defaultno=False):
            return False
        return self.do_transfer(mode, paths, dest, files, dirs, total, same_dir, same_fs, big)

    def unique_copy_name(self, dest, name):
        stem, ext = os.path.splitext(name)
        if name.startswith(".") and not ext:
            stem, ext = name, ""
        i = 1
        while True:
            cand = _t("%s - copia%s%s") % (stem, "" if i == 1 else " %d" % i, ext)
            if not os.path.lexists(os.path.join(dest, cand)):
                return cand
            i += 1

    def conflict(self, path, state):
        if state.get("all") is not None:
            return state["all"]
        o = {"title": _t("File gia' presente")}
        try:
            st = os.stat(path)
            det = "%s, %s" % (human(st.st_size), time.strftime("%d/%m/%Y %H:%M", time.localtime(st.st_mtime)))
        except OSError:
            det = ""
        w = MsgBox(self.ui, o, _t("Esiste gia':\n%s\n(%s)\n\nCosa faccio?") % (path, det), 14, 76, "msgbox")
        w.btn = Buttons([(_t("Sostituisci"), 10), (_t("Sost. tutti"), 11), (_t("Salta"), 12), (_t("Salta tutti"), 13), (_t("Annulla"), 255)])
        w.btn.sel = 2
        rc, _ = self.modal(w)
        if rc == 11:
            state["all"] = "replace"
            return "replace"
        if rc == 13:
            state["all"] = "skip"
            return "skip"
        return {10: "replace", 12: "skip"}.get(rc, "stop")

    def copy_file(self, src, dst, size, prog, done_before, total, label):
        """copy to a temporary name, fsync, re-read and compare MD5, then rename"""
        d = os.path.dirname(dst)
        tmp = os.path.join(d, TMP_PREFIX + os.path.basename(dst))
        h1 = hashlib.md5()
        done = 0
        try:
            with open(src, "rb") as fi, open(tmp, "wb") as fo:
                while True:
                    b = fi.read(CHUNK)
                    if not b:
                        break
                    fo.write(b)
                    h1.update(b)
                    done += len(b)
                    prog.update((done_before + done) * 100 // max(1, total), _t("%s\n%s (%s di %s)") % (label, os.path.basename(src), human(done), human(size)))
                fo.flush()
                os.fsync(fo.fileno())
            try:
                fdc = os.open(tmp, os.O_RDONLY)
                os.posix_fadvise(fdc, 0, 0, os.POSIX_FADV_DONTNEED)
                os.close(fdc)
            except (OSError, AttributeError):
                pass
            h2 = hashlib.md5()
            n = 0
            with open(tmp, "rb") as fr:
                while True:
                    b = fr.read(CHUNK)
                    if not b:
                        break
                    h2.update(b)
                    n += len(b)
                    prog.poll()
            if n != done or h1.digest() != h2.digest():
                raise OSError(errno.EIO, _t("la copia riletta non e' uguale all'originale"))
            st = os.stat(src)
            try:
                os.utime(tmp, (st.st_atime, st.st_mtime))
            except OSError:
                pass
            os.replace(tmp, dst)
        except BaseException:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            raise
        return done

    def do_transfer(self, mode, paths, dest, files, dirs, total, same_dir, same_fs, big):
        verb = _t("Copia") if mode == "copy" else _t("Spostamento")
        prog = Progress(self, _t("%s in corso") % verb)
        ok = skipped = failed = 0
        errs = []
        state = {}
        done = 0
        moved_src = []
        rename_map = {}
        stopped = False
        bigset = set(f[0] for f in big)
        try:
            prog.update(0, _t("Preparazione..."), force=True)
            # top level names (copies in the same folder get a new name)
            for src in paths:
                name = os.path.basename(src.rstrip("/"))
                rename_map[name] = self.unique_copy_name(dest, name) if same_dir else name

            def target(rel):
                parts = rel.split(os.sep)
                parts[0] = rename_map.get(parts[0], parts[0])
                return os.path.join(dest, *parts)

            if mode == "cut" and same_fs:
                # same disk: a rename moves everything at once, nothing is copied
                for i, src in enumerate(paths):
                    name = os.path.basename(src.rstrip("/"))
                    dst = os.path.join(dest, name)
                    prog.update(i * 100 // max(1, len(paths)), _t("Sposto %s") % name)
                    if os.path.lexists(dst):
                        what = self.conflict(dst, state)
                        if what == "stop":
                            stopped = True
                            break
                        if what == "skip" or os.path.isdir(dst) or os.path.isdir(src):
                            if what != "skip":
                                errs.append(_t("%s: esiste gia' una cartella con questo nome, saltato") % name)
                            skipped += 1
                            continue
                    try:
                        os.replace(src, dst)
                        ok += 1
                    except OSError as e:
                        failed += 1
                        errs.append("%s: %s" % (name, errtext(e)))
                os.sync()
            else:
                for src, rel in dirs:
                    t = target(rel)
                    if not os.path.isdir(t):
                        try:
                            os.makedirs(t, exist_ok=True)
                        except OSError as e:
                            errs.append("%s: %s" % (rel, errtext(e)))
                for src, rel, size in files:
                    t = target(rel)
                    if src in bigset:
                        skipped += 1
                        errs.append(_t("%s: piu' grande di 4 GB, non entra su FAT32") % rel)
                        done += size
                        continue
                    if os.path.lexists(t):
                        if os.path.realpath(t) == os.path.realpath(src):
                            skipped += 1
                            done += size
                            continue
                        what = self.conflict(t, state)
                        if what == "stop":
                            stopped = True
                            break
                        if what == "skip" or os.path.isdir(t):
                            skipped += 1
                            done += size
                            continue
                    if not os.path.isdir(os.path.dirname(t)):
                        failed += 1
                        errs.append(_t("%s: cartella di destinazione mancante") % rel)
                        done += size
                        continue
                    try:
                        self.copy_file(src, t, size, prog, done, total, verb)
                        ok += 1
                        if mode == "cut":
                            moved_src.append(src)
                    except Stop:
                        raise
                    except OSError as e:
                        failed += 1
                        errs.append("%s: %s" % (rel, errtext(e)))
                    done += size
                os.sync()
                if mode == "cut" and not stopped:
                    # originals removed only now, after every copy was verified
                    for i, src in enumerate(moved_src):
                        prog.update(i * 100 // max(1, len(moved_src)), _t("Cancello gli originali verificati..."))
                        try:
                            os.unlink(src)
                        except OSError as e:
                            errs.append(_t("%s: copiato ma non cancellato: %s") % (src, errtext(e)))
                    for src, rel in sorted(dirs, key=lambda x: -len(x[0])):
                        try:
                            os.rmdir(src)
                        except OSError:
                            pass
                    os.sync()
        except Stop:
            stopped = True
            os.sync()
            if mode == "cut" and moved_src:
                # copies already verified: their originals are removed, the rest stays where it was
                for src in moved_src:
                    try:
                        os.unlink(src)
                    except OSError:
                        pass
                os.sync()
        for q in self.panels():
            q.reload(q.current().name if q.current() else None)
        res = _t("%s %s.\n\nRiusciti: %d   Saltati: %d   Errori: %d") % (
            verb, _t("INTERROTTO") if stopped else _t("finito"), ok, skipped, failed)
        if errs:
            res += "\n\n" + "\n".join(errs[:30])
            if len(errs) > 30:
                res += _t("\n... altri %d") % (len(errs) - 30)
        self.info(verb, res)
        return ok > 0

    def delete(self):
        p = self.act()
        sel = p.selection()
        if not sel:
            return
        paths = [os.path.join(p.cwd, s) for s in sel]
        files, dirs, links, total = self.scan(paths)
        lst = "\n".join(sel[:8]) + (_t("\n... e altri %d") % (len(sel) - 8) if len(sel) > 8 else "")
        txt = _t("Elimino DEFINITIVAMENTE (non c'e' un cestino):\n%s\n\nIn tutto: %d file, %d cartelle, %s\nda: %s") % (
            lst, len(files) + len(links), len(dirs), human(total), p.shown_path())
        if not self.ask(_t("Elimina: conferma"), txt + _t("\n\nConfermi?"), defaultno=True, yes=_t("Elimina"), no=_t("Annulla")):
            return
        if not self.system_ok(paths, _t("eliminare")):
            return
        prog = Progress(self, _t("Eliminazione in corso"))
        n = ok = 0
        errs = []
        allp = [f[0] for f in files] + links
        stopped = False
        try:
            for f in allp:
                n += 1
                prog.update(n * 100 // max(1, len(allp)), _t("Elimino %s") % os.path.basename(f))
                try:
                    os.unlink(f)
                    ok += 1
                except OSError as e:
                    errs.append("%s: %s" % (f, errtext(e)))
            for d, rel in sorted(dirs, key=lambda x: -len(x[0])):
                try:
                    os.rmdir(d)
                except OSError as e:
                    if os.path.isdir(d):
                        errs.append("%s: %s" % (rel, errtext(e)))
        except Stop:
            stopped = True
        os.sync()
        p.marked = set()
        p.reload()
        res = _t("Eliminazione %s.\nEliminati %d file.") % (_t("INTERROTTA") if stopped else _t("finita"), ok)
        if errs:
            res += _t("\n\nErrori:\n") + "\n".join(errs[:30])
        self.info(_t("Elimina"), res)

    # ---- format
    def format_menu(self):
        import msfmt
        msfmt.format_ui(self)
        for q in self.panels():
            if not os.path.isdir(q.root):
                sd = devices()[0]
                q.set_root(sd[1], sd[0])
            else:
                q.reload()


def main(argv):
    ui = msui.UI()
    try:
        FileManager(ui).run()
    except Quit:
        pass
    finally:
        ui.close(clear=True)
    return 0
PYFMEOF
read -r -d '' MS_PY_ED <<'PYEDEOF'
# msed: DOS style text editor for any text file (with or without extension).
# Never corrupts a file: every line keeps its own line ending (CR LF, LF or CR),
# the encoding (UTF-8 with or without BOM, or Latin-1) is kept, an unchanged
# line is written back byte for byte. Saving writes a temporary file, syncs it,
# reads it back and compares it, keeps the original as <name>.bak (first save)
# and only then replaces the file.
import os

import msui
from msui import Quit, MsgBox, Form, Buttons, _t, dw, dcut

A_ED = (7, 4, False)
A_ED_TOP = (0, 7, False)
A_ED_TOPHI = (4, 7, True)
A_ED_STATUS = (0, 6, False)
A_ED_KEYS = (0, 6, False)
A_ED_CUR = (0, 7, False)     # text caret: black on white (the mouse cursor is orange)
A_ED_CTRL = (3, 4, True)
A_ED_FOUND = (0, 2, False)
TMP_PREFIX = ".msfm_tmp_"
TAB = 8


class Editor:
    KEYS = [("1", _t("Aiuto")), ("2", _t("Salva")), ("3", _t("Cerca")), ("4", _t("Succ.")), ("5", _t("VaiRiga")),
            ("8", _t("CancRiga")), ("10", _t("Esci"))]

    def __init__(self, ui, path):
        self.ui = ui
        self.path = path
        self.load()
        self.cy = self.cx = 0
        self.top = self.left = 0
        self.modified = False
        self.overwrite = False
        self.backup_done = False
        self.msg = ""
        self.find = ""
        self.found = None
        self.keyrects = []

    # ---- file
    def load(self):
        with open(self.path, "rb") as f:
            data = f.read()
        self.orig = data
        self.bom = data.startswith(b"\xef\xbb\xbf")
        if self.bom:
            data = data[3:]
        try:
            txt = data.decode("utf-8")
            self.enc = "utf-8"
        except UnicodeDecodeError:
            txt = data.decode("latin-1")
            self.enc = "latin-1"
        lines = []
        i = 0
        n = len(txt)
        crlf = lf = cr = 0
        while i < n:
            j = i
            while j < n and txt[j] not in "\r\n":
                j += 1
            if j >= n:
                lines.append([txt[i:], ""])
                break
            if txt[j] == "\r" and j + 1 < n and txt[j + 1] == "\n":
                lines.append([txt[i:j], "\r\n"])
                crlf += 1
                i = j + 2
            elif txt[j] == "\r":
                lines.append([txt[i:j], "\r"])
                cr += 1
                i = j + 1
            else:
                lines.append([txt[i:j], "\n"])
                lf += 1
                i = j + 1
        if not lines or lines[-1][1] != "":
            lines.append(["", ""])          # the (empty) text after the last line ending
        self.lines = lines
        if crlf >= lf and crlf >= cr and crlf > 0:
            self.eol = "\r\n"
        elif cr > lf:
            self.eol = "\r"
        else:
            self.eol = "\n"
        self.mixed = sum(1 for x in (crlf, lf, cr) if x) > 1

    def encoded(self):
        txt = "".join(t + e for t, e in self.lines)
        b = txt.encode(self.enc, "strict")
        if self.bom:
            b = b"\xef\xbb\xbf" + b
        return b

    def save(self):
        try:
            data = self.encoded()
        except UnicodeEncodeError:
            self.info(_t("Salva"), _t("Il file e' in Latin-1 e contiene caratteri che Latin-1 non puo' scrivere.\nToglili e riprova: il file non e' stato toccato."))
            return False
        d = os.path.dirname(self.path) or "."
        tmp = os.path.join(d, TMP_PREFIX + os.path.basename(self.path))
        try:
            if not self.backup_done and self.orig is not None:
                bak = self.path + ".bak"
                with open(bak + ".tmp", "wb") as f:
                    f.write(self.orig)
                    f.flush()
                    os.fsync(f.fileno())
                os.replace(bak + ".tmp", bak)
                self.backup_done = True
            with open(tmp, "wb") as f:
                f.write(data)
                f.flush()
                os.fsync(f.fileno())
            try:
                fd = os.open(tmp, os.O_RDONLY)
                os.posix_fadvise(fd, 0, 0, os.POSIX_FADV_DONTNEED)
                os.close(fd)
            except (OSError, AttributeError):
                pass
            with open(tmp, "rb") as f:
                back = f.read()
            if back != data:
                raise OSError(5, _t("il file riletto non e' uguale a quello scritto"))
            try:
                os.chmod(tmp, os.stat(self.path).st_mode & 0o7777)
            except OSError:
                pass
            os.replace(tmp, self.path)
            os.sync()
        except OSError as e:
            try:
                os.unlink(tmp)
            except OSError:
                pass
            self.info(_t("Salva"), _t("Salvataggio NON riuscito: %s\nIl file originale non e' stato toccato.") % (e.strerror or e))
            return False
        self.orig = data
        self.modified = False
        self.msg = _t("Salvato (%d righe). Copia dell'originale: %s.bak") % (len(self.lines), os.path.basename(self.path))
        return True

    # ---- modal helpers
    def modal(self, w):
        self.ui.bg = self.draw
        try:
            w.run()
            return 0, ""
        except Quit as q:
            return q.code, q.out
        finally:
            self.ui.bg = None

    def info(self, title, text):
        self.modal(MsgBox(self.ui, {"title": title}, text, 20, 76, "msgbox"))

    def ask_field(self, title, label, value):
        f = [{"label": label, "ly": 1, "lx": 1, "val": value, "iy": 1, "ix": dw(label) + 2,
              "flen": 50, "ilen": 200, "type": 0}]
        rc, out = self.modal(Form(self.ui, {"title": title}, "", 8, 70, 1, f))
        if rc != 0:
            return None
        return out[:-1] if out.endswith("\n") else out

    # ---- display helpers
    def dcol(self, text, cx):
        """display column of character index cx"""
        c = 0
        for ch in text[:cx]:
            c = (c // TAB + 1) * TAB if ch == "\t" else c + dw(ch)
        return c

    def cidx(self, text, col):
        """character index at display column col"""
        c = 0
        for i, ch in enumerate(text):
            nc = (c // TAB + 1) * TAB if ch == "\t" else c + dw(ch)
            if nc > col:
                return i
            c = nc
        return len(text)

    def draw(self):
        ui = self.ui
        cols, rows = ui.cols, ui.rows
        ui.fill(0, 0, cols, rows, A_ED)
        ui.fill(0, 0, cols, 1, A_ED_TOP)
        title = " " + _t("Editor:") + " " + self.path
        ui.put(0, 0, dcut(title, cols - 2), A_ED_TOPHI)
        eh = rows - 3
        self.eh = eh
        self.cy = max(0, min(self.cy, len(self.lines) - 1))
        self.cx = max(0, min(self.cx, len(self.lines[self.cy][0])))
        if self.cy < self.top:
            self.top = self.cy
        if self.cy >= self.top + eh:
            self.top = self.cy - eh + 1
        dc = self.dcol(self.lines[self.cy][0], self.cx)
        if dc < self.left:
            self.left = max(0, dc - 10)
        if dc >= self.left + cols - 1:
            self.left = dc - cols + 11
        for i in range(eh):
            n = self.top + i
            if n >= len(self.lines):
                break
            t = self.lines[n][0]
            col = 0
            for ci, ch in enumerate(t):
                w = (col // TAB + 1) * TAB - col if ch == "\t" else dw(ch)
                for k in range(w if ch == "\t" else 1):
                    sx = col + k - self.left
                    if 0 <= sx < cols:
                        if ch == "\t":
                            ui.put(sx, 1 + i, " ", A_ED)
                        elif ch < " " or ch == "\x7f":
                            ui.put(sx, 1 + i, "\u00b7" if not ui.ascii else ".", A_ED_CTRL)
                        else:
                            a = A_ED
                            if self.found and self.found[0] == n and self.found[1] <= ci < self.found[1] + len(self.find):
                                a = A_ED_FOUND
                            ui.put(sx, 1 + i, ch, a)
                col += w
        # text cursor
        sx = dc - self.left
        sy = 1 + self.cy - self.top
        if 0 <= sx < cols and 0 <= sy < rows:
            ui.put(sx, sy, ui.buf[sy][sx][0], A_ED_CUR)
            ui.caret = (sx, sy)
        eolname = {"\r\n": "CR LF (Windows)", "\n": "LF (Linux)", "\r": "CR (Mac)"}[self.eol]
        if self.mixed:
            eolname += _t(" misti")
        st = _t(" Riga %d/%d  Col %d  %s  %s  %s%s") % (self.cy + 1, len(self.lines), dc + 1,
                                                  _t("SOV") if self.overwrite else _t("INS"), eolname,
                                                  "UTF-8" if self.enc == "utf-8" else "Latin-1",
                                                  _t("  MODIFICATO") if self.modified else "")
        ui.fill(0, rows - 2, cols, 1, A_ED_STATUS)
        ui.put(0, rows - 2, st, A_ED_STATUS, cols)
        if self.msg:
            m = " " + self.msg + " "
            ui.put(max(0, cols - dw(m) - 1), 0, m, A_ED_TOPHI, cols)
        self.keyrects = msui.draw_keybar(ui, self.KEYS, rows - 1, A_ED_KEYS)

    # ---- editing
    def line(self):
        return self.lines[self.cy][0]

    def set_line(self, t):
        self.lines[self.cy][0] = t
        self.modified = True

    def insert(self, ch):
        t = self.line()
        if self.overwrite and self.cx < len(t):
            t = t[:self.cx] + ch + t[self.cx + 1:]
        else:
            t = t[:self.cx] + ch + t[self.cx:]
        self.set_line(t)
        self.cx += 1

    def newline(self):
        t, e = self.lines[self.cy]
        self.lines[self.cy] = [t[:self.cx], e if e else self.eol]
        if e == "":
            # splitting the last line: the new last line has no line ending, like before
            self.lines.insert(self.cy + 1, [t[self.cx:], ""])
        else:
            self.lines[self.cy][1] = self.eol
            self.lines.insert(self.cy + 1, [t[self.cx:], e])
        self.cy += 1
        self.cx = 0
        self.modified = True

    def backspace(self):
        if self.cx > 0:
            t = self.line()
            self.set_line(t[:self.cx - 1] + t[self.cx:])
            self.cx -= 1
        elif self.cy > 0:
            prev = self.lines[self.cy - 1]
            self.cx = len(prev[0])
            prev[0] += self.lines[self.cy][0]
            prev[1] = self.lines[self.cy][1]
            del self.lines[self.cy]
            self.cy -= 1
            self.modified = True

    def delete(self):
        t = self.line()
        if self.cx < len(t):
            self.set_line(t[:self.cx] + t[self.cx + 1:])
        elif self.cy < len(self.lines) - 1:
            nxt = self.lines[self.cy + 1]
            self.lines[self.cy] = [t + nxt[0], nxt[1]]
            del self.lines[self.cy + 1]
            self.modified = True

    def delete_line(self):
        if self.cy == len(self.lines) - 1:
            self.lines[self.cy][0] = ""       # last line: emptied, the line endings stay as they are
        else:
            del self.lines[self.cy]
        self.cx = 0
        self.modified = True

    def search(self, again=False):
        if not again or not self.find:
            s = self.ask_field(_t("Cerca"), _t("Testo:"), self.find)
            if not s:
                return
            self.find = s
        low = self.find.lower()
        n = len(self.lines)
        start_x = self.cx + (1 if again and self.found else 0)
        for k in range(n + 1):
            y = (self.cy + k) % n
            t = self.lines[y][0].lower()
            i = t.find(low, start_x if k == 0 else 0)
            if i >= 0:
                self.cy, self.cx = y, i
                self.found = (y, i)
                self.msg = ""
                return
        self.found = None
        self.msg = _t("\"%s\" non trovato") % self.find

    def goto(self):
        s = self.ask_field(_t("Vai alla riga"), _t("Riga:"), "")
        if s and s.strip().isdigit():
            self.cy = max(0, min(len(self.lines) - 1, int(s) - 1))
            self.cx = 0

    def help(self):
        self.info(_t("Editor: aiuto"), (
            _t("Frecce, Home/Fine, PagSu/PagGiu': muovi   Invio: nuova riga\n"
            "Backspace / Canc: cancella   Tab: tabulazione   Ins: inserisci/sovrascrivi\n"
            "F2 o Ctrl-S: salva   F3 o Ctrl-F: cerca   F4: cerca ancora\n"
            "F5 o Ctrl-G: vai alla riga   F8 o Ctrl-Y: cancella la riga\n"
            "F10 o Esc: esci (se hai modificato chiede se salvare)\n\n"
            "Mouse: clic = sposta il cursore, rotella = scorri, clic sui tasti in basso.\n\n"
            "Il file mantiene i suoi a capo (Windows CR LF o Linux LF) e la sua\n"
            "codifica. Al primo salvataggio l'originale resta in <nome>.bak.\n"
            "Il salvataggio scrive un file temporaneo, lo rilegge e solo se e'\n"
            "identico sostituisce il file: un .ini non resta mai mezzo scritto.")))

    def quit(self):
        if not self.modified:
            raise Quit(0)
        w = MsgBox(self.ui, {"title": _t("Esci dall'editor")}, _t("Il file e' stato modificato.\nVuoi salvare le modifiche?"), 9, 60, "msgbox")
        w.btn = Buttons([(_t("Salva"), 10), (_t("Non salvare"), 11), (_t("Annulla"), 255)])
        rc, _ = self.modal(w)
        if rc == 10:
            if self.save():
                raise Quit(0)
        elif rc == 11:
            raise Quit(0)

    def handle(self, ev):
        if ev[0] == "key":
            k = ev[1]
            self.msg = ""
            if k not in ("f4",):
                self.found = None
            n = len(self.lines)
            if k in ("esc", "f10"):
                self.quit()
            elif k == "up":
                self.cx = self.cidx(self.lines[max(0, self.cy - 1)][0], self.dcol(self.line(), self.cx))
                self.cy = max(0, self.cy - 1)
            elif k == "down":
                self.cx = self.cidx(self.lines[min(n - 1, self.cy + 1)][0], self.dcol(self.line(), self.cx))
                self.cy = min(n - 1, self.cy + 1)
            elif k == "left":
                if self.cx > 0:
                    self.cx -= 1
                elif self.cy > 0:
                    self.cy -= 1
                    self.cx = len(self.line())
            elif k == "right":
                if self.cx < len(self.line()):
                    self.cx += 1
                elif self.cy < n - 1:
                    self.cy += 1
                    self.cx = 0
            elif k == "home":
                self.cx = 0
            elif k == "end":
                self.cx = len(self.line())
            elif k == "pgup":
                self.cy = max(0, self.cy - (self.eh - 1))
            elif k == "pgdn":
                self.cy = min(n - 1, self.cy + (self.eh - 1))
            elif k == "enter":
                self.newline()
            elif k == "bs":
                self.backspace()
            elif k == "del":
                self.delete()
            elif k == "tab":
                self.insert("\t")
            elif k == "ins":
                self.overwrite = not self.overwrite
            elif k in ("f2", "ctrl-s"):
                self.save()
            elif k in ("f3", "ctrl-f"):
                self.search()
            elif k == "f4":
                self.search(again=True)
            elif k in ("f5", "ctrl-g"):
                self.goto()
            elif k in ("f8", "ctrl-y"):
                self.delete_line()
            elif k in ("f1",):
                self.help()
            elif len(k) == 1 and k.isprintable():
                self.insert(k)
            return
        if ev[0] == "mouse":
            kind, b, mx, my = ev[1], ev[2], ev[3], ev[4]
            if kind == "wheel":
                self.top = max(0, min(len(self.lines) - 1, self.top - b * 3))
                self.cy = max(self.top, min(self.cy, self.top + self.eh - 1))
                return
            if kind not in ("down", "dbl"):
                return
            if b == 3:
                self.quit()
                return
            if my == self.ui.rows - 1:
                for x, kw, key in self.keyrects:
                    if x <= mx < x + kw:
                        self.handle(("key", key))
                return
            if 1 <= my < 1 + self.eh:
                y = self.top + my - 1
                if y < len(self.lines):
                    self.cy = y
                    self.cx = self.cidx(self.lines[y][0], mx + self.left)

    def run(self):
        ui = self.ui
        try:
            while True:
                ui.resized()
                ui.clear_buf()
                self.draw()
                ui.flush()
                for ev in ui.events(1.0):
                    self.handle(ev)
        except Quit:
            return


def main(argv):
    import msfm
    if not os.path.isfile(argv[0]) or not msfm.is_text_file(argv[0]):
        print(_t("Non e' un file di testo: non lo apro per non rovinarlo (%s).") % argv[0])
        return 1
    if os.path.getsize(argv[0]) > 2 * 1024 * 1024:
        print(_t("File troppo grande per l'editor (massimo 2 MB)."))
        return 1
    ui = msui.UI()
    try:
        Editor(ui, argv[0]).run()
    finally:
        ui.close(clear=True)
    return 0
PYEDEOF
read -r -d '' MS_PY_FMT <<'PYFMTEOF'
# msfmt: format a USB disk (FAT16, FAT32, exFAT, Linux ext4).
# Only USB disks (/sys/block/sdX behind a USB controller), never the micro SD
# or a disk holding /media/fat or /. Two confirmations: OK on a warning with
# "No" preselected, then typing the disk name. One MBR partition, then mkfs.
import os
import re
import time
import subprocess
from msui import wrap, _t
import msui

FS = {
    "fat32": ("FAT32", "c", "vfat"),
    "exfat": ("exFAT", "7", "exfat"),
    "fat16": ("FAT16", "e", "vfat"),
    "ext4": ("Linux ext4", "83", "ext4"),
}
GIB = 1024 ** 3


def sys_block():
    return os.environ.get("MS_SYS_BLOCK", "/sys/block")


def dev_dir():
    return os.environ.get("MS_DEV_DIR", "/dev")


def rd(path, default=""):
    try:
        with open(path) as f:
            return f.read().strip()
    except OSError:
        return default


def log(msg):
    p = os.environ.get("MS_UI_LOG", "")
    if p:
        try:
            with open(p, "a") as f:
                f.write(time.strftime("%Y-%m-%d %H:%M:%S") + " format: " + msg + "\n")
        except OSError:
            pass


def mounts_of(disk):
    """[(source, mountpoint, fstype)] for the disk and its partitions"""
    import msfm
    d = dev_dir() + "/" + disk
    res = []
    for src, mp, fs in msfm.read_mounts():
        if src == d or (src.startswith(d) and src[len(d):].isdigit()):
            res.append((src, mp, fs))
    return res


def usb_disks():
    """-> [dict(name, size, model, mounts, reason)] ; reason != "" = not allowed"""
    res = []
    base = os.path.realpath(os.environ.get("MS_BASE", "/media/fat"))
    try:
        names = sorted(os.listdir(sys_block()))
    except OSError:
        names = []
    for n in names:
        if not re.match(r"^sd[a-z]{1,2}$", n):
            continue
        real = os.path.realpath(os.path.join(sys_block(), n))
        if "/usb" not in real:
            continue
        size = int(rd(os.path.join(sys_block(), n, "size"), "0") or 0) * 512
        model = (rd(os.path.join(sys_block(), n, "device", "vendor")) + " " +
                 rd(os.path.join(sys_block(), n, "device", "model"))).strip() or _t("disco USB")
        mts = mounts_of(n)
        reason = ""
        for _, mp, _ in mts:
            if os.path.realpath(mp) in (base, "/") or mp in ("/", base):
                reason = _t("contiene la SD di sistema")
        if size <= 0:
            reason = reason or _t("nessun supporto inserito")
        res.append({"name": n, "size": size, "model": model, "mounts": mts, "reason": reason})
    return res


def run(args, stdin_data=None, timeout=1800):
    log("run: " + " ".join(args))
    try:
        p = subprocess.run(args, input=stdin_data, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           timeout=timeout, universal_newlines=True)
    except (OSError, subprocess.TimeoutExpired) as e:
        log("  failed: %s" % e)
        return 127, str(e)
    if p.stdout:
        log("  " + p.stdout.strip().replace("\n", "\n  "))
    log("  rc=%d" % p.returncode)
    return p.returncode, p.stdout or ""


class FormatError(Exception):
    pass


class Steps:
    """progress window without "stop": a format must never be left half done"""

    def __init__(self, fm, title, total):
        self.fm = fm
        self.title = title
        self.total = total
        self.n = 0

    def step(self, text):
        self.n += 1
        ui = self.fm.ui
        ui.resized()
        ui.clear_buf()
        w = min(76, ui.cols - 4)
        h = 9
        x = (ui.cols - w) // 2
        y = (ui.rows - h) // 2
        ui.window(x, y, w, h, self.title)
        for i, l in enumerate(wrap(_t("Passo %d di %d: %s\nNon scollegare il disco e non spegnere la MiSTer.") % (self.n, self.total, text), w - 4)[:4]):
            ui.put(x + 2, y + 1 + i, l, msui.A_WIN, w - 4)
        bw = w - 8
        pct = self.n * 100 // self.total
        fill = bw * pct // 100
        for i, ch in enumerate(("%d%%" % pct).center(bw)):
            ui.put(x + 4 + i, y + 6, ch, msui.A_BAR if i < fill else msui.A_WIN)
        ui.flush()
        ui.events(0)


def mkfs_args(kind, label, part):
    if kind == "fat32":
        return ["mkfs.vfat", "-F", "32", "-n", label, part]
    if kind == "fat16":
        return ["mkfs.vfat", "-F", "16", "-n", label, part]
    if kind == "exfat":
        # exfatprogs: -L label ; old exfat-utils: -n label
        _, out = run(["mkfs.exfat", "--help"], timeout=20)
        opt = "-L" if ("-L" in out or "volume-label" in out) else "-n"
        return ["mkfs.exfat", opt, label, part]
    return ["mkfs.ext4", "-F", "-L", label, part]


def valid_label(kind, label):
    if kind in ("fat32", "fat16"):
        return re.match(r"^[A-Z0-9_-]{1,11}$", label) is not None
    if kind == "exfat":
        return re.match(r"^[A-Za-z0-9_-]{1,11}$", label) is not None
    return re.match(r"^[A-Za-z0-9_-]{1,16}$", label) is not None


def wipe(path, nbytes):
    fd = os.open(path, os.O_WRONLY)
    try:
        z = b"\0" * (1024 * 1024)
        left = nbytes
        while left > 0:
            n = os.write(fd, z[:min(left, len(z))])
            left -= n
        os.fsync(fd)
    finally:
        os.close(fd)


def free_mountpoint(prefer):
    import msfm
    media = os.environ.get("MS_MEDIA", "/media")
    used = set(mp for _, mp, _ in msfm.read_mounts())
    for mp in prefer:
        if mp not in used:
            return mp
    for i in range(8):
        mp = "%s/usb%d" % (media, i)
        if mp not in used:
            return mp
    return media + "/usb7"


def do_format(fm, disk, kind, label):
    name = disk["name"]
    dev = dev_dir() + "/" + name
    part = dev + "1"
    old_mps = [mp for _, mp, _ in disk["mounts"]]
    st = Steps(fm, _t("Formattazione di %s (%s)") % (name, FS[kind][0]), 7)
    log("start %s %s label=%s size=%d mounts=%s" % (name, kind, label, disk["size"], old_mps))
    # 1. unmount every partition (also a disk mounted twice)
    st.step(_t("smonto il disco"))
    os.sync()
    for src, mp, _ in sorted(mounts_of(name), key=lambda m: -len(m[1])):
        rc, out = run(["umount", mp], timeout=60)
        if rc != 0:
            raise FormatError(_t("Non riesco a smontare %s (in uso?): %s\nNessun dato e' stato toccato.") % (mp, out.strip()[:200]))
    if mounts_of(name):
        raise FormatError(_t("Il disco risulta ancora montato.\nNessun dato e' stato toccato."))
    # 2. clear the old partition table / file system signatures
    st.step(_t("cancello la vecchia tabella delle partizioni"))
    try:
        wipe(dev, 1024 * 1024)
    except OSError as e:
        raise FormatError(_t("Scrittura sul disco non riuscita: %s") % (e.strerror or e))
    # 3. one primary partition over the whole disk (MBR)
    st.step(_t("creo la partizione (%s)") % FS[kind][0])
    rc, out = run(["sfdisk", dev], stdin_data="label: dos\nstart=2048, type=%s\n" % FS[kind][1], timeout=120)
    if rc != 0:
        raise FormatError(_t("Creazione della partizione non riuscita:\n%s") % out.strip()[-400:])
    # 4. wait for the partition device; the system may auto-mount it: unmount again
    st.step(_t("attendo la nuova partizione"))
    end = time.time() + 15
    while time.time() < end and not os.path.exists(part):
        time.sleep(0.3)
    if not os.path.exists(part):
        run(["blockdev", "--rereadpt", dev], timeout=30)
        end = time.time() + 10
        while time.time() < end and not os.path.exists(part):
            time.sleep(0.3)
    if not os.path.exists(part):
        raise FormatError(_t("La partizione %s non e' comparsa.\nScollega e ricollega il disco, poi riprova.") % part)
    time.sleep(1.5)
    for src, mp, _ in mounts_of(name):
        run(["umount", mp], timeout=60)
    if mounts_of(name):
        raise FormatError(_t("La nuova partizione e' stata montata dal sistema e non si smonta.\nScollega e ricollega il disco, poi riprova."))
    try:
        wipe(part, 4 * 1024 * 1024)
    except OSError as e:
        raise FormatError(_t("Scrittura sulla partizione non riuscita: %s") % (e.strerror or e))
    # 5. file system
    st.step(_t("creo il file system %s (puo' richiedere qualche minuto)") % FS[kind][0])
    rc, out = run(mkfs_args(kind, label, part), stdin_data="", timeout=3600)
    if rc != 0:
        raise FormatError(_t("Formattazione non riuscita:\n%s") % out.strip()[-400:])
    os.sync()
    # 6. mount it again where it was (or the first free /media/usbN), unless the
    #    system already did it (never mount the same disk twice)
    st.step(_t("rimonto il disco"))
    time.sleep(2)
    already = mounts_of(name)
    if already:
        log("done %s, mounted by the system at %s" % (name, already[0][1]))
        st.step(_t("fatto"))
        return already[0][1]
    mp = free_mountpoint(old_mps)
    if not os.path.isdir(mp):
        try:
            os.makedirs(mp)
        except OSError:
            pass
    rc, out = run(["mount", "-t", FS[kind][2], part, mp], timeout=60)
    mounted = rc == 0 and any(m == mp for _, m, _ in mounts_of(name))
    # 7. done
    st.step(_t("fatto"))
    log("done %s mounted=%s at %s" % (name, mounted, mp))
    return mp if mounted else ""


def format_ui(fm):
    disks = usb_disks()
    ok = [d for d in disks if not d["reason"]]
    if not disks:
        fm.info(_t("Formatta"), _t("Nessun disco USB collegato.\n(La micro SD interna non si puo' formattare da qui.)"))
        return
    items = []
    for i, d in enumerate(disks):
        mts = ", ".join(os.path.basename(mp) for _, mp, _ in d["mounts"]) or _t("non montato")
        items.append((str(i + 1), "%-4s %-22s %7s  %s" % (d["name"], d["model"][:22], fmt_size(d["size"]),
                                                         (_t("NON FORMATTABILE: %s") % d["reason"]) if d["reason"] else mts)))
    c = fm.menu(_t("Formatta un disco USB"), _t("Scegli il disco da formattare. TUTTI i suoi dati verranno cancellati."), items)
    if c is None:
        return
    disk = disks[int(c) - 1]
    if disk["reason"]:
        fm.info(_t("Formatta"), _t("%s non si puo' formattare: %s.") % (disk["name"], disk["reason"]))
        return
    if not ok:
        return
    fitems = [("fat32", _t("FAT32  - consigliato: va ovunque (file fino a 4 GB)")),
              ("exfat", _t("exFAT  - file anche piu' grandi di 4 GB, va su Windows e Mac"))]
    if disk["size"] <= 2 * GIB:
        fitems.append(("fat16", _t("FAT16  - vecchio formato, solo dischi fino a 2 GB")))
    fitems.append(("ext4", _t("Linux ext4 - solo MiSTer / Linux (Windows non lo legge)")))
    kind = fm.menu(_t("Formatta %s") % disk["name"], _t("Formato per %s (%s, %s):") % (disk["name"], disk["model"], fmt_size(disk["size"])), fitems, default="fat32")
    if kind is None:
        return
    label = fm.input(_t("Nome del disco"), _t("Nome (etichetta) del disco: lettere, numeri, _ e -, al massimo %d caratteri.") % (16 if kind == "ext4" else 11),
                     _t("Nome:"), "MISTER", maxlen=16)
    if label is None:
        return
    label = label.strip()
    if kind in ("fat32", "fat16"):
        label = label.upper()
    if not valid_label(kind, label):
        fm.info(_t("Formatta"), _t("Nome non valido: usa solo lettere, numeri, _ e -, al massimo %d caratteri.") % (16 if kind == "ext4" else 11))
        return
    warn = ""
    for _, mp, _ in disk["mounts"]:
        if os.path.isdir(os.path.join(mp, "games", "mame")) or os.path.isdir(os.path.join(mp, "mame")):
            warn = _t("\nATTENZIONE: su questo disco ci sono le ROM MAME (games/mame)!")
    used = ""
    for _, mp, _ in disk["mounts"]:
        try:
            s = os.statvfs(mp)
            used = _t("\nOra contiene %s di dati.") % fmt_size((s.f_blocks - s.f_bfree) * s.f_frsize)
        except OSError:
            pass
        break
    txt = (_t("Stai per FORMATTARE:\n\n  %s  %s  %s\n  montato in: %s\n\nformato: %s   nome: %s\n%s%s\n\n"
           "TUTTI I DATI DEL DISCO VERRANNO CANCELLATI per sempre.\nVuoi continuare?")) % (
        disk["name"], disk["model"], fmt_size(disk["size"]),
        ", ".join(mp for _, mp, _ in disk["mounts"]) or _t("non montato"), FS[kind][0], label, used, warn)
    if not fm.ask(_t("ATTENZIONE: formattazione"), txt, defaultno=True, yes=_t("Continua"), no=_t("Annulla")):
        return
    typed = fm.input(_t("Conferma finale"), _t("Per confermare scrivi il nome del disco: %s\n(qualsiasi altra cosa annulla)") % disk["name"], _t("Disco:"), "", maxlen=8)
    if typed is None or typed.strip() != disk["name"]:
        fm.info(_t("Formatta"), _t("Formattazione annullata: non e' stato toccato niente."))
        return
    # the disk must be the same one (not swapped meanwhile)
    again = [d for d in usb_disks() if d["name"] == disk["name"]]
    if not again or again[0]["size"] != disk["size"] or again[0]["reason"]:
        fm.info(_t("Formatta"), _t("Il disco e' cambiato nel frattempo: formattazione annullata."))
        return
    try:
        mp = do_format(fm, again[0], kind, label)
    except FormatError as e:
        log("error: %s" % e)
        fm.info(_t("Formattazione NON riuscita"), str(e))
        return
    if mp:
        fm.info(_t("Formattazione riuscita"), _t("%s formattato in %s (nome %s) e montato in %s.") % (disk["name"], FS[kind][0], label, mp))
    else:
        fm.info(_t("Formattazione riuscita"), _t("%s formattato in %s (nome %s).\nNon sono riuscito a rimontarlo: scollegalo e ricollegalo.") % (disk["name"], FS[kind][0], label))


def fmt_size(n):
    if n >= GIB:
        return "%.1f GB" % (n / 1e9)
    return "%d MB" % (n // 1000000)
PYFMTEOF

# ----- windows with USB mouse (msui engine) --------------------------
# Every "dialog" call of the script goes to the msui engine (python, same
# options and exit codes as dialog) unless interface=dialog in the settings,
# MS_UI=dialog in the environment or the engine failed (exit 99: then the
# real dialog is used for the rest of the run).
ms_ui_engine_on() {
   [ "${MS_UI:-$MS_CFG_UI}" != dialog ] || return 1
   [ ! -e "$MS_WORK/.ui_failed.$$" ] || return 1
   return 0
}

ms_ui_prepare() {  # engine files in MS_WORK/ui (written only when they changed) -> MS_UI_PY
   local d="$MS_WORK/ui" f v changed=0
   MS_UI_PY=$(ms_python); [ -n "$MS_UI_PY" ] || return 1
   [ -n "${MS_PY_UI:-}" ] || return 1
   mkdir -p "$d" 2>/dev/null || return 1
   for f in msui msfm msed msfmt; do
      case "$f" in
         msui) v="$MS_PY_UI" ;; msfm) v="$MS_PY_FM" ;; msed) v="$MS_PY_ED" ;; *) v="$MS_PY_FMT" ;;
      esac
      [ -n "$v" ] || return 1
      # stderr is the result channel of dialog(): nothing here may write to it
      # (printf gets "Broken pipe" when cmp stops at the first difference)
      { printf '%s\n' "$v" | cmp -s - "$d/$f.py"; } 2>/dev/null && continue
      if ! { printf '%s\n' "$v" > "$d/$f.py.tmp.$$" && mv -f -- "$d/$f.py.tmp.$$" "$d/$f.py"; } 2>/dev/null; then
         rm -f -- "$d/$f.py.tmp.$$" 2>/dev/null; return 1
      fi
      changed=1
   done
   [ "$changed" = 0 ] || rm -rf -- "$d/__pycache__" 2>/dev/null
   f="$d/glyphs_$MS_GLYPHS_ID.txt"          # Chinese / Japanese characters
   if [ ! -s "$f" ]; then
      rm -f -- "$d"/glyphs_*.txt 2>/dev/null
      { ms_glyph_table > "$f.tmp.$$" && mv -f -- "$f.tmp.$$" "$f"; } 2>/dev/null || rm -f -- "$f.tmp.$$" 2>/dev/null
   fi
   return 0
}

ms_ui_run() {  # msui arguments... (dialog compatible)
   local asc="${MS_UI_ASCII:-}"
   if [ -z "$asc" ]; then
      case "${MS_CFG_UI_BORDERS:-auto}" in ascii) asc=1 ;; lines) asc=0 ;; esac
   fi
   MS_GLYPHS="$MS_WORK/ui/glyphs_$MS_GLYPHS_ID.txt" MS_UI_LANG="$MS_LANG_ON" \
   MS_UI_SCRIPT_PID=$$ MS_UI_LOCALE="${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" MS_UI_ASCII="$asc" MS_UI_LOG="$MS_LOG" MS_MOUSE_SPEED="${MS_CFG_MOUSE_SPEED:-3}" \
      "$MS_UI_PY" -I -c 'import sys; sys.path.insert(0, sys.argv.pop(1)); import msui; msui.entry()' "$MS_WORK/ui" "$@"
}

dialog() {
   local rc
   if ms_ui_engine_on && ms_ui_prepare 2>/dev/null; then
      ms_ui_run "$@"; rc=$?
      [ "$rc" -ne 99 ] && return "$rc"
      : > "$MS_WORK/.ui_failed.$$" 2>/dev/null
      ms_log "msui window engine failed: using dialog for the rest of this run"
   fi
   type -P dialog >/dev/null 2>&1 || return 255   # the real program, not this function
   command dialog --ok-label "OK" --cancel-label "$(ms_t "Annulla")" --yes-label "$(ms_t "Si")" --no-label "$(ms_t "No")" \
      --exit-label "$(ms_t "Esci")" "$@"
}

# ----- "Gestione risorse": file manager, text editor, USB format ---------------
ms_menu_language() {  # flags (or a plain list with the classic windows) ; saved in the settings
   local l args=() c rc title="Lingua / Language" text
   text="Scegli la lingua - Choose your language\nElige el idioma - Choisis la langue"
   ms_screen_shows
   case "$MS_SHOWS" in utf8=1*) text+=" - Sprache wählen" ;; *) text+=" - Sprache waehlen" ;; esac
   ms_cjk_ok && text+="\n选择语言 - 言語を選んでください"
   for l in $MS_LANGS; do
      case "$l" in zh|ja) ms_cjk_ok || continue ;; esac      # nobody could read them here
      args+=("$l" "$(ms_lang_name "$l")")
   done
   if ms_have_dialog && ms_ui_engine_on && ms_ui_prepare 2>/dev/null; then
      c=$(dialog --title "$title" --default-item "$MS_LANG_ON" --langmenu "$text" "${args[@]}" 2>&1 1>&3); rc=$?
      # engine failed and the real dialog does not know this window: plain list
      ms_ui_engine_on || { c=$(MS_UI_DEFAULT="$MS_LANG_ON" ms_ui_menu "$title" "$text" "${args[@]}"); rc=$?; }
   else
      c=$(MS_UI_DEFAULT="$MS_LANG_ON" ms_ui_menu "$title" "$text" "${args[@]}"); rc=$?
   fi
   [ "$rc" -eq 0 ] && ms_lang_valid "$c" || return 1
   ms_lang_set "$c"
}

ms_lang_set() {  # code
   unset MS_LANG
   MS_CFG_LANG="$1"
   ms_lang_load
   ms_config_save || ms_ui_msg "$MS_TITLE" "$(ms_t "Errore nel salvataggio di {1}" "$MS_INI")"
}

ms_lang_first() {  # the first time only: asks the language (Esc = Italian, asked again next time)
   [ -z "$MS_CFG_LANG" ] && [ -z "${MS_LANG:-}" ] || return 0
   ms_menu_language || return 0
}

ms_menu_files() {
   local rc
   if ! ms_ui_prepare; then
      ms_ui_msg "$MS_TITLE" "$(ms_t "Gestione risorse non disponibile: serve python3 (c'e' sempre sulla MiSTer).")"
      return 1
   fi
   ms_log "file manager opened"
   ms_ui_run --filemanager; rc=$?
   clear 2>/dev/null
   if [ "$rc" -eq 99 ]; then
      ms_ui_msg "$MS_TITLE" "$(ms_t "Gestione risorse: errore interno (dettagli nel registro tecnico).")"
      return 1
   fi
   return 0
}

ms_edit_file() {  # file : DOS style editor on one file
   [ -f "$1" ] || { ms_t "File non trovato: {1}" "$1"; return 1; }
   ms_ui_prepare || { ms_t "Editor non disponibile: serve python3."; return 1; }
   ms_ui_run --edit "$1"
}

# =============================================================================
#  User interface (dialog when available, plain text otherwise)
# =============================================================================
MS_TITLE="Insert-Coin - ROM MAME"

ms_have_dialog() {
   [ -z "$MS_NO_DIALOG" ] || return 1
   command -v dialog >/dev/null 2>&1 && return 0
   ms_ui_engine_on && ms_ui_prepare     # no dialog installed: the mouse windows are enough
}

ms_ui_msg() {
   if ms_have_dialog; then dialog --title "$1" --msgbox "$2" 20 74
   else echo; echo "== $1 =="; echo -e "$2"; read -r -p "$(ms_tt "Premi INVIO per continuare...")" _; fi
}

ms_ui_yesno() {
   if ms_have_dialog; then dialog --title "$1" --yesno "$2" 20 74
   else
      local a; echo; echo "== $1 =="; echo -e "$2"
      read -r -p "$(ms_tt "Confermi? [s/N]") " a
      case "$a" in [sSyYoOjJ]*) return 0 ;; *) return 1 ;; esac
   fi
}

ms_ui_text() {  # title file
   if ms_have_dialog; then
      if ms_ui_engine_on && ms_ui_prepare 2>/dev/null; then MS_UI_WRAP=1 dialog --title "$1" --textbox "$2" 22 76; return; fi
      expand -t 8 -- "$2" 2>/dev/null | fold -s -w 72 > "$MS_WORK/.view72" 2>/dev/null || cp -- "$2" "$MS_WORK/.view72"
      dialog --title "$1" --textbox "$MS_WORK/.view72" 22 76; rm -f -- "$MS_WORK/.view72"
   else echo; echo "== $1 =="; cat "$2"; read -r -p "$(ms_tt "Premi INVIO per continuare...")" _; fi
}

ms_screen_rows() {  # rows of the terminal on fd 3 (0 = not known)
   local r
   r=$(stty size 2>/dev/null <&3); r="${r%% *}"
   case "$r" in ''|*[!0-9]*) echo 0 ;; *) echo "$r" ;; esac
}

ms_ui_menu() {  # title text tag item [tag item ...] -> chosen tag on stdout
   local title="$1" text="$2"; shift 2
   if ms_have_dialog; then
      local out rc
      # fd 3 is the real terminal (opened in ms_main_menu): this function is
      # called inside $(...), so its own stdout is a pipe, not the screen
      local h=22 lh=12 rows
      # more items than 12: a taller window when the screen has room for it
      # (the new windows take only the rows they need)
      if [ $# -gt 24 ]; then
         rows=$(ms_screen_rows)
         if [ "$rows" -ge 28 ]; then
            h=24; lh=14
            ms_ui_engine_on && h=$(( rows - 2 ))
         fi
      fi
      out=$(dialog --title "$title" ${MS_UI_DEFAULT:+--default-item "$MS_UI_DEFAULT"} --menu "$text" "$h" 76 "$lh" "$@" 2>&1 1>&3); rc=$?
      [ $rc -eq 0 ] || return 1
      echo "$out"; return 0
   fi
   local tags=() labels=() i a short=1 t
   echo >&2; echo "== $title ==" >&2; echo -e "$text" >&2
   while [ $# -ge 2 ]; do
      tags+=("$1"); labels+=("$2")
      case "$1" in ''|*[!0-9a-z]*|?????*) short=0 ;; esac
      shift 2
   done
   for (( i = 0; i < ${#tags[@]}; i++ )); do
      if [ "$short" = 1 ]; then t="${tags[i]}"; else t=$(( i + 1 )); fi
      echo "  $t) ${labels[i]}" >&2
   done
   read -r -p "$(ms_tt "Scelta (INVIO = annulla):") " a
   [ -n "$a" ] || return 1
   if [ "$short" = 1 ]; then
      for t in "${tags[@]}"; do [ "$t" = "$a" ] && { echo "$t"; return 0; }; done
      return 1
   fi
   case "$a" in *[!0-9]*) return 1 ;; esac
   [ "$a" -ge 1 ] && [ "$a" -le "${#tags[@]}" ] || return 1
   echo "${tags[$((a - 1))]}"
}

ms_pause() { echo; read -r -p "$(ms_tt "Premi INVIO per tornare al menu...")" _; }

ms_ui_yesno_no() {  # like ms_ui_yesno, but "No" is preselected
   if ms_have_dialog; then dialog --defaultno --title "$1" --yesno "$2" 20 74
   else ms_ui_yesno "$1" "$2"; fi
}

# Run a long job behind a progress window: message + bar 0..100%.
# The job's normal output is kept in MS_WORK/last_run.txt.
ms_run_gauge() {  # title command [args...] ; returns the command's status
   local title="$1" out="$MS_WORK/last_run.txt" rc
   shift
   mkdir -p "$MS_WORK"; : > "$out"
   if ms_have_dialog; then
      ( MS_GAUGE=1; "$@" 5>&1 >> "$out" 2>&1 ) | dialog --title "$title" --gauge "$(ms_t "Avvio...")" 10 76 0
      rc=${PIPESTATUS[0]}
   else
      clear 2>/dev/null
      echo "== $title =="
      "$@"; rc=$?
   fi
   return "$rc"
}

ms_show_output() {  # title : show the output of the last ms_run_gauge job
   local f="$MS_WORK/last_run.txt"
   ms_have_dialog || { ms_pause; return 0; }
   [ -s "$f" ] || return 0
   ms_strip_ansi "$f" | tail -n 400 > "$f.view"
   ms_ui_text "$1" "$f.view"
}

ms_onoff() { [ "$1" = 1 ] && ms_t "SI" || ms_t "NO"; }

ms_device_line() {  # path -> "micro SD  exfat  libero 12.3 GB ..."
   local p="$1" free fs extra=""
   free=$(ms_free_bytes "$p"); fs=$(ms_fstype "$p")
   if [ "$p" != "$MS_BASE" ] && [ "$(ms_usb_index "$p")" -gt "$MS_USB_MAX" ] 2>/dev/null; then
      extra="$(ms_t " [ignorato da MiSTer]")"
   fi
   [ -d "$(ms_dest_dir "$p")" ] && extra="$(ms_t "{1} [games/mame: {2} file]" "$extra" "$(ms_count_files "$(ms_dest_dir "$p")")")"
   ms_t "{1} {2}libero {3}{4}" "$(ms_device_name "$p")" "${fs:+($fs) }" "$(ms_human "${free:-0}")" "$extra"
}

ms_menu_device() {
   local args=() p choice old="$MS_CFG_TARGET" eff dest
   args+=("$MS_BASE" "$(ms_t "{1} (predefinita)" "$(ms_device_line "$MS_BASE")")")
   while IFS= read -r p; do args+=("$p" "$(ms_device_line "$p")"); done < <(ms_list_usb)
   if [ ${#args[@]} -eq 2 ]; then
      ms_ui_msg "$MS_TITLE" "$(ms_t "Nessuna periferica USB montata in {1}/usbN.\nE' disponibile solo la micro SD." "$MS_MEDIA")"
   fi
   choice=$(ms_ui_menu "$(ms_t "Destinazione ROM MAME")" "$(ms_t "Attuale: {1}\nLe ROM andranno in <periferica>/games/mame" "$old")" "${args[@]}") || return 0
   if [ "$choice" != "$MS_BASE" ] && [ "$(ms_usb_index "$choice")" -gt "$MS_USB_MAX" ] 2>/dev/null; then
      ms_ui_msg "$MS_TITLE" "$(ms_t "MiSTer legge le ROM solo da usb0..usb{1}.\n{2} non puo' essere usato." "$MS_USB_MAX" "$choice")"
      return 0
   fi
   MS_CFG_TARGET="$choice"
   dest=$(ms_dest_dir)
   if ! ms_prepare_dest; then
      MS_CFG_TARGET="$old"
      ms_ui_msg "$MS_TITLE" "$(ms_t "Destinazione non utilizzabile:\n{1}" "$MS_LAST_MSG")"
      return 0
   fi
   if ! ms_config_save; then
      MS_CFG_TARGET="$old"
      ms_ui_msg "$MS_TITLE" "$(ms_t "Errore nel salvataggio di {1}" "$MS_INI")"
      return 0
   fi
   eff=$(ms_effective_mame_dir)
   local asked=0 d n dirs=()
   if [ -n "$eff" ] && ! ms_same_dir "$eff" "$dest"; then
      asked=1
      if ms_ui_yesno "$MS_TITLE" "$(ms_t "Salvato: {1}\n\nMiSTer pero' usa {2} ({3} file), che ha priorita', e ignorera' {1}.\nVuoi spostare ora tutto il contenuto di {2} in {1}?" "$dest" "$eff" "$(ms_count_files "$eff")")"; then
         ms_run_migrate "$eff" "$dest"
      fi
   fi
   # other mame folders that still hold files MiSTer will not read
   # (list read first: the dialogs below need the terminal on stdin)
   mapfile -t dirs < <(ms_all_mame_dirs)
   for d in "${dirs[@]}"; do
      [ -d "$d" ] || continue
      ms_same_dir "$d" "$dest" && continue
      n=$(ms_count_files "$d")
      [ "$n" -gt 0 ] || continue
      if [ "$(ms_mister_mame_dir)" = "$d" ]; then continue; fi
      asked=1
      if ms_ui_yesno "$MS_TITLE" "$(ms_t "In {1} ci sono {2} file che MiSTer NON usa (usa {3}).\nVuoi spostarli in {4}?" "$d" "$n" "$(ms_mister_mame_dir)" "$dest")"; then
         ms_run_migrate "$d" "$dest"
      fi
   done
   if [ "$asked" = 0 ]; then
      ms_ui_msg "$MS_TITLE" "$(ms_t "Destinazione salvata: {1}\nMiSTer usera' questa cartella." "$dest")"
   fi
}

ms_run_migrate() {
   local src="$1" dst="$2" rc eff f
   ms_run_gauge "$(ms_t "Migrazione in corso")" ms_migrate "$src" "$dst"; rc=$?
   if [ -s "$MS_WORK/migrate_discarded.lst" ]; then
      local nd dev
      nd=$(wc -l < "$MS_WORK/migrate_discarded.lst" | tr -d ' ')
      dev="$(ms_device_name "$(ms_device_of "$src")")"
      awk -F'\t' '{print $1; print "    " $2}' "$MS_WORK/migrate_discarded.lst" > "$MS_WORK/migrate_discarded.view"
      ms_ui_text "$(ms_t "Duplicati scartati rimasti in {1} ({2})" "$dev" "$src")" "$MS_WORK/migrate_discarded.view"
      if ms_ui_yesno "$MS_TITLE" "$(ms_t "Ci sono {1} duplicati scartati in {2} ({3}):\ncopie peggiori (zip rovinato, MD5 o CRC diversi da quelli attesi, oppure piu' piccole) di ROM gia' presenti in {4}.\n\nEliminarli?\n  Si = vengono eliminati\n  No = restano in {3}" "$nd" "$dev" "$src" "$dst")"; then
         ms_t "Duplicati scartati eliminati: {1}" "$(ms_delete_discarded)" >> "$MS_WORK/migrate_report.txt"
         find "$src" -depth -type d 2>/dev/null | while IFS= read -r f; do rmdir -- "$f" 2>/dev/null; done
      else
         ms_t "Duplicati scartati mantenuti in {1}." "$src" >> "$MS_WORK/migrate_report.txt"
      fi
   fi
   eff=$(ms_effective_mame_dir)
   if [ -d "$src" ] && [ -n "$eff" ] && ms_same_dir "$eff" "$src"; then
      local ren
      ren="${src}_old_$(date +%Y%m%d_%H%M%S)"
      if ms_ui_yesno "$MS_TITLE" "$(ms_t "{1} contiene ancora file (conflitti o errori) e MiSTer continuerebbe a usarla.\nRinominarla in {2} (nulla viene cancellato)?" "$src" "${ren##*/}")"; then
         mv -- "$src" "$ren" && ms_t "Rinominata in {1}" "$ren" >> "$MS_WORK/migrate_report.txt"
      fi
   fi
   ms_t "Cartella usata ora da MiSTer: {1}" "$(ms_mister_mame_dir)" >> "$MS_WORK/migrate_report.txt"
   ms_ui_text "$(ms_t "Esito migrazione")" "$MS_WORK/migrate_report.txt"
   return $rc
}

ms_menu_migrate() {
   local args=() d src dst p
   clear 2>/dev/null
   ms_t "Ricerca delle cartelle mame in corso..."
   while IFS= read -r d; do
      args+=("$d" "$(ms_t "{1} file, {2}" "$(ms_count_files "$d")" "$(ms_human "$(ms_dir_bytes "$d")")")")
   done < <(ms_all_mame_dirs)
   if [ ${#args[@]} -eq 0 ]; then ms_ui_msg "$MS_TITLE" "$(ms_t "Nessuna cartella mame trovata.")"; return 0; fi
   src=$(ms_ui_menu "$(ms_t "Migrazione: sorgente")" "$(ms_t "Cartella da spostare (Attiva per MiSTer: {1})" "$(ms_mister_mame_dir)")" "${args[@]}") || return 0
   args=()
   for p in "$MS_BASE" $(ms_list_usb); do
      d=$(ms_dest_dir "$p")
      ms_same_dir "$d" "$src" && continue
      if [ "$p" != "$MS_BASE" ] && [ "$(ms_usb_index "$p")" -gt "$MS_USB_MAX" ] 2>/dev/null; then continue; fi
      args+=("$p" "$(ms_device_line "$p")")
   done
   if [ ${#args[@]} -eq 0 ]; then ms_ui_msg "$MS_TITLE" "$(ms_t "Nessuna destinazione disponibile.")"; return 0; fi
   p=$(ms_ui_menu "$(ms_t "Migrazione: destinazione")" "$(ms_t "Sposta {1} in <periferica>/games/mame" "$src")" "${args[@]}") || return 0
   dst=$(ms_dest_dir "$p")
   ms_ui_yesno "$MS_TITLE" "$(ms_t "Spostare tutto il contenuto di\n  {1}\nin\n  {2} ?\n\nOgni file viene copiato, riletto e confrontato (MD5) prima di eliminare l'originale." "$src" "$dst")" || return 0
   ms_run_migrate "$src" "$dst"
   if [ "$p" != "$MS_CFG_TARGET" ] && ms_ui_yesno "$MS_TITLE" "$(ms_t "Impostare {1} come destinazione predefinita delle ROM MAME?" "$(ms_device_name "$p")")"; then
      local old="$MS_CFG_TARGET"
      MS_CFG_TARGET="$p"
      ms_config_save || { MS_CFG_TARGET="$old"; ms_ui_msg "$MS_TITLE" "$(ms_t "Errore nel salvataggio.")"; }
   fi
}

ms_menu_unused() {
   local dirs=() args=() d dir act eff n
   mapfile -t dirs < <(ms_unused_dirs)
   eff=$(ms_mister_mame_dir)
   if [ ${#dirs[@]} -eq 0 ]; then
      ms_ui_msg "$MS_TITLE" "$(ms_t "Non ci sono ROM in cartelle che MiSTer non usa.\nCartella usata da MiSTer: {1}" "$eff")"
      return 0
   fi
   for d in "${dirs[@]}"; do
      args+=("$d" "$(ms_t "{1} file, {2}" "$(ms_count_files "$d")" "$(ms_human "$(ms_dir_bytes "$d")")")")
   done
   dir=$(ms_ui_menu "$(ms_t "ROM non usate da MiSTer")" "$(ms_t "MiSTer legge le ROM solo da: {1}\nQueste cartelle vengono ignorate:" "$eff")" "${args[@]}") || return 0
   n=$(ms_count_files "$dir")
   act=$(ms_ui_menu "$(ms_t "ROM non usate: {1}" "$dir")" "$(ms_t "{1} file in {2}.\nCartella usata da MiSTer: {3}" "$n" "$dir" "$eff")" \
      m "$(ms_t "Spostale nella cartella usata da MiSTer (consigliato)")" \
      d "$(ms_t "Elimina solo quelle gia' presenti (identiche) in {1}" "$eff")" \
      a "$(ms_t "Elimina TUTTO il contenuto di {1}" "$dir")") || return 0
   case "$act" in
      m) ms_ui_yesno "$MS_TITLE" "$(ms_t "Spostare {1} file da\n  {2}\na\n  {3} ?\nQuelle gia' presenti e identiche vengono solo eliminate da {2}." "$n" "$dir" "$eff")" || return 0
         ms_run_migrate "$dir" "$eff" ;;
      d) ms_ui_yesno "$MS_TITLE" "$(ms_t "Eliminare da {1} le ROM che esistono gia' identiche (MD5) in {2}?\nLe altre vengono tenute." "$dir" "$eff")" || return 0
         ms_run_gauge "$(ms_t "Eliminazione ROM non usate")" ms_delete_unused "$dir" dups
         ms_ui_text "$(ms_t "Esito")" "$MS_WORK/unused_report.txt" ;;
      a) ms_ui_yesno_no "$(ms_t "ATTENZIONE")" "$(ms_t "Eliminare DEFINITIVAMENTE tutti i {1} file ({2}) di\n  {3} ?\n\nLe ROM che non sono anche in {4} andranno perse e dovrai riscaricarle." "$n" "$(ms_human "$(ms_dir_bytes "$dir")")" "$dir" "$eff")" || return 0
         ms_run_gauge "$(ms_t "Eliminazione ROM non usate")" ms_delete_unused "$dir" all
         ms_ui_text "$(ms_t "Esito")" "$MS_WORK/unused_report.txt" ;;
   esac
}

ms_borders_label() {
   case "$MS_CFG_UI_BORDERS" in lines) ms_t "linee" ;; ascii) ms_t "semplici + - |" ;; *) ms_t "automatico" ;; esac
}

ms_menu_settings() {
   local c
   while true; do
      c=$(ms_ui_menu "$(ms_t "Impostazioni")" "$(ms_t "Le modifiche vengono salvate subito in\n{1}" "$MS_INI")" \
         md5 "$(ms_t "Verifica dimensione + MD5 (archive.org): {1}" "$(ms_onoff "$MS_CFG_VERIFY_MD5")")" \
         zip "$(ms_t "Test integrita' archivio zip: {1}" "$(ms_onoff "$MS_CFG_VERIFY_ZIP")")" \
         rb  "$(ms_t "Rilettura dal dispositivo dopo la scrittura: {1}" "$(ms_onoff "$MS_CFG_VERIFY_READBACK")")" \
         ret "$(ms_t "Tentativi per ogni ROM: {1}" "$MS_CFG_RETRIES")" \
         ic  "$(ms_t "Usa la destinazione anche in update_all_insertcoin: {1}" "$(ms_onoff "$MS_CFG_USE_IN_INSERTCOIN")")" \
         dup "$(ms_t "Elimina duplicati dopo il download: {1}" "$(ms_onoff "$MS_CFG_DUP_AFTER_DOWNLOAD")")" \
         ui  "$(ms_t "Finestre: {1}" "$([ "$MS_CFG_UI" = dialog ] && ms_t "classiche (solo tastiera)" || ms_t "nuove con mouse")")" \
         msp "$(ms_t "Velocita' del mouse: {1} (1 lento - 5 veloce)" "$MS_CFG_MOUSE_SPEED")" \
         brd "$(ms_t "Bordi delle finestre: {1}" "$(ms_borders_label)")") || return 0
      case "$c" in
         md5) MS_CFG_VERIFY_MD5=$(( 1 - MS_CFG_VERIFY_MD5 )) ;;
         zip) MS_CFG_VERIFY_ZIP=$(( 1 - MS_CFG_VERIFY_ZIP )) ;;
         rb)  MS_CFG_VERIFY_READBACK=$(( 1 - MS_CFG_VERIFY_READBACK )) ;;
         ret) MS_CFG_RETRIES=$(( MS_CFG_RETRIES % 5 + 1 )) ;;
         ic)  MS_CFG_USE_IN_INSERTCOIN=$(( 1 - MS_CFG_USE_IN_INSERTCOIN )) ;;
         dup) MS_CFG_DUP_AFTER_DOWNLOAD=$(( 1 - MS_CFG_DUP_AFTER_DOWNLOAD )) ;;
         ui)  if [ "$MS_CFG_UI" = dialog ]; then MS_CFG_UI=mouse; else MS_CFG_UI=dialog; fi ;;
         msp) MS_CFG_MOUSE_SPEED=$(( MS_CFG_MOUSE_SPEED % 5 + 1 )) ;;
         brd) case "$MS_CFG_UI_BORDERS" in auto) MS_CFG_UI_BORDERS=lines ;; lines) MS_CFG_UI_BORDERS=ascii ;; *) MS_CFG_UI_BORDERS=auto ;; esac ;;
      esac
      ms_config_save || ms_ui_msg "$MS_TITLE" "$(ms_t "Errore nel salvataggio di {1}" "$MS_INI")"
   done
}

ms_menu_history() {
   local c v="$MS_WORK/history.view"
   while true; do
      c=$(ms_ui_menu "$(ms_t "Storico, errori e registro")" "$(ms_t "Storico: {1}\nDatabase ROM: {2}" "$MS_HIST" "$MS_RDB")" \
         s "$(ms_t "Storico operazioni (riepiloghi, dal piu' recente)")" \
         e "$(ms_t "Errori registrati (dal piu' recente)")" \
         d "$(ms_t "Stato database ROM (verificate, non valide, mai verificate)")" \
         l "$(ms_t "Registro tecnico (ultime 300 righe)")") || return 0
      case "$c" in
         s) ms_hist_summary > "$v"; ms_ui_text "$(ms_t "Storico operazioni")" "$v" ;;
         e) { ms_hist_errors; } > "$v"; [ -s "$v" ] || ms_t "Nessun errore registrato." > "$v"
            ms_ui_text "$(ms_t "Errori registrati")" "$v" ;;
         d) clear 2>/dev/null; ms_t "Lettura database..."
            ms_romdb_stats "$(ms_dest_dir)" > "$v"; ms_ui_text "$(ms_t "Stato database ROM")" "$v" ;;
         l) if [ -f "$MS_LOG" ]; then tail -n 300 "$MS_LOG" > "$v"; ms_ui_text "$(ms_t "Registro tecnico")" "$v"
            else ms_ui_msg "$MS_TITLE" "$(ms_t "Registro vuoto.")"; fi ;;
      esac
   done
}

# ----- Insert-Coin setup menu ------------------------------------------------
ms_ui_checklist() {  # title text section -> saves the chosen options of that section
   local MS_T title="$1" text="$2" sec="$3" s k d label args=() out rc pairs=() on i
   while read -r s k d label; do
      [ "$k" = dualsdram ] && continue
      on=off; [ "$(ms_ic_get "$k")" = 1 ] && on=on
      ms_tv "$label"
      args+=("$k" "$MS_T" "$on")
   done < <(ms_ic_keys "$sec")
   if ms_have_dialog; then
      out=$(dialog --title "$title" --separate-output --checklist "$(ms_t "{1}\n(SPAZIO = attiva/disattiva, INVIO = salva)" "$text")" 22 76 14 "${args[@]}" 2>&1 1>&3); rc=$?
      [ $rc -eq 0 ] || return 1
   else
      local a sel=" "
      echo; echo "== $title =="; echo -e "$text"
      for (( i = 0; i < ${#args[@]}; i += 3 )); do
         [ "${args[i+2]}" = on ] && sel+="${args[i]} "
      done
      while true; do
         for (( i = 0; i < ${#args[@]}; i += 3 )); do
            case "$sel" in *" ${args[i]} "*) on="X" ;; *) on=" " ;; esac
            echo "  $(( i / 3 + 1 ))) [$on] ${args[i+1]}"
         done
         read -r -p "$(ms_tt "Numero da cambiare, S = salva, INVIO = annulla:") " a
         case "$a" in
            "") return 1 ;;
            s|S) break ;;
            *[!0-9]*) continue ;;
         esac
         i=$(( (a - 1) * 3 ))
         [ "$a" -ge 1 ] && [ "$i" -lt "${#args[@]}" ] || continue
         case "$sel" in *" ${args[i]} "*) sel="${sel/ ${args[i]} / }" ;; *) sel+="${args[i]} " ;; esac
      done
      out=$(for k in $sel; do echo "$k"; done)
   fi
   for (( i = 0; i < ${#args[@]}; i += 3 )); do
      if grep -qx -- "${args[i]}" <<< "$out"; then pairs+=("${args[i]}=1"); else pairs+=("${args[i]}=0"); fi
   done
   ms_ic_set "${pairs[@]}" || { ms_ui_msg "$MS_TITLE" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")"; return 1; }
   return 0
}

ms_nl() { ms_strip_ansi "$1" | awk '{ printf "%s%s", (NR > 1 ? "\\n" : ""), $0 }'; }   # file -> one line with \n (dialog)

ms_ic_sdram_label() { case "$1" in 1) echo "Dual SDRAM" ;; 2) ms_t "Single e Dual" ;; *) echo "Single SDRAM" ;; esac; }

ms_ic_summary() {  # what the update will do
   local s k d label
   ms_t "Cosa verra' fatto:"
   while read -r s k d label; do
      [ "$k" = dualsdram ] && continue
      [ "$(ms_ic_get "$k")" = 1 ] && echo " - $(ms_t "$label")"
   done < <(ms_ic_keys update)
   ms_t " - Core: {1}" "$(ms_ic_sdram_label "$(ms_ic_get dualsdram)")"
   echo
   ms_t "ROM MAME in: {1}" "$(ms_dest_dir)"
   ms_t "Neo Geo in: {1}" "$(ms_pack_dest neo)"
   ms_t "Game & Watch in: {1}" "$(ms_pack_dest gnw)"
}

ms_menu_pack_target() {
   local items=() u cur
   cur=$(ms_pack_target)
   items+=(same "$(ms_t "Come le ROM MAME ({1})" "$(ms_device_name "$MS_CFG_TARGET")")")
   items+=("$MS_BASE" "$(ms_t "micro SD ({1}/games)" "$MS_BASE")")
   while IFS= read -r u; do items+=("$u" "$(ms_device_name "$u") ($u/games)"); done < <(ms_list_usb)
   u=$(ms_ui_menu "$(ms_t "Neo Geo e Game & Watch")" "$(ms_t "Dove salvare le ROM Neo Geo e i Game & Watch.\nAttuale: {1} ({2})\n\nMiSTer usa la prima cartella NEOGEO / Game And Watch che trova (prima USB, poi SD): se cambi dispositivo i file gia' presenti vengono copiati, mai cancellati." "$(ms_device_name "$cur")" "$cur")" "${items[@]}") || return 0
   [ "$u" = same ] && u=""
   MS_CFG_PACK_TARGET="$u"
   ms_config_save || ms_ui_msg "$MS_TITLE" "$(ms_t "Errore nel salvataggio delle impostazioni.")"
}

ms_ic_pack_ui() {  # kind : asks for the copy when needed, then runs the job
   local dest
   ms_pack_info "$1"
   dest=$(ms_pack_dest "$1")
   if ! ms_pack_plan "$1" "$dest"; then ms_ui_msg "$PK_TITLE" "$MS_LAST_MSG"; return 1; fi
   MS_PACK_COPY_OK=0
   if [ -n "$MS_PACK_FROM" ]; then
      ms_ui_yesno "$PK_TITLE" "$(ms_t "Creando {1} MiSTer usera' questa cartella al posto di\n{2}\n\nPer non perdere nulla (BIOS, romsets.xml, giochi) i file di {2} vengono prima copiati e verificati in {1}. Gli originali NON vengono cancellati.\n\nProcedo?" "$dest" "$MS_PACK_FROM")" || return 1
      MS_PACK_COPY_OK=1
   fi
   ms_run_gauge "$(ms_t "Download {1}" "$PK_TITLE")" ms_pack_job "$1"
   local rc=$?
   ms_show_output "$(ms_t "Esito {1}" "$PK_TITLE")"
   return $rc
}

ms_ic_run_ui() {
   local r=0 mame neo gnw main
   [ -f "$MS_IC_DIR/run.sh" ] || { ms_ui_msg "$MS_TITLE" "$(ms_t "Insert-Coin non trovato in {1} (manca run.sh)." "$MS_IC_DIR")"; return 1; }
   ms_ic_summary > "$MS_WORK/ic_summary.txt"
   ms_ui_yesno "$(ms_t "Avvia aggiornamento Insert-Coin")" "$(ms_t "{1}\n\nProcedo?" "$(ms_nl "$MS_WORK/ic_summary.txt")")" || return 0
   if ! ms_run_gauge "$(ms_t "File di Insert-Coin (ultima versione ufficiale)")" ms_ic_install; then
      ms_show_output "$(ms_t "File di Insert-Coin: esito")"
      if ! ms_ic_installed || ! ms_ui_yesno "$MS_TITLE" "$(ms_t "Aggiornamento dei file di Insert-Coin non riuscito.\nProseguo con la versione gia' installata?")"; then
         return 1
      fi
      r=1
   fi
   mame=$(ms_ic_get mame_rom); neo=$(ms_ic_get neo_rom); gnw=$(ms_ic_get gnw_rom); main=$(ms_ic_get main_mister)
   rm -f -- "$MS_WORK/reboot_needed"
   clear 2>/dev/null
   ms_t "== Aggiornamento Insert-Coin (run.sh) =="
   ms_ic_run_upstream || r=1
   if ms_have_dialog; then read -r -t 15 -p "$(ms_tt "Premi INVIO per continuare (prosegue da solo fra 15 s)...")" _; echo; fi
   if [ "$mame" = 1 ]; then ms_run_gauge "$(ms_t "Download ROM MAME")" ms_download_all || r=1; ms_show_output "$(ms_t "Esito ROM MAME")"; fi
   if [ "$neo" = 1 ]; then ms_ic_pack_ui neo || r=1; fi
   if [ "$gnw" = 1 ]; then ms_ic_pack_ui gnw || r=1; fi
   if [ "$main" = 1 ]; then
      ms_ic_update_main > "$MS_WORK/last_run.txt" 2>&1 || r=1
      ms_ui_msg "Main MiSTer beta" "$(ms_nl "$MS_WORK/last_run.txt")"
   fi
   ms_hist_run INSERTCOIN "$(ms_t "aggiornamento completo: {1}" "$([ $r = 0 ] && ms_t "senza errori" || ms_t "con errori")")"
   if [ -f "$MS_WORK/reboot_needed" ]; then
      if ms_ui_yesno "$MS_TITLE" "$(ms_t "Il Main MiSTer e' stato aggiornato: serve un riavvio.\nRiavviare adesso?")"; then
         rm -f -- "$MS_WORK/reboot_needed"; sync; $MS_REBOOT_CMD
      fi
   else
      ms_ui_msg "$MS_TITLE" "$(ms_t "Aggiornamento Insert-Coin finito {1}.\nRegistro di run.sh: {2}/insertcoin_run.log" "$([ $r = 0 ] && ms_t "senza errori" || ms_t "con errori: vedi Storico, errori e registro")" "$MS_WORK")"
   fi
   return $r
}

ms_menu_insertcoin() {
   local c v
   ms_ic_recover
   if ! ms_ic_installed; then
      ms_ui_yesno "$MS_TITLE" "$(ms_t "Insert-Coin non e' installato in {1}.\nLo installo adesso? Scarico l'ultima versione ufficiale (lo stesso elenco di update_all)." "$MS_IC_DIR")" || return 1
      ms_ic_install_ui || return 1
   fi
   while true; do
      c=$(ms_ui_menu "$(ms_t "Insert-Coin: setup e aggiornamento")" "$(ms_t "Le scelte vengono salvate in setup.ini di Insert-Coin.\nLe ROM (MAME, Neo Geo, Game & Watch) vanno nella cartella che MiSTer usa davvero (SD o USB).")" \
         1 "$(ms_t "Cosa aggiornare (MRA, core, ROM, Main beta)")" \
         2 "$(ms_t "Core: {1}" "$(ms_ic_sdram_label "$(ms_ic_get dualsdram)")")" \
         3 "$(ms_t "Core console da aggiornare")" \
         4 "$(ms_t "Pulizia")" \
         5 "$(ms_t "Cartelle e categorie del menu")" \
         6 "$(ms_t "Neo Geo e Game & Watch su: {1}" "$(ms_device_name "$(ms_pack_target)")")" \
         7 "$(ms_t "Ripristina i valori predefiniti di Insert-Coin")" \
         N "$(ms_t "Scarica solo le ROM Neo Geo")" \
         G "$(ms_t "Scarica solo i Game & Watch")" \
         U "$(ms_t "Installa / aggiorna i file di Insert-Coin (ufficiale)")" \
         R "$(ms_t "AVVIA AGGIORNAMENTO INSERT-COIN")" \
         0 "$(ms_t "Indietro")") || break
      case "$c" in
         1) ms_ui_checklist "$(ms_t "Cosa aggiornare")" "$(ms_t "Opzioni di aggiornamento di Insert-Coin")" update ;;
         2) v=$(ms_ui_menu "$(ms_t "Core Single/Dual SDRAM")" "$(ms_t "Quali core arcade installare")" \
               0 "Single SDRAM" 1 "Dual SDRAM" 2 "$(ms_t "Entrambi (Single e Dual)")") || continue
            ms_ic_set "dualsdram=$v" || ms_ui_msg "$MS_TITLE" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")" ;;
         3) ms_ui_checklist "$(ms_t "Core console")" "$(ms_t "Core console da aggiornare")" console ;;
         4) ms_ui_checklist "$(ms_t "Pulizia")" "$(ms_t "File e core da eliminare durante l'aggiornamento")" clean ;;
         5) ms_ui_checklist "$(ms_t "Cartelle e categorie")" "$(ms_t "Come organizzare il menu Insert-Coin")" folder ;;
         6) ms_menu_pack_target ;;
         7) ms_ui_yesno_no "$MS_TITLE" "$(ms_t "Riportare tutte le opzioni di Insert-Coin ai valori predefiniti?")" &&
               { ms_ic_reset || ms_ui_msg "$MS_TITLE" "$(ms_t "Errore: {1}" "$MS_LAST_MSG")"; } ;;
         N) ms_ic_pack_ui neo ;;
         G) ms_ic_pack_ui gnw ;;
         U) ms_ic_install_ui ;;
         R) ms_ic_run_ui ;;
         0) break ;;
      esac
   done
}

ms_status_text() {
   local eff
   eff=$(ms_effective_mame_dir)
   ms_t "Destinazione: {1} [{2}]" "$(ms_dest_dir)" "$(ms_device_name "$MS_CFG_TARGET")"
   [ -n "$eff" ] || eff="$(ms_t "nessuna (verra' creata)")"
   ms_t "Usata da MiSTer: {1}" "$eff"
   ms_status_warnings
}

ms_main_menu() {
   local c vm
   mkdir -p "$MS_WORK" 2>/dev/null
   exec 3>&1
   ms_lang_first
   while true; do
      ms_config_load
      c=$(MS_UI_FLAG="L:$MS_LANG_ON" ms_ui_menu "$MS_TITLE v$MS_VERSION" "$(ms_status_text)" \
         1 "$(ms_t "Scegli destinazione (micro SD / USB)")" \
         2 "$(ms_t "Scarica / aggiorna ROM MAME (solo MAME)")" \
         I "$(ms_t "Insert-Coin: setup e aggiornamento (core, MRA, Neo Geo...)")" \
         C "$(ms_t "Impostazioni CRT (uscita VGA 15/31 kHz)")" \
         G "$(ms_t "Gestione risorse: file SD / USB, editor di testo, formatta USB")" \
         3 "$(ms_t "Verifica integrita' ROM presenti")" \
         4 "$(ms_t "Cerca ed elimina duplicati")" \
         5 "$(ms_t "Migra cartella games/mame su un'altra periferica")" \
         6 "$(ms_t "ROM non usate da MiSTer (es. su SD): sposta o elimina")" \
         7 "$(ms_t "Verifica file MRA")" \
         8 "$(ms_t "Impostazioni")" \
         9 "$(ms_t "Storico, errori e registro")" \
         L "Lingua / Language: $(ms_lang_name "$MS_LANG_ON")" \
         0 "$(ms_t "Esci")") || break
      case "$c" in
         1) ms_menu_device ;;
         I) ms_menu_insertcoin ;;
         C) ms_menu_crt ;;
         G) ms_menu_files ;;
         L) ms_menu_language ;;
         2) ms_run_gauge "$(ms_t "Download ROM MAME")" ms_download_all
            ms_show_output "$(ms_t "Esito download")" ;;
         3) vm=$(ms_ui_menu "$(ms_t "Verifica integrita' ROM")" "$(ms_t "La verifica veloce rilegge solo le ROM nuove o cambiate dall'ultimo controllo (database).\nQuella completa rilegge tutto (lenta).")" \
               quick "$(ms_t "Veloce: solo ROM nuove o cambiate (consigliata)")" \
               full  "$(ms_t "Completa: rilegge e ricontrolla tutte le ROM")") || continue
            if ! ms_run_gauge "$(ms_t "Verifica integrita' ROM")" ms_verify_existing "$vm" && [ -s "$MS_WORK/bad.lst" ]; then
               ms_ui_text "$(ms_t "ROM da riscaricare")" "$MS_WORK/bad.lst"
               if ms_ui_yesno "$MS_TITLE" "$(ms_t "Riscaricare le {1} ROM non valide?\nIl file attuale viene sostituito solo se il nuovo e' corretto." "$(wc -l < "$MS_WORK/bad.lst" | tr -d ' ')")"; then
                  ms_run_gauge "$(ms_t "Nuovo download ROM non valide")" ms_redownload_bad
                  ms_show_output "$(ms_t "Esito nuovo download")"
               fi
            else
               ms_show_output "$(ms_t "Esito verifica")"
            fi ;;
         4) if ms_run_gauge "$(ms_t "Analisi duplicati in corso")" ms_dup_scan; then
               ms_ui_text "$(ms_t "Duplicati")" "$MS_WORK/dup_report.txt"
               if ms_ui_yesno "$MS_TITLE" "$(ms_t "Eliminare i {1} file elencati?\n(Vengono tenute le copie nella cartella usata da MiSTer.)" "$(wc -l < "$MS_WORK/dup_delete.lst" | tr -d ' ')")"; then
                  ms_dup_delete > "$MS_WORK/last_run.txt" 2>&1
                  ms_ui_msg "$MS_TITLE" "$(ms_strip_ansi "$MS_WORK/last_run.txt")"
               fi
            else
               ms_ui_text "$(ms_t "Duplicati")" "$MS_WORK/dup_report.txt"
            fi ;;
         5) ms_menu_migrate ;;
         6) ms_menu_unused ;;
         7) ms_run_gauge "$(ms_t "Verifica file MRA")" ms_check_mra
            ms_ui_text "$(ms_t "Verifica MRA")" "$MS_WORK/mra_report.txt" ;;
         8) ms_menu_settings ;;
         9) ms_menu_history ;;
         0) break ;;
      esac
   done
   clear 2>/dev/null
}

# =============================================================================
#  Entry point
# =============================================================================
ms_main() {
   case "${1:-}" in ""|--insertcoin|--crt|--language|--files|--edit) MS_WINDOWS=1 ;; esac
   ms_config_load
   ms_ic_recover
   rm -f -- "$MS_WORK"/.ui_failed.* 2>/dev/null
   case "${1:-}" in
      "")               ms_crt_check_pending; ms_main_menu ;;
      --download)       ms_download_all ;;
      --verify)         if [ "${2:-}" = "--full" ]; then ms_verify_existing full; else ms_verify_existing quick; fi; local rc=$?; [ -s "$MS_WORK/bad.lst" ] && cat "$MS_WORK/bad.lst"; return $rc ;;
      --duplicates)     ms_dup_scan; cat "$MS_WORK/dup_report.txt"; [ "${2:-}" = "--yes" ] && ms_dup_delete; return 0 ;;
      --check-mra)      ms_check_mra; local rc=$?; cat "$MS_WORK/mra_report.txt"; return $rc ;;
      --insertcoin)     exec 3>&1; ms_menu_insertcoin ;;
      --ic-update)      ms_ic_update ;;
      --ic-install)     ms_ic_install ;;
      --crt)            exec 3>&1; ms_menu_crt ;;
      --language)       exec 3>&1; mkdir -p "$MS_WORK" 2>/dev/null
                        if [ -z "${2:-}" ]; then ms_menu_language
                        elif ms_lang_valid "$2"; then ms_lang_set "$2"; ms_t "Lingua: {1}" "$(ms_lang_name "$2" console)"
                        else ms_t "Lingua non valida: {1} (it, en, es, fr, de, zh, ja)" "$2"; return 2; fi ;;
      --files)          ms_menu_files ;;
      --edit)           ms_edit_file "${2:-}" ;;
      --crt-off)        rm -f -- "$MS_WORK/crt_pending"; ms_crt_write off && ms_t "Impostazioni CRT tolte da {1}" "$MS_MISTER_INI" ;;
      --neogeo)         MS_PACK_COPY_OK=0; [ "${2:-}" = "--copy" ] && MS_PACK_COPY_OK=1; ms_pack_job neo ;;
      --gnw)            MS_PACK_COPY_OK=0; [ "${2:-}" = "--copy" ] && MS_PACK_COPY_OK=1; ms_pack_job gnw ;;
      --history)        ms_t "== Storico operazioni =="; ms_hist_summary; echo; ms_t "== Errori =="; ms_hist_errors ;;
      --db-status)      ms_romdb_stats "$(ms_dest_dir)" ;;
      --print-mame-dir) ms_mister_mame_dir ;;
      --print-dest)     ms_dest_dir ;;
      --status)         ms_status_text ;;
      -h|--help)        sed -n '3,/^# =====/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//' ;;
      *)                ms_t "Opzione sconosciuta: {1} (usa --help)" "$1"; return 2 ;;
   esac
}

# ----- texts: Italian (the key) and its translations, one per line -----------
# "\\n" = new line, {1} {2} or %s %d = values. The Italian texts are plain ASCII
# (they are the keys); accents are taken away when the console cannot show them.
ms_lang_table() {
   cat <<'LANGEOF'
it: {1} di {2}
en: {1} of {2}
es: {1} de {2}
fr: {1} sur {2}
de: {1} von {2}
zh: {1} / {2}
ja: {1} / {2}

it: {1}\nfile in corso: {2}
en: {1}\ncurrent file: {2}
es: {1}\narchivo actual: {2}
fr: {1}\nfichier en cours : {2}
de: {1}\naktuelle Datei: {2}
zh: {1}\n当前文件：{2}
ja: {1}\n現在のファイル：{2}

it: ATTENZIONE: {1} ({2}) non e' collegato/montato.
en: WARNING: {1} ({2}) is not connected/mounted.
es: ATENCIÓN: {1} ({2}) no está conectado/montado.
fr: ATTENTION : {1} ({2}) n'est pas connecté/monté.
de: ACHTUNG: {1} ({2}) ist nicht angeschlossen/eingebunden.
zh: 警告：{1} ({2}) 未连接或未挂载。
ja: 警告：{1} ({2}) は接続またはマウントされていません。

it: ATTENZIONE: MiSTer cerca le ROM solo su usb0..usb{1}: {2} viene ignorato.
en: WARNING: MiSTer looks for ROMs only on usb0..usb{1}: {2} is ignored.
es: ATENCIÓN: MiSTer busca las ROM solo en usb0..usb{1}: {2} se ignora.
fr: ATTENTION : MiSTer cherche les ROM seulement sur usb0..usb{1} : {2} est ignoré.
de: ACHTUNG: MiSTer sucht ROMs nur auf usb0..usb{1}: {2} wird ignoriert.
zh: 警告：MiSTer 只在 usb0..usb{1} 中查找 ROM：{2} 会被忽略。
ja: 警告：MiSTer は usb0..usb{1} だけで ROM を探します：{2} は無視されます。

it: ATTENZIONE: MiSTer usa {1} (ha priorita') e NON {2}.
en: WARNING: MiSTer uses {1} (it has priority) and NOT {2}.
es: ATENCIÓN: MiSTer usa {1} (tiene prioridad) y NO {2}.
fr: ATTENTION : MiSTer utilise {1} (prioritaire) et NON {2}.
de: ACHTUNG: MiSTer benutzt {1} (hat Vorrang) und NICHT {2}.
zh: 警告：MiSTer 使用 {1}（优先），而不是 {2}。
ja: 警告：MiSTer は {2} ではなく {1}（優先）を使います。

it:   Usa 'Migra cartella games/mame' per spostare tutto nella destinazione.
en:   Use 'Move the games/mame folder' to move everything to the destination.
es:   Usa 'Mover la carpeta games/mame' para llevar todo al destino.
fr:   Utilisez 'Déplacer le dossier games/mame' pour tout mettre dans la destination.
de:   Mit 'Ordner games/mame verschieben' alles an das Ziel bringen.
zh:   请用"移动 games/mame 文件夹"把所有内容移到目标位置。
ja:   すべてを保存先へ移すには「games/mame フォルダを移動」を使ってください。

it: Nota: {1} non esiste ancora (verra' creata). Ora MiSTer usa {2}.
en: Note: {1} does not exist yet (it will be created). MiSTer now uses {2}.
es: Nota: {1} no existe todavía (se creará). Ahora MiSTer usa {2}.
fr: Note : {1} n'existe pas encore (il sera créé). MiSTer utilise maintenant {2}.
de: Hinweis: {1} gibt es noch nicht (wird angelegt). MiSTer benutzt jetzt {2}.
zh: 注意：{1} 还不存在（将会创建）。MiSTer 目前使用 {2}。
ja: 注意：{1} はまだありません（作成されます）。MiSTer は現在 {2} を使います。

it: Nota: {1} e {2} sono lo stesso disco ({3}) montato due volte: viene contato una volta sola.
en: Note: {1} and {2} are the same disk ({3}) mounted twice: it is counted only once.
es: Nota: {1} y {2} son el mismo disco ({3}) montado dos veces: se cuenta una sola vez.
fr: Note : {1} et {2} sont le même disque ({3}) monté deux fois : il est compté une seule fois.
de: Hinweis: {1} und {2} sind dieselbe Disk ({3}), zweimal eingebunden: sie wird nur einmal gezählt.
zh: 注意：{1} 和 {2} 是同一个磁盘 ({3})，被挂载了两次：只计算一次。
ja: 注意：{1} と {2} は二重にマウントされた同じディスク ({3}) です：一度だけ数えます。

it: Nota: {1} file in {2} NON sono usati da MiSTer (voce 6 per spostarli o eliminarli).
en: Note: {1} files in {2} are NOT used by MiSTer (item 6 moves or deletes them).
es: Nota: {1} archivos en {2} NO los usa MiSTer (opción 6 para moverlos o borrarlos).
fr: Note : {1} fichiers dans {2} ne sont PAS utilisés par MiSTer (option 6 pour les déplacer ou les effacer).
de: Hinweis: {1} Dateien in {2} werden von MiSTer NICHT benutzt (Punkt 6: verschieben oder löschen).
zh: 注意：{2} 中有 {1} 个文件 MiSTer 不会使用（用第 6 项移动或删除）。
ja: 注意：{2} の {1} 個のファイルは MiSTer で使われません（項目 6 で移動または削除）。

it: python non disponibile
en: python not available
es: python no disponible
fr: python non disponible
de: python nicht verfügbar
zh: 没有可用的 python
ja: python が使えません

it: archivio zip danneggiato
en: damaged zip archive
es: archivo zip estropeado
fr: archive zip endommagée
de: beschädigtes zip-Archiv
zh: zip 压缩包已损坏
ja: 壊れた zip ファイル

it: zip integro con tutti i CRC richiesti dagli MRA (%d/%d)
en: good zip with every CRC the MRAs ask for (%d/%d)
es: zip correcto con todos los CRC que piden los MRA (%d/%d)
fr: zip correct avec tous les CRC demandés par les MRA (%d/%d)
de: zip in Ordnung, mit allen von den MRAs verlangten CRCs (%d/%d)
zh: zip 正常，包含 MRA 要求的所有 CRC (%d/%d)
ja: zip は正常、MRA が必要とする CRC がすべてあります (%d/%d)

it: zip integro e piu grande della copia archive.org (merge)
en: good zip, bigger than the archive.org copy (merged)
es: zip correcto y más grande que la copia de archive.org (merge)
fr: zip correct et plus grand que la copie archive.org (merge)
de: zip in Ordnung und größer als die Kopie von archive.org (Merge)
zh: zip 正常，比 archive.org 的版本大（合并版）
ja: zip は正常、archive.org 版より大きい（統合版）

it: zip integro ma mancano CRC richiesti dagli MRA (%d/%d)
en: good zip, but CRCs the MRAs ask for are missing (%d/%d)
es: zip correcto pero faltan CRC que piden los MRA (%d/%d)
fr: zip correct mais il manque des CRC demandés par les MRA (%d/%d)
de: zip in Ordnung, aber es fehlen von den MRAs verlangte CRCs (%d/%d)
zh: zip 正常，但缺少 MRA 要求的部分 CRC (%d/%d)
ja: zip は正常ですが、MRA が必要とする CRC が不足 (%d/%d)

it: zip integro ma diverso da archive.org e nessun CRC negli MRA per verificarlo
en: good zip, but different from archive.org and no CRC in the MRAs to check it
es: zip correcto pero distinto de archive.org y sin CRC en los MRA para comprobarlo
fr: zip correct mais différent d'archive.org et aucun CRC dans les MRA pour le vérifier
de: zip in Ordnung, aber anders als archive.org und kein CRC in den MRAs zum Prüfen
zh: zip 正常，但与 archive.org 不同，MRA 中也没有可核对的 CRC
ja: zip は正常ですが archive.org と異なり、確認できる CRC が MRA にありません

it: Database ROM: {1}
en: ROM database: {1}
es: Base de datos de ROM: {1}
fr: Base de données ROM : {1}
de: ROM-Datenbank: {1}
zh: ROM 数据库：{1}
ja: ROM データベース：{1}

it: Cartella: {1}
en: Folder: {1}
es: Carpeta: {1}
fr: Dossier : {1}
de: Ordner: {1}
zh: 文件夹：{1}
ja: フォルダ：{1}

it: ROM nell'elenco Insert-Coin: {1}
en: ROMs in the Insert-Coin list: {1}
es: ROM en la lista de Insert-Coin: {1}
fr: ROM dans la liste Insert-Coin : {1}
de: ROMs in der Insert-Coin-Liste: {1}
zh: Insert-Coin 列表中的 ROM：{1}
ja: Insert-Coin リストの ROM：{1}

it:   verificate e corrette: {1}
en:   checked and good: {1}
es:   comprobadas y correctas: {1}
fr:   vérifiées et correctes : {1}
de:   geprüft und in Ordnung: {1}
zh:   已检查且正常：{1}
ja:   確認済みで正常：{1}

it:   non valide (da riscaricare): {1}
en:   not valid (to download again): {1}
es:   no válidas (hay que descargarlas de nuevo): {1}
fr:   non valides (à retélécharger) : {1}
de:   ungültig (neu herunterzuladen): {1}
zh:   无效（需要重新下载）：{1}
ja:   無効（再ダウンロードが必要）：{1}

it:   presenti ma mai verificate: {1}
en:   present but never checked: {1}
es:   presentes pero nunca comprobadas: {1}
fr:   présentes mais jamais vérifiées : {1}
de:   vorhanden, aber nie geprüft: {1}
zh:   存在但从未检查：{1}
ja:   あるが未確認：{1}

it:   mancanti: {1}
en:   missing: {1}
es:   faltan: {1}
fr:   manquantes : {1}
de:   fehlend: {1}
zh:   缺少：{1}
ja:   不足：{1}

it: Ultima verifica: {1}
en: Last check: {1}
es: Última comprobación: {1}
fr: Dernière vérification : {1}
de: Letzte Prüfung: {1}
zh: 上次检查：{1}
ja: 前回の確認：{1}

it: mai
en: never
es: nunca
fr: jamais
de: nie
zh: 从未
ja: なし

it: ROM non valide:
en: ROMs not valid:
es: ROM no válidas:
fr: ROM non valides :
de: Ungültige ROMs:
zh: 无效的 ROM：
ja: 無効な ROM：

it: VERIFICA
en: CHECK
es: COMPROBAR
fr: VÉRIFIER
de: PRÜFUNG
zh: 检查
ja: 確認

it: RISCARICA
en: REDOWNLOAD
es: REDESCARGA
fr: RETÉLÉCH.
de: NEU GELADEN
zh: 重新下载
ja: 再取得

it: DUPLICATI
en: DUPLICATES
es: DUPLICADOS
fr: DOUBLONS
de: DUPLIKATE
zh: 重复文件
ja: 重複

it: MIGRAZIONE
en: MOVE
es: MIGRACIÓN
fr: MIGRATION
de: UMZUG
zh: 移动
ja: 移動

it: NON_USATE
en: NOT_USED
es: SIN_USO
fr: NON_UTILIS.
de: UNBENUTZT
zh: 未使用
ja: 未使用

it: Storico vuoto.
en: The history is empty.
es: El historial está vacío.
fr: L'historique est vide.
de: Der Verlauf ist leer.
zh: 历史记录为空。
ja: 履歴は空です。

it: file vuoto o mancante
en: empty or missing file
es: archivo vacío o ausente
fr: fichier vide ou absent
de: Datei leer oder nicht vorhanden
zh: 文件为空或缺失
ja: ファイルが空、またはありません

it: dimensione errata ({1} invece di {2})
en: wrong size ({1} instead of {2})
es: dimensión incorrecta ({1} en vez de {2})
fr: taille incorrecte ({1} au lieu de {2})
de: falsche Größe ({1} statt {2})
zh: 大小错误（{1}，应为 {2}）
ja: サイズが違います（{1}、正しくは {2}）

it: MD5 errato
en: wrong MD5
es: MD5 incorrecto
fr: MD5 incorrect
de: falsche MD5
zh: MD5 错误
ja: MD5 が違います

it: nome non valido
en: name not valid
es: nombre no válido
fr: nom non valide
de: ungültiger Name
zh: 名称无效
ja: 名前が無効です

it: gia' presente
en: already present
es: ya presente
fr: déjà présent
de: schon vorhanden
zh: 已存在
ja: すでにあります

it: impossibile creare {1}
en: cannot create {1}
es: no se puede crear {1}
fr: impossible de créer {1}
de: {1} kann nicht angelegt werden
zh: 无法创建 {1}
ja: {1} を作成できません

it: download fallito
en: download failed
es: descarga fallida
fr: échec du téléchargement
de: Download fehlgeschlagen
zh: 下载失败
ja: ダウンロードに失敗しました

it: rilettura diversa dai dati scritti
en: data read back differ from data written
es: los datos releídos no coinciden con los escritos
fr: les données relues diffèrent des données écrites
de: gelesene Daten weichen von den geschriebenen ab
zh: 读回的数据与写入的数据不同
ja: 読み直したデータが書き込んだデータと違います

it: spostamento in {1} fallito
en: moving to {1} failed
es: no se pudo mover a {1}
fr: échec du déplacement vers {1}
de: Verschieben nach {1} fehlgeschlagen
zh: 移动到 {1} 失败
ja: {1} への移動に失敗しました

it: file finale non valido
en: final file not valid
es: archivo final no válido
fr: fichier final non valide
de: fertige Datei ungültig
zh: 最终文件无效
ja: 完成したファイルが無効です

it: scaricata e verificata
en: downloaded and checked
es: descargada y comprobada
fr: téléchargée et vérifiée
de: heruntergeladen und geprüft
zh: 已下载并检查
ja: ダウンロードと確認が完了

it: scaricata e verificata (tentativo {1})
en: downloaded and checked (attempt {1})
es: descargada y comprobada (intento {1})
fr: téléchargée et vérifiée (essai {1})
de: heruntergeladen und geprüft (Versuch {1})
zh: 已下载并检查（第 {1} 次尝试）
ja: ダウンロードと確認が完了（{1} 回目）

it: {1} ({2}) non e' montato: collegalo o cambia destinazione.
en: {1} ({2}) is not mounted: connect it or change destination.
es: {1} ({2}) no está montado: conéctalo o cambia el destino.
fr: {1} ({2}) n'est pas monté : connectez-le ou changez de destination.
de: {1} ({2}) ist nicht eingebunden: anschließen oder ein anderes Ziel wählen.
zh: {1} ({2}) 未挂载：请连接它或更换目标位置。
ja: {1} ({2}) がマウントされていません：接続するか保存先を変えてください。

it: test di scrittura/lettura fallito su {1} (dispositivo in sola lettura o difettoso?)
en: write/read test failed on {1} (device read-only or faulty?)
es: la prueba de escritura/lectura falló en {1} (¿dispositivo de solo lectura o defectuoso?)
fr: échec du test d'écriture/lecture sur {1} (périphérique en lecture seule ou défectueux ?)
de: Schreib-/Lesetest auf {1} fehlgeschlagen (Gerät schreibgeschützt oder defekt?)
zh: 在 {1} 上的读写测试失败（设备只读或有故障？）
ja: {1} の読み書きテストに失敗しました（読み取り専用または故障？）

it: Errore: {1}
en: Error: {1}
es: Error: {1}
fr: Erreur : {1}
de: Fehler: {1}
zh: 错误：{1}
ja: エラー：{1}

it: Errore: elenco ROM non disponibile.
en: Error: ROM list not available.
es: Error: lista de ROM no disponible.
fr: Erreur : liste des ROM non disponible.
de: Fehler: ROM-Liste nicht verfügbar.
zh: 错误：ROM 列表不可用。
ja: エラー：ROM リストを利用できません。

it: Metadati archive.org caricati: controllo dimensione + MD5 attivo.
en: archive.org data loaded: size + MD5 check is on.
es: Datos de archive.org cargados: control de dimensión + MD5 activo.
fr: Données archive.org chargées : contrôle taille + MD5 actif.
de: archive.org-Daten geladen: Prüfung von Größe + MD5 aktiv.
zh: 已载入 archive.org 数据：启用大小 + MD5 检查。
ja: archive.org のデータを読み込みました：サイズ + MD5 の確認が有効です。

it: Metadati archive.org non disponibili: solo controllo zip e rilettura.
en: archive.org data not available: only zip test and read back.
es: Datos de archive.org no disponibles: solo prueba zip y relectura.
fr: Données archive.org non disponibles : seulement test zip et relecture.
de: archive.org-Daten nicht verfügbar: nur zip-Test und Kontroll-Lesen.
zh: archive.org 数据不可用：只做 zip 测试和读回检查。
ja: archive.org のデータがありません：zip テストと読み直しだけ行います。

it: Spazio insufficiente su {1}: servono {2}, liberi {3}.
en: Not enough space on {1}: {2} needed, {3} free.
es: Espacio insuficiente en {1}: hacen falta {2}, libres {3}.
fr: Espace insuffisant sur {1} : il faut {2}, libre {3}.
de: Zu wenig Platz auf {1}: {2} nötig, {3} frei.
zh: {1} 空间不足：需要 {2}，剩余 {3}。
ja: {1} の空き容量が不足：必要 {2}、空き {3}。

it: Download ROM MAME in {1} ({2} ROM nell'elenco, da scaricare circa {3})
en: Downloading MAME ROMs to {1} ({2} ROMs in the list, about {3} to download)
es: Descarga de ROM MAME en {1} ({2} ROM en la lista, por descargar unos {3})
fr: Téléchargement des ROM MAME dans {1} ({2} ROM dans la liste, environ {3} à télécharger)
de: Download der MAME-ROMs nach {1} ({2} ROMs in der Liste, etwa {3} zu laden)
zh: 正在把 MAME ROM 下载到 {1}（列表中有 {2} 个 ROM，约需下载 {3}）
ja: MAME ROM を {1} にダウンロードします（リストに {2} 個、約 {3} が必要）

it: Controllo ROM presenti ({1}/{2})
en: Checking the ROMs present ({1}/{2})
es: Control de las ROM presentes ({1}/{2})
fr: Contrôle des ROM présentes ({1}/{2})
de: Vorhandene ROMs werden geprüft ({1}/{2})
zh: 正在检查已有的 ROM ({1}/{2})
ja: 既存の ROM を確認中 ({1}/{2})

it: ROM {1} di {2}: {3}\nscaricate {4} - gia' presenti {5} - errori {6}
en: ROM {1} of {2}: {3}\ndownloaded {4} - already present {5} - errors {6}
es: ROM {1} de {2}: {3}\ndescargadas {4} - ya presentes {5} - errores {6}
fr: ROM {1} sur {2} : {3}\ntéléchargées {4} - déjà présentes {5} - erreurs {6}
de: ROM {1} von {2}: {3}\ngeladen {4} - schon vorhanden {5} - Fehler {6}
zh: ROM {1} / {2}：{3}\n已下载 {4} - 已存在 {5} - 错误 {6}
ja: ROM {1} / {2}：{3}\nダウンロード {4} - 既存 {5} - エラー {6}

it: presente
en: present
es: presente
fr: présente
de: vorhanden
zh: 存在
ja: あり

it: ERRORE: {1}
en: ERROR: {1}
es: ERROR: {1}
fr: ERREUR : {1}
de: FEHLER: {1}
zh: 错误：{1}
ja: エラー：{1}

it: Fatto
en: Done
es: Hecho
fr: Terminé
de: Fertig
zh: 完成
ja: 完了

it: Fine: {1} scaricate e verificate, {2} gia' presenti, {3} errori.
en: Finished: {1} downloaded and checked, {2} already present, {3} errors.
es: Fin: {1} descargadas y comprobadas, {2} ya presentes, {3} errores.
fr: Fin : {1} téléchargées et vérifiées, {2} déjà présentes, {3} erreurs.
de: Fertig: {1} heruntergeladen und geprüft, {2} schon vorhanden, {3} Fehler.
zh: 结束：已下载并检查 {1}，已存在 {2}，错误 {3}。
ja: 終了：ダウンロードと確認 {1}、既存 {2}、エラー {3}。

it: ROM non scaricate: {1}
en: ROMs not downloaded: {1}
es: ROM no descargadas: {1}
fr: ROM non téléchargées : {1}
de: Nicht heruntergeladene ROMs: {1}
zh: 未下载的 ROM：{1}
ja: ダウンロードできなかった ROM：{1}

it: Elenco errori: {1}/failed.lst
en: Error list: {1}/failed.lst
es: Lista de errores: {1}/failed.lst
fr: Liste des erreurs : {1}/failed.lst
de: Fehlerliste: {1}/failed.lst
zh: 错误列表：{1}/failed.lst
ja: エラー一覧：{1}/failed.lst

it: Nel database: {1} ROM presenti mai verificate, {2} segnate non valide (usa 'Verifica integrita' ROM').
en: In the database: {1} ROMs present but never checked, {2} marked not valid (use 'Check ROM integrity').
es: En la base de datos: {1} ROM presentes nunca comprobadas, {2} marcadas no válidas (usa 'Comprobar integridad de las ROM').
fr: Dans la base : {1} ROM présentes jamais vérifiées, {2} marquées non valides (utilisez 'Vérifier l'intégrité des ROM').
de: In der Datenbank: {1} ROMs vorhanden, aber nie geprüft, {2} als ungültig markiert ('ROMs prüfen' benutzen).
zh: 数据库中：{1} 个 ROM 存在但从未检查，{2} 个标记为无效（请用"检查 ROM 完整性"）。
ja: データベース：未確認の ROM {1} 個、無効とされた ROM {2} 個（「ROM の整合性を確認」を使ってください）。

it: {1}: {2} scaricate, {3} gia' presenti, {4} errori ({5} mai verificate, {6} non valide nel database)
en: {1}: {2} downloaded, {3} already present, {4} errors ({5} never checked, {6} not valid in the database)
es: {1}: {2} descargadas, {3} ya presentes, {4} errores ({5} nunca comprobadas, {6} no válidas en la base de datos)
fr: {1} : {2} téléchargées, {3} déjà présentes, {4} erreurs ({5} jamais vérifiées, {6} non valides dans la base)
de: {1}: {2} geladen, {3} schon vorhanden, {4} Fehler ({5} nie geprüft, {6} ungültig in der Datenbank)
zh: {1}：已下载 {2}，已存在 {3}，错误 {4}（数据库中从未检查 {5}，无效 {6}）
ja: {1}：ダウンロード {2}、既存 {3}、エラー {4}（データベース：未確認 {5}、無効 {6}）

it: {1} non esiste.
en: {1} does not exist.
es: {1} no existe.
fr: {1} n'existe pas.
de: {1} gibt es nicht.
zh: {1} 不存在。
ja: {1} がありません。

it: Metadati archive.org non disponibili: solo test zip.
en: archive.org data not available: only the zip test.
es: Datos de archive.org no disponibles: solo prueba zip.
fr: Données archive.org non disponibles : seulement test zip.
de: archive.org-Daten nicht verfügbar: nur zip-Test.
zh: archive.org 数据不可用：只做 zip 测试。
ja: archive.org のデータがありません：zip テストだけ行います。

it: Lettura database e dimensioni dei file...
en: Reading the database and the file sizes...
es: Leyendo la base de datos y los archivos...
fr: Lecture de la base et des tailles de fichiers...
de: Datenbank und Dateigrößen werden gelesen...
zh: 正在读取数据库和文件大小...
ja: データベースとファイルサイズを読み込み中...

it: Verifica completa ROM in {1} (rilettura di tutti i file)...
en: Full check of the ROMs in {1} (every file is read again)...
es: Comprobación completa de las ROM en {1} (se releen todos los archivos)...
fr: Vérification complète des ROM dans {1} (tous les fichiers sont relus)...
de: Volle Prüfung der ROMs in {1} (alle Dateien werden neu gelesen)...
zh: 正在完整检查 {1} 中的 ROM（重新读取所有文件）...
ja: {1} の ROM を完全に確認中（すべてのファイルを読み直します）...

it: Verifica ROM in {1} (solo nuove o cambiate dall'ultimo controllo)...
en: Checking the ROMs in {1} (only new or changed since the last check)...
es: Comprobando las ROM en {1} (solo nuevas o cambiadas desde el último control)...
fr: Vérification des ROM dans {1} (seulement nouvelles ou modifiées depuis le dernier contrôle)...
de: Prüfung der ROMs in {1} (nur neue oder seit der letzten Prüfung geänderte)...
zh: 正在检查 {1} 中的 ROM（只检查上次之后新增或改变的）...
ja: {1} の ROM を確認中（前回から新規または変更されたものだけ）...

it: Verifica ROM {1}: {2} (gia' controllata)\ncorrette {3} - non valide {4} - dal database {5}
en: Checking ROM {1}: {2} (already checked)\ngood {3} - not valid {4} - from the database {5}
es: Comprobando ROM {1}: {2} (ya comprobada)\ncorrectas {3} - no válidas {4} - de la base de datos {5}
fr: Vérification ROM {1} : {2} (déjà vérifiée)\ncorrectes {3} - non valides {4} - depuis la base {5}
de: Prüfung ROM {1}: {2} (schon geprüft)\nin Ordnung {3} - ungültig {4} - aus der Datenbank {5}
zh: 正在检查 ROM {1}：{2}（已检查过）\n正常 {3} - 无效 {4} - 来自数据库 {5}
ja: ROM を確認中 {1}：{2}（確認済み）\n正常 {3} - 無効 {4} - データベースから {5}

it: Verifica ROM {1}: {2}\ncorrette {3} - non valide {4} - dal database {5}
en: Checking ROM {1}: {2}\ngood {3} - not valid {4} - from the database {5}
es: Comprobando ROM {1}: {2}\ncorrectas {3} - no válidas {4} - de la base de datos {5}
fr: Vérification ROM {1} : {2}\ncorrectes {3} - non valides {4} - depuis la base {5}
de: Prüfung ROM {1}: {2}\nin Ordnung {3} - ungültig {4} - aus der Datenbank {5}
zh: 正在检查 ROM {1}：{2}\n正常 {3} - 无效 {4} - 来自数据库 {5}
ja: ROM を確認中 {1}：{2}\n正常 {3} - 無効 {4} - データベースから {5}

it: verificata
en: checked
es: comprobada
fr: vérifiée
de: geprüft
zh: 已检查
ja: 確認済み

it: ROM diverse da archive.org: controllo se sono merge complete (CRC degli MRA)...
en: ROMs different from archive.org: checking if they are complete merged sets (CRCs of the MRAs)...
es: ROM distintas de archive.org: compruebo si son merge completas (CRC de los MRA)...
fr: ROM différentes d'archive.org : contrôle si ce sont des merges complets (CRC des MRA)...
de: ROMs anders als archive.org: Prüfung, ob es vollständige Merges sind (CRCs der MRAs)...
zh: 与 archive.org 不同的 ROM：正在检查是否为完整的合并版（MRA 的 CRC）...
ja: archive.org と違う ROM：完全な統合版かどうかを確認中（MRA の CRC）...

it: versione diversa da archive.org, tenuta: {1}
en: version different from archive.org, kept: {1}
es: versión distinta de archive.org, conservada: {1}
fr: version différente d'archive.org, gardée : {1}
de: andere Version als archive.org, behalten: {1}
zh: 与 archive.org 版本不同，已保留：{1}
ja: archive.org と違う版、保持：{1}

it: versione diversa da archive.org ({1}): {2}
en: version different from archive.org ({1}): {2}
es: versión distinta de archive.org ({1}): {2}
fr: version différente d'archive.org ({1}) : {2}
de: andere Version als archive.org ({1}): {2}
zh: 与 archive.org 版本不同 ({1})：{2}
ja: archive.org と違う版 ({1})：{2}

it: ROM diverse da archive.org ma complete (merge o altra versione): {1}, tenute e mai sostituite:
en: ROMs different from archive.org but complete (merged or other version): {1}, kept and never replaced:
es: ROM distintas de archive.org pero completas (merge u otra versión): {1}, se conservan y nunca se sustituyen:
fr: ROM différentes d'archive.org mais complètes (merge ou autre version) : {1}, gardées et jamais remplacées :
de: ROMs anders als archive.org, aber vollständig (Merge oder andere Version): {1}, behalten und nie ersetzt:
zh: 与 archive.org 不同但完整的 ROM（合并版或其他版本）：{1}，保留，永不替换：
ja: archive.org と違うが完全な ROM（統合版または別の版）：{1}、保持し、置き換えません：

it: Verificate {1} ROM: {2} corrette, {3} da riscaricare ({4} senza riferimento archive.org).
en: Checked {1} ROMs: {2} good, {3} to download again ({4} without archive.org reference).
es: Comprobadas {1} ROM: {2} correctas, {3} por descargar de nuevo ({4} sin referencia de archive.org).
fr: {1} ROM vérifiées : {2} correctes, {3} à retélécharger ({4} sans référence archive.org).
de: {1} ROMs geprüft: {2} in Ordnung, {3} neu zu laden ({4} ohne archive.org-Referenz).
zh: 已检查 {1} 个 ROM：正常 {2}，需重新下载 {3}（{4} 个没有 archive.org 参考数据）。
ja: {1} 個の ROM を確認：正常 {2}、再ダウンロード {3}（archive.org の情報なし {4}）。

it: Di queste {1} erano gia' state controllate e non sono cambiate (database): non rilette.
en: {1} of these were already checked and have not changed (database): not read again.
es: De estas, {1} ya estaban comprobadas y no han cambiado (base de datos): no se releen.
fr: {1} d'entre elles étaient déjà vérifiées et n'ont pas changé (base) : non relues.
de: {1} davon waren schon geprüft und sind unverändert (Datenbank): nicht neu gelesen.
zh: 其中 {1} 个之前已检查且没有变化（数据库）：不再读取。
ja: そのうち {1} 個は確認済みで変更なし（データベース）：読み直しません。

it: Per rileggere tutto usa la verifica completa.
en: To read everything again use the full check.
es: Para releer todo usa la comprobación completa.
fr: Pour tout relire, utilisez la vérification complète.
de: Um alles neu zu lesen, die volle Prüfung benutzen.
zh: 如需重新读取全部，请用完整检查。
ja: すべて読み直すには完全な確認を使ってください。

it: {1} ({2}): {3} ROM, {4} corrette ({5} dal database), {6} non valide
en: {1} ({2}): {3} ROMs, {4} good ({5} from the database), {6} not valid
es: {1} ({2}): {3} ROM, {4} correctas ({5} de la base de datos), {6} no válidas
fr: {1} ({2}) : {3} ROM, {4} correctes ({5} depuis la base), {6} non valides
de: {1} ({2}): {3} ROMs, {4} in Ordnung ({5} aus der Datenbank), {6} ungültig
zh: {1} ({2})：{3} 个 ROM，正常 {4}（来自数据库 {5}），无效 {6}
ja: {1} ({2})：ROM {3} 個、正常 {4}（データベースから {5}）、無効 {6}

it: {1}: tenuta (ROM merge / altra versione), non sostituita
en: {1}: kept (merged ROM / other version), not replaced
es: {1}: conservada (ROM merge / otra versión), no sustituida
fr: {1} : gardée (ROM merge / autre version), non remplacée
de: {1}: behalten (Merge-ROM / andere Version), nicht ersetzt
zh: {1}：已保留（合并版 ROM / 其他版本），未替换
ja: {1}：保持（統合版 ROM / 別の版）、置き換えません

it: Nuovo download {1} di {2}: {3}
en: New download {1} of {2}: {3}
es: Nueva descarga {1} de {2}: {3}
fr: Nouveau téléchargement {1} sur {2} : {3}
de: Neuer Download {1} von {2}: {3}
zh: 重新下载 {1} / {2}：{3}
ja: 再ダウンロード {1} / {2}：{3}

it: ERRORE: {1} (file originale ripristinato)
en: ERROR: {1} (original file put back)
es: ERROR: {1} (archivo original restaurado)
fr: ERREUR : {1} (fichier original remis)
de: FEHLER: {1} (Originaldatei wiederhergestellt)
zh: 错误：{1}（已恢复原文件）
ja: エラー：{1}（元のファイルに戻しました）

it: Riscaricate: {1}, errori: {2}
en: Downloaded again: {1}, errors: {2}
es: Descargadas de nuevo: {1}, errores: {2}
fr: Retéléchargées : {1}, erreurs : {2}
de: Neu geladen: {1}, Fehler: {2}
zh: 已重新下载：{1}，错误：{2}
ja: 再ダウンロード：{1}、エラー：{2}

it: {1}: {2} riscaricate, {3} errori (originale tenuto)
en: {1}: {2} downloaded again, {3} errors (original kept)
es: {1}: {2} descargadas de nuevo, {3} errores (original conservado)
fr: {1} : {2} retéléchargées, {3} erreurs (original gardé)
de: {1}: {2} neu geladen, {3} Fehler (Original behalten)
zh: {1}：已重新下载 {2}，错误 {3}（保留原文件）
ja: {1}：再ダウンロード {2}、エラー {3}（元のファイルを保持）

it: Preparazione...
en: Preparing...
es: Preparando...
fr: Préparation...
de: Vorbereitung...
zh: 正在准备...
ja: 準備中...

it: Controllo duplicati - destinazione: {1}
en: Duplicate check - destination: {1}
es: Control de duplicados - destino: {1}
fr: Contrôle des doublons - destination : {1}
de: Duplikat-Prüfung - Ziel: {1}
zh: 检查重复文件 - 目标位置：{1}
ja: 重複の確認 - 保存先：{1}

it: Cartella usata da MiSTer: {1}
en: Folder used by MiSTer: {1}
es: Carpeta que usa MiSTer: {1}
fr: Dossier utilisé par MiSTer : {1}
de: Von MiSTer benutzter Ordner: {1}
zh: MiSTer 使用的文件夹：{1}
ja: MiSTer が使うフォルダ：{1}

it: nessuna
en: none
es: ninguna
fr: aucun
de: keiner
zh: 无
ja: なし

it: Ricerca file vuoti e residui di download...
en: Looking for empty files and download leftovers...
es: Buscando archivos vacíos y restos de descargas...
fr: Recherche de fichiers vides et de restes de téléchargement...
de: Suche nach leeren Dateien und Download-Resten...
zh: 正在查找空文件和下载残留...
ja: 空のファイルとダウンロードの残りを検索中...

it: file vuoto o residuo di download
en: empty file or download leftover
es: archivo vacío o resto de descarga
fr: fichier vide ou reste de téléchargement
de: leere Datei oder Download-Rest
zh: 空文件或下载残留
ja: 空のファイルまたはダウンロードの残り

it: Ricerca nomi uguali con maiuscole/minuscole diverse...
en: Looking for equal names with different upper/lower case...
es: Buscando nombres iguales con mayúsculas/minúsculas distintas...
fr: Recherche de noms identiques avec majuscules/minuscules différentes...
de: Suche nach gleichen Namen mit anderer Groß-/Kleinschreibung...
zh: 正在查找仅大小写不同的同名文件...
ja: 大文字と小文字だけが違う名前を検索中...

it: stesso file di {1} (maiuscole/minuscole)
en: same file as {1} (upper/lower case)
es: mismo archivo que {1} (mayúsculas/minúsculas)
fr: même fichier que {1} (majuscules/minuscules)
de: gleiche Datei wie {1} (Groß-/Kleinschreibung)
zh: 与 {1} 是同一文件（大小写不同）
ja: {1} と同じファイル（大文字と小文字の違い）

it: SOLO SEGNALATO: nomi uguali ma contenuto diverso: {1}
en: REPORT ONLY: same names but different content: {1}
es: SOLO AVISO: nombres iguales pero contenido distinto: {1}
fr: SIGNALÉ SEULEMENT : mêmes noms mais contenu différent : {1}
de: NUR GEMELDET: gleiche Namen, aber anderer Inhalt: {1}
zh: 仅提示：名称相同但内容不同：{1}
ja: 報告のみ：名前は同じで内容が違う：{1}

it: Lettura cartella {1}...
en: Reading folder {1}...
es: Leyendo la carpeta {1}...
fr: Lecture du dossier {1}...
de: Ordner {1} wird gelesen...
zh: 正在读取文件夹 {1}...
ja: フォルダ {1} を読み込み中...

it: SOLO SEGNALATO: {1} diverso da {2}/{3} (dimensione diversa, tenuti entrambi)
en: REPORT ONLY: {1} differs from {2}/{3} (different size, both kept)
es: SOLO AVISO: {1} distinto de {2}/{3} (dimensión distinta, se conservan los dos)
fr: SIGNALÉ SEULEMENT : {1} différent de {2}/{3} (taille différente, les deux sont gardés)
de: NUR GEMELDET: {1} anders als {2}/{3} (andere Größe, beide behalten)
zh: 仅提示：{1} 与 {2}/{3} 不同（大小不同，两个都保留）
ja: 報告のみ：{1} は {2}/{3} と違います（サイズが違うため両方を保持）

it: Confronto copie su altre periferiche ({1}/{2})\n{3}
en: Comparing the copies on other devices ({1}/{2})\n{3}
es: Comparando copias en otros dispositivos ({1}/{2})\n{3}
fr: Comparaison des copies sur d'autres périphériques ({1}/{2})\n{3}
de: Vergleich der Kopien auf anderen Geräten ({1}/{2})\n{3}
zh: 正在比较其他设备上的副本 ({1}/{2})\n{3}
ja: 他の機器のコピーを比較中 ({1}/{2})\n{3}

it: copia identica di {1}
en: identical copy of {1}
es: copia idéntica de {1}
fr: copie identique de {1}
de: identische Kopie von {1}
zh: 与 {1} 完全相同的副本
ja: {1} と同一のコピー

it: SOLO SEGNALATO: {1} diverso da {2} (tenuti entrambi)
en: REPORT ONLY: {1} differs from {2} (both kept)
es: SOLO AVISO: {1} distinto de {2} (se conservan los dos)
fr: SIGNALÉ SEULEMENT : {1} différent de {2} (les deux sont gardés)
de: NUR GEMELDET: {1} anders als {2} (beide behalten)
zh: 仅提示：{1} 与 {2} 不同（两个都保留）
ja: 報告のみ：{1} は {2} と違います（両方を保持）

it: Copie su altri dispositivi NON controllate: MiSTer usa {1} e non {2}.
en: Copies on other devices NOT checked: MiSTer uses {1} and not {2}.
es: Copias en otros dispositivos NO comprobadas: MiSTer usa {1} y no {2}.
fr: Copies sur d'autres périphériques NON contrôlées : MiSTer utilise {1} et pas {2}.
de: Kopien auf anderen Geräten NICHT geprüft: MiSTer benutzt {1} und nicht {2}.
zh: 其他设备上的副本未检查：MiSTer 使用 {1}，而不是 {2}。
ja: 他の機器のコピーは未確認：MiSTer は {2} ではなく {1} を使います。

it: Esegui prima 'Migra cartella games/mame'.
en: First run 'Move the games/mame folder'.
es: Ejecuta antes 'Mover la carpeta games/mame'.
fr: Lancez d'abord 'Déplacer le dossier games/mame'.
de: Zuerst 'Ordner games/mame verschieben' ausführen.
zh: 请先运行"移动 games/mame 文件夹"。
ja: 先に「games/mame フォルダを移動」を実行してください。

it: Confronto ROM con la stessa dimensione ({1}/{2})\n{3}
en: Comparing ROMs of the same size ({1}/{2})\n{3}
es: Comparando ROM de la misma dimensión ({1}/{2})\n{3}
fr: Comparaison des ROM de même taille ({1}/{2})\n{3}
de: Vergleich gleich großer ROMs ({1}/{2})\n{3}
zh: 正在比较大小相同的 ROM ({1}/{2})\n{3}
ja: 同じサイズの ROM を比較中 ({1}/{2})\n{3}

it: SOLO SEGNALATO: contenuto identico (servono per .mra diversi):
en: REPORT ONLY: same content (needed by different .mra files):
es: SOLO AVISO: contenido idéntico (hacen falta para .mra distintos):
fr: SIGNALÉ SEULEMENT : contenu identique (nécessaires à des .mra différents) :
de: NUR GEMELDET: gleicher Inhalt (für verschiedene .mra nötig):
zh: 仅提示：内容相同（不同的 .mra 需要）：
ja: 報告のみ：内容が同じ（別の .mra が必要とします）：

it: File che possono essere eliminati in sicurezza: {1}
en: Files that can be deleted safely: {1}
es: Archivos que se pueden borrar sin riesgo: {1}
fr: Fichiers pouvant être effacés sans risque : {1}
de: Dateien, die sicher gelöscht werden können: {1}
zh: 可以安全删除的文件：{1}
ja: 安全に削除できるファイル：{1}

it: Nessun duplicato da eliminare.
en: No duplicates to delete.
es: Ningún duplicado que borrar.
fr: Aucun doublon à effacer.
de: Keine Duplikate zu löschen.
zh: 没有需要删除的重复文件。
ja: 削除する重複はありません。

it: Eliminati {1} file duplicati.
en: {1} duplicate files deleted.
es: {1} archivos duplicados borrados.
fr: {1} fichiers en double effacés.
de: {1} doppelte Dateien gelöscht.
zh: 已删除 {1} 个重复文件。
ja: 重複ファイルを {1} 個削除しました。

it: eliminati {1} file duplicati
en: {1} duplicate files deleted
es: {1} archivos duplicados borrados
fr: {1} fichiers en double effacés
de: {1} doppelte Dateien gelöscht
zh: 已删除 {1} 个重复文件
ja: 重複ファイルを {1} 個削除しました

it: Ricerca dei file .mra...
en: Looking for the .mra files...
es: Buscando los archivos .mra...
fr: Recherche des fichiers .mra...
de: Suche nach den .mra-Dateien...
zh: 正在查找 .mra 文件...
ja: .mra ファイルを検索中...

it: Ricerca dei file .mra: %d file esaminati
en: Looking for the .mra files: %d files seen
es: Buscando los archivos .mra: %d archivos vistos
fr: Recherche des fichiers .mra : %d fichiers examinés
de: Suche nach den .mra-Dateien: %d Dateien angesehen
zh: 正在查找 .mra 文件：已找到 %d 个
ja: .mra ファイルを検索中：%d 個見つかりました

it: Lettura MRA %d di %d (nuovi o modificati: %d)\n%s
en: Reading MRA %d of %d (new or changed: %d)\n%s
es: Lectura MRA %d de %d (nuevos o cambiados: %d)\n%s
fr: Lecture MRA %d sur %d (nouveaux ou modifiés : %d)\n%s
de: MRA %d von %d werden gelesen (neu oder geändert: %d)\n%s
zh: 正在读取 MRA %d / %d（新增或改变：%d）\n%s
ja: MRA を読み込み中 %d / %d（新規または変更：%d）\n%s

it: Controllo CRC dentro gli zip: MRA %d di %d
en: Checking the CRCs inside the zips: MRA %d of %d
es: Control de los CRC dentro de los zip: MRA %d de %d
fr: Contrôle des CRC dans les zip : MRA %d sur %d
de: CRC-Prüfung in den zips: MRA %d von %d
zh: 正在检查 zip 内的 CRC：MRA %d / %d
ja: zip 内の CRC を確認中：MRA %d / %d

it: l'altra copia e' uno zip danneggiato
en: the other copy is a damaged zip
es: la otra copia es un zip estropeado
fr: l'autre copie est un zip endommagé
de: die andere Kopie ist ein beschädigtes zip
zh: 另一个副本是损坏的 zip
ja: もう一方のコピーは壊れた zip です

it: MD5 uguale a quello di Insert-Coin (archive.org)
en: same MD5 as the Insert-Coin one (archive.org)
es: MD5 igual al de Insert-Coin (archive.org)
fr: MD5 identique à celui d'Insert-Coin (archive.org)
de: gleiche MD5 wie bei Insert-Coin (archive.org)
zh: MD5 与 Insert-Coin 的相同 (archive.org)
ja: Insert-Coin (archive.org) と同じ MD5

it: CRC richiesti dagli MRA: {1} contro {2}
en: CRCs the MRAs ask for: {1} against {2}
es: CRC que piden los MRA: {1} contra {2}
fr: CRC demandés par les MRA : {1} contre {2}
de: von den MRAs verlangte CRCs: {1} gegen {2}
zh: MRA 要求的 CRC：{1} 对 {2}
ja: MRA が必要とする CRC：{1} 対 {2}

it: piu' grande ({1} contro {2})
en: bigger ({1} against {2})
es: más grande ({1} contra {2})
fr: plus grande ({1} contre {2})
de: größer ({1} gegen {2})
zh: 更大（{1} 对 {2}）
ja: より大きい（{1} 対 {2}）

it: stessa dimensione e nessun riferimento: tenuta quella gia' presente
en: same size and no reference: the one already there is kept
es: misma dimensión y sin referencia: se conserva la que ya estaba
fr: même taille et aucune référence : celle déjà présente est gardée
de: gleiche Größe und keine Referenz: die vorhandene wird behalten
zh: 大小相同且没有参考数据：保留已有的文件
ja: サイズが同じで比較情報なし：すでにある方を保持

it: Sorgente {1} inesistente
en: Source {1} does not exist
es: El origen {1} no existe
fr: La source {1} n'existe pas
de: Quelle {1} gibt es nicht
zh: 来源 {1} 不存在
ja: 移動元 {1} がありません

it: Sorgente e destinazione coincidono.
en: Source and destination are the same.
es: El origen y el destino son iguales.
fr: La source et la destination sont identiques.
de: Quelle und Ziel sind gleich.
zh: 来源和目标相同。
ja: 移動元と移動先が同じです。

it: La destinazione e' dentro la sorgente.
en: The destination is inside the source.
es: El destino está dentro del origen.
fr: La destination est dans la source.
de: Das Ziel liegt in der Quelle.
zh: 目标位置在来源文件夹里面。
ja: 移動先が移動元の中にあります。

it: Impossibile creare {1}
en: Cannot create {1}
es: No se puede crear {1}
fr: Impossible de créer {1}
de: {1} kann nicht angelegt werden
zh: 无法创建 {1}
ja: {1} を作成できません

it: Test di scrittura/lettura fallito su {1}
en: Write/read test failed on {1}
es: La prueba de escritura/lectura falló en {1}
fr: Échec du test d'écriture/lecture sur {1}
de: Schreib-/Lesetest auf {1} fehlgeschlagen
zh: 在 {1} 上的读写测试失败
ja: {1} の読み書きテストに失敗しました

it: Analisi di {1} in corso (calcolo spazio necessario)...
en: Examining {1} (working out the space needed)...
es: Analizando {1} (cálculo del espacio necesario)...
fr: Analyse de {1} (calcul de l'espace nécessaire)...
de: {1} wird untersucht (benötigter Platz)...
zh: 正在分析 {1}（计算所需空间）...
ja: {1} を調べています（必要な容量を計算中）...

it: Migrazione {1} -> {2}: {3} file, {4} da copiare ({5})
en: Moving {1} -> {2}: {3} files, {4} to copy ({5})
es: Migración {1} -> {2}: {3} archivos, {4} por copiar ({5})
fr: Migration {1} -> {2} : {3} fichiers, {4} à copier ({5})
de: Umzug {1} -> {2}: {3} Dateien, {4} zu kopieren ({5})
zh: 移动 {1} -> {2}：{3} 个文件，需复制 {4} ({5})
ja: 移動 {1} -> {2}：ファイル {3} 個、コピー {4} 個 ({5})

it: Ogni file viene copiato, riletto e confrontato: con molti GB puo' richiedere decine di minuti.
en: Every file is copied, read back and compared: with many GB it can take tens of minutes.
es: Cada archivo se copia, se relee y se compara: con muchos GB puede tardar decenas de minutos.
fr: Chaque fichier est copié, relu et comparé : avec beaucoup de Go cela peut prendre des dizaines de minutes.
de: Jede Datei wird kopiert, neu gelesen und verglichen: bei vielen GB kann das lange dauern.
zh: 每个文件都会复制、读回并比较：数据量很大时可能需要几十分钟。
ja: すべてのファイルをコピーし、読み直して比較します：容量が大きいと数十分かかることがあります。

it: Copie diverse trovate: lettura dei CRC richiesti dagli MRA...
en: Different copies found: reading the CRCs the MRAs ask for...
es: Copias distintas encontradas: leyendo los CRC que piden los MRA...
fr: Copies différentes trouvées : lecture des CRC demandés par les MRA...
de: Verschiedene Kopien gefunden: von den MRAs verlangte CRCs werden gelesen...
zh: 找到不同的副本：正在读取 MRA 要求的 CRC...
ja: 違うコピーが見つかりました：MRA が必要とする CRC を読み込み中...

it: File {1} di {2}: confronto {3}\nspostati {4} - gia' presenti {5} - copie diverse {6} - errori {7}
en: File {1} of {2}: comparing {3}\nmoved {4} - already present {5} - different copies {6} - errors {7}
es: Archivo {1} de {2}: comparo {3}\nmovidos {4} - ya presentes {5} - copias distintas {6} - errores {7}
fr: Fichier {1} sur {2} : comparaison {3}\ndéplacés {4} - déjà présents {5} - copies différentes {6} - erreurs {7}
de: Datei {1} von {2}: Vergleich {3}\nverschoben {4} - schon vorhanden {5} - verschiedene Kopien {6} - Fehler {7}
zh: 文件 {1} / {2}：正在比较 {3}\n已移动 {4} - 已存在 {5} - 不同副本 {6} - 错误 {7}
ja: ファイル {1} / {2}：比較中 {3}\n移動 {4} - 既存 {5} - 違うコピー {6} - エラー {7}

it: file in sottocartella: tenuta quella gia' presente
en: file in a subfolder: the one already there is kept
es: archivo en subcarpeta: se conserva el que ya estaba
fr: fichier en sous-dossier : celui déjà présent est gardé
de: Datei in Unterordner: die vorhandene wird behalten
zh: 子文件夹中的文件：保留已有的文件
ja: サブフォルダのファイル：すでにある方を保持

it: scartata, in {1} tenuta quella migliore: {2}
en: discarded, the better one is kept in {1}: {2}
es: descartada, en {1} se conserva la mejor: {2}
fr: écartée, la meilleure est gardée dans {1} : {2}
de: verworfen, in {1} bleibt die bessere: {2}
zh: 已舍弃，{1} 中保留更好的文件：{2}
ja: 除外、{1} の良い方を保持：{2}

it: SCARTATA: {1} ({2})
en: DISCARDED: {1} ({2})
es: DESCARTADA: {1} ({2})
fr: ÉCARTÉE : {1} ({2})
de: VERWORFEN: {1} ({2})
zh: 已舍弃：{1} ({2})
ja: 除外：{1} ({2})

it: sostituisce la copia peggiore
en: it replaces the worse copy
es: sustituye la copia peor
fr: remplace la copie moins bonne
de: ersetzt die schlechtere Kopie
zh: 替换较差的副本
ja: 質の悪いコピーを置き換え

it: copia di {1} migliore: {2}
en: the copy in {1} is better: {2}
es: la copia de {1} es mejor: {2}
fr: la copie de {1} est meilleure : {2}
de: die Kopie in {1} ist besser: {2}
zh: {1} 中的副本更好：{2}
ja: {1} のコピーの方が良い：{2}

it: scartata (era in {1}), sostituita da quella migliore: {2}
en: discarded (it was in {1}), replaced by the better one: {2}
es: descartada (estaba en {1}), sustituida por la mejor: {2}
fr: écartée (elle était dans {1}), remplacée par la meilleure : {2}
de: verworfen (war in {1}), durch die bessere ersetzt: {2}
zh: 已舍弃（原在 {1}），换成更好的文件：{2}
ja: 除外（{1} にあったもの）、良い方に置き換え：{2}

it: SOSTITUITA: {1}/{2} con la copia di {3} ({4})
en: REPLACED: {1}/{2} with the copy from {3} ({4})
es: SUSTITUIDA: {1}/{2} por la copia de {3} ({4})
fr: REMPLACÉE : {1}/{2} par la copie de {3} ({4})
de: ERSETZT: {1}/{2} durch die Kopie aus {3} ({4})
zh: 已替换：{1}/{2} 换成 {3} 中的副本 ({4})
ja: 置き換え：{1}/{2} を {3} のコピーに ({4})

it: ERRORE (file lasciati come prima)
en: ERROR (files left as they were)
es: ERROR (archivos sin cambios)
fr: ERREUR (fichiers laissés tels quels)
de: FEHLER (Dateien unverändert)
zh: 错误（文件保持原样）
ja: エラー（ファイルはそのまま）

it: ERRORE sostituzione: {1}/{2}
en: ERROR replacing: {1}/{2}
es: ERROR al sustituir: {1}/{2}
fr: ERREUR de remplacement : {1}/{2}
de: FEHLER beim Ersetzen: {1}/{2}
zh: 替换出错：{1}/{2}
ja: 置き換えエラー：{1}/{2}

it: sostituzione con la copia di {1} fallita
en: replacing with the copy from {1} failed
es: no se pudo sustituir por la copia de {1}
fr: échec du remplacement par la copie de {1}
de: Ersetzen durch die Kopie aus {1} fehlgeschlagen
zh: 用 {1} 中的副本替换失败
ja: {1} のコピーへの置き換えに失敗しました

it: File {1} di {2}: {3}\nspostati {4} - gia' presenti {5} - copie diverse {6} - errori {7}
en: File {1} of {2}: {3}\nmoved {4} - already present {5} - different copies {6} - errors {7}
es: Archivo {1} de {2}: {3}\nmovidos {4} - ya presentes {5} - copias distintas {6} - errores {7}
fr: Fichier {1} sur {2} : {3}\ndéplacés {4} - déjà présents {5} - copies différentes {6} - erreurs {7}
de: Datei {1} von {2}: {3}\nverschoben {4} - schon vorhanden {5} - verschiedene Kopien {6} - Fehler {7}
zh: 文件 {1} / {2}：{3}\n已移动 {4} - 已存在 {5} - 不同副本 {6} - 错误 {7}
ja: ファイル {1} / {2}：{3}\n移動 {4} - 既存 {5} - 違うコピー {6} - エラー {7}

it: ERRORE
en: ERROR
es: ERROR
fr: ERREUR
de: FEHLER
zh: 错误
ja: エラー

it: ERRORE (sorgente conservata)
en: ERROR (source kept)
es: ERROR (origen conservado)
fr: ERREUR (source gardée)
de: FEHLER (Quelle behalten)
zh: 错误（保留来源文件）
ja: エラー（元を保持）

it: ERRORE copia: {1}
en: ERROR copying: {1}
es: ERROR al copiar: {1}
fr: ERREUR de copie : {1}
de: FEHLER beim Kopieren: {1}
zh: 复制出错：{1}
ja: コピーエラー：{1}

it: copia in {1} fallita, sorgente conservata
en: copy to {1} failed, source kept
es: falló la copia en {1}, origen conservado
fr: échec de la copie dans {1}, source gardée
de: Kopie nach {1} fehlgeschlagen, Quelle behalten
zh: 复制到 {1} 失败，保留来源文件
ja: {1} へのコピーに失敗、元を保持

it: Pulizia cartelle vuote...
en: Removing empty folders...
es: Quitando carpetas vacías...
fr: Suppression des dossiers vides...
de: Leere Ordner werden entfernt...
zh: 正在删除空文件夹...
ja: 空のフォルダを削除中...

it: Spostati e verificati: {1}
en: Moved and checked: {1}
es: Movidos y comprobados: {1}
fr: Déplacés et vérifiés : {1}
de: Verschoben und geprüft: {1}
zh: 已移动并检查：{1}
ja: 移動と確認が完了：{1}

it: Gia' presenti identiche (copia sorgente eliminata): {1}
en: Already present and identical (source copy deleted): {1}
es: Ya presentes e idénticos (copia de origen borrada): {1}
fr: Déjà présents et identiques (copie source effacée) : {1}
de: Schon vorhanden und identisch (Quellkopie gelöscht): {1}
zh: 已存在且相同（已删除来源副本）：{1}
ja: 既存で同一（元のコピーを削除）：{1}

it: Copie diverse: {1} (sostituite con quella migliore: {2})
en: Different copies: {1} (replaced by the better one: {2})
es: Copias distintas: {1} (sustituidas por la mejor: {2})
fr: Copies différentes : {1} (remplacées par la meilleure : {2})
de: Verschiedene Kopien: {1} (durch die bessere ersetzt: {2})
zh: 不同的副本：{1}（换成更好的：{2}）
ja: 違うコピー：{1}（良い方に置き換え：{2}）

it: Duplicati scartati rimasti in {1}: {2}
en: Discarded duplicates left in {1}: {2}
es: Duplicados descartados que quedan en {1}: {2}
fr: Doublons écartés restés dans {1} : {2}
de: Verworfene Duplikate noch in {1}: {2}
zh: {1} 中剩下的已舍弃重复文件：{2}
ja: {1} に残っている除外した重複：{2}

it: Errori: {1}
en: Errors: {1}
es: Errores: {1}
fr: Erreurs : {1}
de: Fehler: {1}
zh: 错误：{1}
ja: エラー：{1}

it: La cartella {1} contiene ancora file.
en: The folder {1} still contains files.
es: La carpeta {1} todavía contiene archivos.
fr: Le dossier {1} contient encore des fichiers.
de: Der Ordner {1} enthält noch Dateien.
zh: 文件夹 {1} 中还有文件。
ja: フォルダ {1} にはまだファイルがあります。

it: Cartella {1} rimossa (vuota).
en: Folder {1} removed (empty).
es: Carpeta {1} eliminada (vacía).
fr: Dossier {1} supprimé (vide).
de: Ordner {1} entfernt (leer).
zh: 文件夹 {1} 已删除（空）。
ja: フォルダ {1} を削除しました（空）。

it: {1} -> {2}: {3} spostati, {4} gia' presenti, {5} copie diverse ({6} sostituite), {7} errori
en: {1} -> {2}: {3} moved, {4} already present, {5} different copies ({6} replaced), {7} errors
es: {1} -> {2}: {3} movidos, {4} ya presentes, {5} copias distintas ({6} sustituidas), {7} errores
fr: {1} -> {2} : {3} déplacés, {4} déjà présents, {5} copies différentes ({6} remplacées), {7} erreurs
de: {1} -> {2}: {3} verschoben, {4} schon vorhanden, {5} verschiedene Kopien ({6} ersetzt), {7} Fehler
zh: {1} -> {2}：已移动 {3}，已存在 {4}，不同副本 {5}（已替换 {6}），错误 {7}
ja: {1} -> {2}：移動 {3}、既存 {4}、違うコピー {5}（置き換え {6}）、エラー {7}

it: Rifiutato: {1} e' la cartella usata da MiSTer o la destinazione scelta.
en: Refused: {1} is the folder MiSTer uses or the chosen destination.
es: Rechazado: {1} es la carpeta que usa MiSTer o el destino elegido.
fr: Refusé : {1} est le dossier utilisé par MiSTer ou la destination choisie.
de: Abgelehnt: {1} ist der von MiSTer benutzte Ordner oder das gewählte Ziel.
zh: 已拒绝：{1} 是 MiSTer 使用的文件夹或所选的目标位置。
ja: 中止：{1} は MiSTer が使うフォルダ、または選択した保存先です。

it: File {1} di {2}: {3}\neliminati {4} - tenuti {5}
en: File {1} of {2}: {3}\ndeleted {4} - kept {5}
es: Archivo {1} de {2}: {3}\nborrados {4} - conservados {5}
fr: Fichier {1} sur {2} : {3}\neffacés {4} - gardés {5}
de: Datei {1} von {2}: {3}\ngelöscht {4} - behalten {5}
zh: 文件 {1} / {2}：{3}\n已删除 {4} - 已保留 {5}
ja: ファイル {1} / {2}：{3}\n削除 {4} - 保持 {5}

it: TENUTO (e' lo stesso file di {1}): {2}
en: KEPT (it is the same file as in {1}): {2}
es: CONSERVADO (es el mismo archivo de {1}): {2}
fr: GARDÉ (c'est le même fichier que dans {1}) : {2}
de: BEHALTEN (dieselbe Datei wie in {1}): {2}
zh: 已保留（与 {1} 中是同一文件）：{2}
ja: 保持（{1} と同じファイル）：{2}

it: TENUTO (non presente o diverso in {1}): {2}
en: KEPT (missing or different in {1}): {2}
es: CONSERVADO (no presente o distinto en {1}): {2}
fr: GARDÉ (absent ou différent dans {1}) : {2}
de: BEHALTEN (fehlt oder anders in {1}): {2}
zh: 已保留（{1} 中缺少或不同）：{2}
ja: 保持（{1} にないか内容が違う）：{2}

it: cartella attiva
en: active folder
es: carpeta activa
fr: dossier actif
de: aktiver Ordner
zh: 使用中的文件夹
ja: 使用中のフォルダ

it: Eliminati: {1}   Tenuti: {2}
en: Deleted: {1}   Kept: {2}
es: Borrados: {1}   Conservados: {2}
fr: Effacés : {1}   Gardés : {2}
de: Gelöscht: {1}   Behalten: {2}
zh: 已删除：{1}   已保留：{2}
ja: 削除：{1}   保持：{2}

it: Cartella {1} rimossa.
en: Folder {1} removed.
es: Carpeta {1} eliminada.
fr: Dossier {1} supprimé.
de: Ordner {1} entfernt.
zh: 文件夹 {1} 已删除。
ja: フォルダ {1} を削除しました。

it: {1} ({2}): {3} eliminati, {4} tenuti
en: {1} ({2}): {3} deleted, {4} kept
es: {1} ({2}): {3} borrados, {4} conservados
fr: {1} ({2}) : {3} effacés, {4} gardés
de: {1} ({2}): {3} gelöscht, {4} behalten
zh: {1} ({2})：已删除 {3}，已保留 {4}
ja: {1} ({2})：削除 {3}、保持 {4}

it: Nessuna cartella mame trovata: MiSTer non trovera' le ROM.
en: No mame folder found: MiSTer will not find the ROMs.
es: No hay ninguna carpeta mame: MiSTer no encontrará las ROM.
fr: Aucun dossier mame trouvé : MiSTer ne trouvera pas les ROM.
de: Kein mame-Ordner gefunden: MiSTer findet die ROMs nicht.
zh: 找不到 mame 文件夹：MiSTer 将找不到 ROM。
ja: mame フォルダがありません：MiSTer は ROM を見つけられません。

it: Controllo delle ROM mancanti...
en: Looking for missing ROMs...
es: Buscando las ROM que faltan...
fr: Recherche des ROM manquantes...
de: Suche nach fehlenden ROMs...
zh: 正在查找缺少的 ROM...
ja: 不足している ROM を検索中...

it: Verifica MRA
en: MRA check
es: Control de los MRA
fr: Vérification des MRA
de: MRA-Prüfung
zh: 检查 MRA
ja: MRA の確認

it: Cartella ROM usata da MiSTer: {1}
en: ROM folder used by MiSTer: {1}
es: Carpeta de ROM que usa MiSTer: {1}
fr: Dossier de ROM utilisé par MiSTer : {1}
de: Von MiSTer benutzter ROM-Ordner: {1}
zh: MiSTer 使用的 ROM 文件夹：{1}
ja: MiSTer が使う ROM フォルダ：{1}

it: Cartelle MRA analizzate: {1}
en: MRA folders examined: {1}
es: Carpetas MRA analizadas: {1}
fr: Dossiers MRA analysés : {1}
de: Untersuchte MRA-Ordner: {1}
zh: 已检查的 MRA 文件夹：{1}
ja: 調べた MRA フォルダ：{1}

it: File .mra analizzati: {1} (anche tramite collegamenti validi, senza doppioni)
en: .mra files examined: {1} (also through valid links, no doubles)
es: Archivos .mra analizados: {1} (también por enlaces válidos, sin repetir)
fr: Fichiers .mra analysés : {1} (aussi par les liens valides, sans doublons)
de: Untersuchte .mra-Dateien: {1} (auch über gültige Links, ohne Doppelte)
zh: 已检查的 .mra 文件：{1}（包括有效链接，不重复计算）
ja: 調べた .mra ファイル：{1}（有効なリンクも含む、重複なし）

it:   letti ora (nuovi o modificati): {1}, dal database: {2}, tolti dal database (eliminati): {3}
en:   read now (new or changed): {1}, from the database: {2}, removed from the database (deleted): {3}
es:   leídos ahora (nuevos o cambiados): {1}, de la base de datos: {2}, quitados de la base (borrados): {3}
fr:   lus maintenant (nouveaux ou modifiés) : {1}, depuis la base : {2}, retirés de la base (effacés) : {3}
de:   jetzt gelesen (neu oder geändert): {1}, aus der Datenbank: {2}, aus der Datenbank entfernt (gelöscht): {3}
zh:   这次读取（新增或改变）：{1}，来自数据库：{2}，从数据库移除（已删除）：{3}
ja:   今回読み込み（新規または変更）：{1}、データベースから：{2}、データベースから除去（削除済み）：{3}

it: Collegamenti morti saltati: {1}
en: Dead links skipped: {1}
es: Enlaces rotos omitidos: {1}
fr: Liens morts ignorés : {1}
de: Tote Links übersprungen: {1}
zh: 已跳过的失效链接：{1}
ja: 切れたリンク（無視）：{1}

it: Controllo ROM richieste dagli MRA ({1}/{2})\n{3}
en: Checking the ROMs the MRAs ask for ({1}/{2})\n{3}
es: Control de las ROM que piden los MRA ({1}/{2})\n{3}
fr: Contrôle des ROM demandées par les MRA ({1}/{2})\n{3}
de: Prüfung der von den MRAs verlangten ROMs ({1}/{2})\n{3}
zh: 正在检查 MRA 要求的 ROM ({1}/{2})\n{3}
ja: MRA が必要とする ROM を確認中 ({1}/{2})\n{3}

it: MANCANTE: {1}   <- {2}
en: MISSING: {1}   <- {2}
es: FALTA: {1}   <- {2}
fr: MANQUANTE : {1}   <- {2}
de: FEHLT: {1}   <- {2}
zh: 缺少：{1}   <- {2}
ja: 不足：{1}   <- {2}

it:    presente in {1} (cartella NON usata da MiSTer)
en:    present in {1} (folder NOT used by MiSTer)
es:    presente en {1} (carpeta NO usada por MiSTer)
fr:    présente dans {1} (dossier NON utilisé par MiSTer)
de:    vorhanden in {1} (Ordner von MiSTer NICHT benutzt)
zh:    在 {1} 中存在（MiSTer 不使用这个文件夹）
ja:    {1} にあります（MiSTer が使わないフォルダ）

it: ROM richieste dagli MRA: {1}, mancanti: {2} (di cui {3} presenti in un'altra cartella mame).
en: ROMs the MRAs ask for: {1}, missing: {2} ({3} of them present in another mame folder).
es: ROM que piden los MRA: {1}, faltan: {2} (de ellas {3} presentes en otra carpeta mame).
fr: ROM demandées par les MRA : {1}, manquantes : {2} (dont {3} présentes dans un autre dossier mame).
de: Von den MRAs verlangte ROMs: {1}, fehlend: {2} (davon {3} in einem anderen mame-Ordner).
zh: MRA 要求的 ROM：{1}，缺少：{2}（其中 {3} 个在另一个 mame 文件夹中）。
ja: MRA が必要とする ROM：{1}、不足：{2}（うち {3} 個は別の mame フォルダにあります）。

it: Usa 'Migra cartella games/mame' per portarle nella cartella usata da MiSTer.
en: Use 'Move the games/mame folder' to bring them to the folder MiSTer uses.
es: Usa 'Mover la carpeta games/mame' para llevarlas a la carpeta que usa MiSTer.
fr: Utilisez 'Déplacer le dossier games/mame' pour les mettre dans le dossier utilisé par MiSTer.
de: Mit 'Ordner games/mame verschieben' in den von MiSTer benutzten Ordner bringen.
zh: 请用"移动 games/mame 文件夹"把它们移到 MiSTer 使用的文件夹。
ja: 「games/mame フォルダを移動」で MiSTer が使うフォルダへ移してください。

it: Nota: alcune mancanti possono essere normali (giochi non forniti da Insert-Coin).
en: Note: some missing ones can be normal (games not supplied by Insert-Coin).
es: Nota: puede ser normal que falten algunas (juegos que Insert-Coin no ofrece).
fr: Note : il peut être normal qu'il en manque (jeux non fournis par Insert-Coin).
de: Hinweis: einige fehlende sind normal (Spiele, die Insert-Coin nicht liefert).
zh: 注意：缺少一些可能是正常的（Insert-Coin 不提供的游戏）。
ja: 注意：一部の不足は正常な場合があります（Insert-Coin が提供しないゲーム）。

it: Controllo CRC (le parti richieste da ogni .mra sono dentro lo zip?): {1} controllati, {2} con CRC diversi.
en: CRC check (are the parts each .mra asks for inside the zip?): {1} checked, {2} with different CRCs.
es: Control CRC (¿están dentro del zip las partes que pide cada .mra?): {1} comprobados, {2} con CRC distintos.
fr: Contrôle CRC (les parties demandées par chaque .mra sont-elles dans le zip ?) : {1} contrôlés, {2} avec CRC différents.
de: CRC-Prüfung (sind die von jeder .mra verlangten Teile im zip?): {1} geprüft, {2} mit anderen CRCs.
zh: CRC 检查（每个 .mra 要求的部分是否都在 zip 中？）：已检查 {1}，CRC 不同 {2}。
ja: CRC の確認（各 .mra が必要とする部分は zip にありますか？）：確認 {1}、CRC が違う {2}。

it: Questi zip esistono ma sono una versione diversa da quella che l'MRA si aspetta:
en: These zips exist but are a different version from the one the MRA expects:
es: Estos zip existen pero son una versión distinta de la que espera el MRA:
fr: Ces zip existent mais ne sont pas la version attendue par le MRA :
de: Diese zips gibt es, aber in einer anderen Version als vom MRA erwartet:
zh: 这些 zip 存在，但版本与 MRA 要求的不同：
ja: 次の zip はありますが、MRA が必要とする版と違います：

it: CRC trovati
en: CRCs found
es: CRC encontrados
fr: CRC trouvés
de: gefundene CRCs
zh: 找到的 CRC
ja: 見つかった CRC

it: Collegamenti morti (saltati, puntano a file o cartelle che non esistono):
en: Dead links (skipped, they point to files or folders that do not exist):
es: Enlaces rotos (omitidos, apuntan a archivos o carpetas que no existen):
fr: Liens morts (ignorés, ils pointent vers des fichiers ou dossiers inexistants) :
de: Tote Links (übersprungen, sie zeigen auf Dateien oder Ordner, die es nicht gibt):
zh: 失效链接（已跳过，指向不存在的文件或文件夹）：
ja: 切れたリンク（無視、存在しないファイルやフォルダを指しています）：

it:   ... e altri {1} (elenco completo: {2}/mra_deadlinks.txt)
en:   ... and {1} more (full list: {2}/mra_deadlinks.txt)
es:   ... y otros {1} (lista completa: {2}/mra_deadlinks.txt)
fr:   ... et {1} autres (liste complète : {2}/mra_deadlinks.txt)
de:   ... und {1} weitere (ganze Liste: {2}/mra_deadlinks.txt)
zh:   ... 还有 {1} 个（完整列表：{2}/mra_deadlinks.txt）
ja:   ... 他 {1} 個（全リスト：{2}/mra_deadlinks.txt）

it: MRA: {1} ROM richieste, {2} mancanti ({3} in altre cartelle), CRC diversi: {4}
en: MRA: {1} ROMs needed, {2} missing ({3} in other folders), different CRCs: {4}
es: MRA: {1} ROM pedidas, {2} faltan ({3} en otras carpetas), CRC distintos: {4}
fr: MRA : {1} ROM demandées, {2} manquantes ({3} dans d'autres dossiers), CRC différents : {4}
de: MRA: {1} ROMs verlangt, {2} fehlen ({3} in anderen Ordnern), andere CRCs: {4}
zh: MRA：需要 {1} 个 ROM，缺少 {2}（在其他文件夹中 {3}），CRC 不同：{4}
ja: MRA：必要な ROM {1}、不足 {2}（他のフォルダに {3}）、CRC が違う：{4}

it: MAME: {1} - download ROM MAME saltato.
en: MAME: {1} - download of the MAME ROMs skipped.
es: MAME: {1} - descarga de las ROM MAME omitida.
fr: MAME : {1} - téléchargement des ROM MAME ignoré.
de: MAME: {1} - Download der MAME-ROMs übersprungen.
zh: MAME：{1} - 已跳过 MAME ROM 下载。
ja: MAME：{1} - MAME ROM のダウンロードを省略しました。

it: {1} (verificato)
en: {1} (checked)
es: {1} (comprobado)
fr: {1} (vérifié)
de: {1} (geprüft)
zh: {1}（已检查）
ja: {1}（確認済み）

it: {1} presente
en: {1} present
es: {1} presente
fr: {1} présent
de: {1} vorhanden
zh: {1} 存在
ja: {1} あり

it: Errore {1}: {2}
en: Error {1}: {2}
es: Error {1}: {2}
fr: Erreur {1} : {2}
de: Fehler {1}: {2}
zh: 错误 {1}：{2}
ja: エラー {1}：{2}

it: Crea/aggiorna il menu Insert-Coin (MRA arcade)
en: Create/update the Insert-Coin menu (arcade MRAs)
es: Crear/actualizar el menú Insert-Coin (MRA arcade)
fr: Créer/mettre à jour le menu Insert-Coin (MRA arcade)
de: Insert-Coin-Menü anlegen/aktualisieren (Arcade-MRAs)
zh: 创建/更新 Insert-Coin 菜单（街机 MRA）
ja: Insert-Coin メニューを作成/更新（アーケード MRA）

it: Risorse aggiuntive (core arcade rbf e MRA extra)
en: Extra resources (arcade rbf cores and extra MRAs)
es: Recursos adicionales (cores arcade rbf y MRA extra)
fr: Ressources supplémentaires (cores arcade rbf et MRA)
de: Zusatzdaten (Arcade-Cores rbf und weitere MRAs)
zh: 额外资源（街机 rbf 核心和额外 MRA）
ja: 追加リソース（アーケード rbf コアと追加 MRA）

it: Aggiorna core console e home computer (rbf)
en: Update console and home computer cores (rbf)
es: Actualizar cores de consolas y ordenadores (rbf)
fr: Mettre à jour les cores consoles et ordinateurs (rbf)
de: Konsolen- und Computer-Cores aktualisieren (rbf)
zh: 更新主机和电脑核心 (rbf)
ja: 家庭用ゲーム機とパソコンのコアを更新 (rbf)

it: Scarica ROM MAME (nella cartella scelta: SD o USB)
en: Download MAME ROMs (to the chosen folder: SD or USB)
es: Descargar ROM MAME (en la carpeta elegida: SD o USB)
fr: Télécharger les ROM MAME (dossier choisi : SD ou USB)
de: MAME-ROMs laden (in den gewählten Ordner: SD oder USB)
zh: 下载 MAME ROM（到所选文件夹：SD 或 USB）
ja: MAME ROM をダウンロード（選択したフォルダ：SD または USB）

it: Scarica ROM Neo Geo (SD o USB)
en: Download Neo Geo ROMs (SD or USB)
es: Descargar ROM Neo Geo (SD o USB)
fr: Télécharger les ROM Neo Geo (SD ou USB)
de: Neo-Geo-ROMs laden (SD oder USB)
zh: 下载 Neo Geo ROM（SD 或 USB）
ja: Neo Geo ROM をダウンロード（SD または USB）

it: Scarica Game & Watch (SD o USB)
en: Download Game & Watch (SD or USB)
es: Descargar Game & Watch (SD o USB)
fr: Télécharger les Game & Watch (SD ou USB)
de: Game & Watch laden (SD oder USB)
zh: 下载 Game & Watch（SD 或 USB）
ja: Game & Watch をダウンロード（SD または USB）

it: Aggiorna il Main MiSTer beta (poi riavvio)
en: Update the MiSTer Main beta (then restart)
es: Actualizar el Main MiSTer beta (luego reinicio)
fr: Mettre à jour le Main MiSTer beta (puis redémarrage)
de: Main MiSTer beta aktualisieren (danach Neustart)
zh: 更新 MiSTer Main 测试版（然后重启）
ja: MiSTer Main ベータ版を更新（その後再起動）

it: Core Single/Dual SDRAM
en: Single/Dual SDRAM cores
es: Cores Single/Dual SDRAM
fr: Cores Single/Dual SDRAM
de: Single/Dual-SDRAM-Cores
zh: Single/Dual SDRAM 核心
ja: Single/Dual SDRAM コア

it: Elimina i vecchi file .mgl delle console
en: Delete the old console .mgl files
es: Borrar los viejos archivos .mgl de consolas
fr: Effacer les anciens fichiers .mgl des consoles
de: Alte .mgl-Dateien der Konsolen löschen
zh: 删除旧的主机 .mgl 文件
ja: 古い家庭用ゲーム機の .mgl を削除

it: Elimina i core obsoleti
en: Delete obsolete cores
es: Borrar los cores obsoletos
fr: Effacer les cores obsolètes
de: Veraltete Cores löschen
zh: 删除过时的核心
ja: 古くなったコアを削除

it: Elimina altri file inutili (vecchie versioni)
en: Delete other useless files (old versions)
es: Borrar otros archivos inútiles (versiones viejas)
fr: Effacer d'autres fichiers inutiles (vieilles versions)
de: Andere unnötige Dateien löschen (alte Versionen)
zh: 删除其他无用文件（旧版本）
ja: その他の不要なファイルを削除（旧版）

it: Cartella Essential
en: Essential folder
es: Carpeta Essential
fr: Dossier Essential
de: Ordner Essential
zh: Essential 文件夹
ja: Essential フォルダ

it: Menu Insert-Coin nella radice (non in _Arcade)
en: Insert-Coin menu in the root (not in _Arcade)
es: Menú Insert-Coin en la raíz (no en _Arcade)
fr: Menu Insert-Coin à la racine (pas dans _Arcade)
de: Insert-Coin-Menü im Hauptordner (nicht in _Arcade)
zh: Insert-Coin 菜单放在根目录（不在 _Arcade 中）
ja: Insert-Coin メニューを最上位に置く（_Arcade の外）

it: Cartelle per sistema
en: Folders by system
es: Carpetas por sistema
fr: Dossiers par système
de: Ordner nach System
zh: 按系统分文件夹
ja: システム別フォルダ

it: Cartelle per genere
en: Folders by genre
es: Carpetas por género
fr: Dossiers par genre
de: Ordner nach Genre
zh: 按类型分文件夹
ja: ジャンル別フォルダ

it: Sottocartelle per produttore
en: Subfolders by manufacturer
es: Subcarpetas por fabricante
fr: Sous-dossiers par fabricant
de: Unterordner nach Hersteller
zh: 按厂商分子文件夹
ja: メーカー別サブフォルダ

it: Genere: Action
en: Genre: Action
es: Género: Acción
fr: Genre : Action
de: Genre: Action
zh: 类型：动作
ja: ジャンル：アクション

it: Genere: Beat em up
en: Genre: Beat em up
es: Género: Beat em up
fr: Genre : Beat em up
de: Genre: Beat em up
zh: 类型：清版动作
ja: ジャンル：ベルトアクション

it: Genere: Orizzontali
en: Genre: Horizontal
es: Género: Horizontales
fr: Genre : Horizontaux
de: Genre: Horizontal
zh: 类型：横向
ja: ジャンル：横画面

it: Cartella Novita
en: Newest folder
es: Carpeta Novedades
fr: Dossier Nouveautés
de: Ordner Neuheiten
zh: 最新游戏文件夹
ja: 新着フォルダ

it: Genere: Puzzle
en: Genre: Puzzle
es: Género: Puzzle
fr: Genre : Puzzle
de: Genre: Puzzle
zh: 类型：益智
ja: ジャンル：パズル

it: Genere: Sport
en: Genre: Sport
es: Género: Deportes
fr: Genre : Sport
de: Genre: Sport
zh: 类型：体育
ja: ジャンル：スポーツ

it: Genere: Sparatutto orizzontali
en: Genre: Horizontal shooters
es: Género: Disparos horizontales
fr: Genre : Tir horizontal
de: Genre: Shooter horizontal
zh: 类型：横向射击
ja: ジャンル：横スクロールシューティング

it: Genere: Sparatutto verticali
en: Genre: Vertical shooters
es: Género: Disparos verticales
fr: Genre : Tir vertical
de: Genre: Shooter vertikal
zh: 类型：纵向射击
ja: ジャンル：縦スクロールシューティング

it: Genere: Verticali
en: Genre: Vertical
es: Género: Verticales
fr: Genre : Verticaux
de: Genre: Vertikal
zh: 类型：纵向
ja: ジャンル：縦画面

it: Genere: Picchiaduro
en: Genre: Fighting
es: Género: Lucha
fr: Genre : Combat
de: Genre: Kampfspiele
zh: 类型：格斗
ja: ジャンル：格闘

it: Genere: Run and gun orizzontali
en: Genre: Horizontal run and gun
es: Género: Run and gun horizontales
fr: Genre : Run and gun horizontaux
de: Genre: Run and gun horizontal
zh: 类型：横向跑动射击
ja: ジャンル：ラン&ガン（横）

it: Genere: Run and gun verticali
en: Genre: Vertical run and gun
es: Género: Run and gun verticales
fr: Genre : Run and gun verticaux
de: Genre: Run and gun vertikal
zh: 类型：纵向跑动射击
ja: ジャンル：ラン&ガン（縦）

it: opzione sconosciuta: {1}
en: unknown option: {1}
es: opción desconocida: {1}
fr: option inconnue : {1}
de: unbekannte Option: {1}
zh: 未知选项：{1}
ja: 不明なオプション：{1}

it: valore non valido: {1}
en: value not valid: {1}
es: valor no válido: {1}
fr: valeur non valide : {1}
de: ungültiger Wert: {1}
zh: 无效的值：{1}
ja: 無効な値：{1}

it: cartella Insert-Coin non trovata ({1})
en: Insert-Coin folder not found ({1})
es: carpeta de Insert-Coin no encontrada ({1})
fr: dossier Insert-Coin introuvable ({1})
de: Insert-Coin-Ordner nicht gefunden ({1})
zh: 找不到 Insert-Coin 文件夹 ({1})
ja: Insert-Coin フォルダがありません ({1})

it: scrittura di setup.ini non riuscita
en: could not write setup.ini
es: no se pudo escribir setup.ini
fr: échec de l'écriture de setup.ini
de: setup.ini konnte nicht geschrieben werden
zh: 无法写入 setup.ini
ja: setup.ini に書き込めませんでした

it: MiSTer usa gia' {1}, che ha la precedenza su {2}: i file scaricati in {2} non verrebbero visti. Scegli il dispositivo di {1}.
en: MiSTer already uses {1}, which has priority over {2}: files downloaded to {2} would not be seen. Choose the device of {1}.
es: MiSTer ya usa {1}, que tiene prioridad sobre {2}: los archivos descargados en {2} no se verían. Elige el dispositivo de {1}.
fr: MiSTer utilise déjà {1}, prioritaire sur {2} : les fichiers téléchargés dans {2} ne seraient pas vus. Choisissez le périphérique de {1}.
de: MiSTer benutzt schon {1}, das Vorrang vor {2} hat: Dateien in {2} würden nicht gesehen. Das Gerät von {1} wählen.
zh: MiSTer 已在使用 {1}，它优先于 {2}：下载到 {2} 的文件不会被看到。请选择 {1} 所在的设备。
ja: MiSTer はすでに {1} を使っていて、{2} より優先されます：{2} に保存したファイルは認識されません。{1} の機器を選んでください。

it: Copia %d di %d: %s
en: Copying %d of %d: %s
es: Copia %d de %d: %s
fr: Copie %d sur %d : %s
de: Kopie %d von %d: %s
zh: 正在复制 %d / %d：%s
ja: コピー中 %d / %d：%s

it: copia diversa dall originale
en: the copy differs from the original
es: la copia es distinta del original
fr: la copie diffère de l'original
de: Kopie weicht vom Original ab
zh: 副本与原文件不同
ja: コピーが元のファイルと違います

it: ERRORE copia %s: %s
en: ERROR copying %s: %s
es: ERROR al copiar %s: %s
fr: ERREUR de copie %s : %s
de: FEHLER beim Kopieren von %s: %s
zh: 复制 %s 出错：%s
ja: コピーエラー %s：%s

it: romsets.xml: download non riuscito (file attuale tenuto)
en: romsets.xml: download failed (current file kept)
es: romsets.xml: descarga fallida (se conserva el archivo actual)
fr: romsets.xml : échec du téléchargement (fichier actuel gardé)
de: romsets.xml: Download fehlgeschlagen (aktuelle Datei behalten)
zh: romsets.xml：下载失败（保留当前文件）
ja: romsets.xml：ダウンロード失敗（現在のファイルを保持）

it: romsets.xml: gia' aggiornato
en: romsets.xml: already up to date
es: romsets.xml: ya actualizado
fr: romsets.xml : déjà à jour
de: romsets.xml: schon aktuell
zh: romsets.xml：已是最新
ja: romsets.xml：最新です

it: romsets.xml: aggiornato ({1}/romsets.xml)
en: romsets.xml: updated ({1}/romsets.xml)
es: romsets.xml: actualizado ({1}/romsets.xml)
fr: romsets.xml : mis à jour ({1}/romsets.xml)
de: romsets.xml: aktualisiert ({1}/romsets.xml)
zh: romsets.xml：已更新 ({1}/romsets.xml)
ja: romsets.xml：更新しました ({1}/romsets.xml)

it: aggiornato
en: updated
es: actualizado
fr: mis à jour
de: aktualisiert
zh: 已更新
ja: 更新しました

it: ERRORE: {1} ({2}) non e' montato.
en: ERROR: {1} ({2}) is not mounted.
es: ERROR: {1} ({2}) no está montado.
fr: ERREUR : {1} ({2}) n'est pas monté.
de: FEHLER: {1} ({2}) ist nicht eingebunden.
zh: 错误：{1} ({2}) 未挂载。
ja: エラー：{1} ({2}) がマウントされていません。

it: {1} non montato
en: {1} not mounted
es: {1} no montado
fr: {1} non monté
de: {1} nicht eingebunden
zh: {1} 未挂载
ja: {1} がマウントされていません

it: ERRORE: {1} contiene file: vanno prima copiati in {2} (non confermato).
en: ERROR: {1} contains files: they must first be copied to {2} (not confirmed).
es: ERROR: {1} contiene archivos: antes hay que copiarlos en {2} (no confirmado).
fr: ERREUR : {1} contient des fichiers : il faut d'abord les copier dans {2} (non confirmé).
de: FEHLER: {1} enthält Dateien: sie müssen zuerst nach {2} kopiert werden (nicht bestätigt).
zh: 错误：{1} 中有文件：必须先复制到 {2}（未确认）。
ja: エラー：{1} にファイルがあります：先に {2} へコピーが必要です（未確認）。

it: ERRORE: impossibile creare {1}
en: ERROR: cannot create {1}
es: ERROR: no se puede crear {1}
fr: ERREUR : impossible de créer {1}
de: FEHLER: {1} kann nicht angelegt werden
zh: 错误：无法创建 {1}
ja: エラー：{1} を作成できません

it: ERRORE: test di scrittura/lettura fallito su {1}
en: ERROR: write/read test failed on {1}
es: ERROR: la prueba de escritura/lectura falló en {1}
fr: ERREUR : échec du test d'écriture/lecture sur {1}
de: FEHLER: Schreib-/Lesetest auf {1} fehlgeschlagen
zh: 错误：在 {1} 上的读写测试失败
ja: エラー：{1} の読み書きテストに失敗しました

it: Copia dei file di {1} in {2} (MiSTer usera' la nuova cartella)...
en: Copying the files of {1} to {2} (MiSTer will use the new folder)...
es: Copia de los archivos de {1} en {2} (MiSTer usará la carpeta nueva)...
fr: Copie des fichiers de {1} dans {2} (MiSTer utilisera le nouveau dossier)...
de: Dateien aus {1} werden nach {2} kopiert (MiSTer benutzt dann den neuen Ordner)...
zh: 正在把 {1} 的文件复制到 {2}（MiSTer 将使用新文件夹）...
ja: {1} のファイルを {2} にコピー中（MiSTer は新しいフォルダを使います）...

it: Copiati {1}, gia' presenti {2}, errori {3}
en: Copied {1}, already present {2}, errors {3}
es: Copiados {1}, ya presentes {2}, errores {3}
fr: Copiés {1}, déjà présents {2}, erreurs {3}
de: Kopiert {1}, schon vorhanden {2}, Fehler {3}
zh: 已复制 {1}，已存在 {2}，错误 {3}
ja: コピー {1}、既存 {2}、エラー {3}

it: ERRORE: copia non completa: download annullato, nulla cancellato.
en: ERROR: copy not complete: download cancelled, nothing deleted.
es: ERROR: copia incompleta: descarga cancelada, no se ha borrado nada.
fr: ERREUR : copie incomplète : téléchargement annulé, rien n'a été effacé.
de: FEHLER: Kopie unvollständig: Download abgebrochen, nichts gelöscht.
zh: 错误：复制不完整：已取消下载，没有删除任何文件。
ja: エラー：コピーが不完全です：ダウンロードを中止、何も削除していません。

it: copia da {1} non completa
en: copy from {1} not complete
es: copia de {1} incompleta
fr: copie de {1} incomplète
de: Kopie aus {1} unvollständig
zh: 从 {1} 的复制不完整
ja: {1} からのコピーが不完全です

it: da {1}: {2} copiati (originali non cancellati)
en: from {1}: {2} copied (originals not deleted)
es: de {1}: {2} copiados (originales no borrados)
fr: de {1} : {2} copiés (originaux non effacés)
de: aus {1}: {2} kopiert (Originale nicht gelöscht)
zh: 来自 {1}：已复制 {2}（未删除原文件）
ja: {1} から：{2} 個コピー（元のファイルは削除していません）

it: ERRORE: elenco {1} non disponibile ({2})
en: ERROR: {1} list not available ({2})
es: ERROR: lista {1} no disponible ({2})
fr: ERREUR : liste {1} non disponible ({2})
de: FEHLER: Liste {1} nicht verfügbar ({2})
zh: 错误：{1} 列表不可用 ({2})
ja: エラー：リスト {1} を利用できません ({2})

it: ERRORE: spazio insufficiente su {1}: servono {2}, liberi {3}.
en: ERROR: not enough space on {1}: {2} needed, {3} free.
es: ERROR: espacio insuficiente en {1}: hacen falta {2}, libres {3}.
fr: ERREUR : espace insuffisant sur {1} : il faut {2}, libre {3}.
de: FEHLER: zu wenig Platz auf {1}: {2} nötig, {3} frei.
zh: 错误：{1} 空间不足：需要 {2}，剩余 {3}。
ja: エラー：{1} の空き容量が不足：必要 {2}、空き {3}。

it: {1} in {2} ({3} file nell'elenco Insert-Coin)
en: {1} in {2} ({3} files in the Insert-Coin list)
es: {1} en {2} ({3} archivos en la lista de Insert-Coin)
fr: {1} dans {2} ({3} fichiers dans la liste Insert-Coin)
de: {1} in {2} ({3} Dateien in der Insert-Coin-Liste)
zh: {1} 在 {2} 中（Insert-Coin 列表有 {3} 个文件）
ja: {1} の保存先 {2}（Insert-Coin リストのファイル {3} 個）

it: {1} {2} di {3}: {4}\nscaricati {5} - presenti {6} - errori {7}
en: {1} {2} of {3}: {4}\ndownloaded {5} - present {6} - errors {7}
es: {1} {2} de {3}: {4}\ndescargados {5} - presentes {6} - errores {7}
fr: {1} {2} sur {3} : {4}\ntéléchargés {5} - présents {6} - erreurs {7}
de: {1} {2} von {3}: {4}\ngeladen {5} - vorhanden {6} - Fehler {7}
zh: {1} {2} / {3}：{4}\n已下载 {5} - 存在 {6} - 错误 {7}
ja: {1} {2} / {3}：{4}\nダウンロード {5} - 既存 {6} - エラー {7}

it: {1}: copiato da {2}
en: {1}: copied from {2}
es: {1}: copiado de {2}
fr: {1} : copié depuis {2}
de: {1}: aus {2} kopiert
zh: {1}：已从 {2} 复制
ja: {1}：{2} からコピー

it: copiato da {1}
en: copied from {1}
es: copiado de {1}
fr: copié depuis {1}
de: aus {1} kopiert
zh: 已从 {1} 复制
ja: {1} からコピー

it: {1}: ERRORE: {2}
en: {1}: ERROR: {2}
es: {1}: ERROR: {2}
fr: {1} : ERREUR : {2}
de: {1}: FEHLER: {2}
zh: {1}：错误：{2}
ja: {1}：エラー：{2}

it: Fine {1}: {2} scaricati e verificati, {3} copiati dalla cartella mame, {4} gia' presenti, {5} errori.
en: {1} finished: {2} downloaded and checked, {3} copied from the mame folder, {4} already present, {5} errors.
es: Fin de {1}: {2} descargados y comprobados, {3} copiados de la carpeta mame, {4} ya presentes, {5} errores.
fr: Fin de {1} : {2} téléchargés et vérifiés, {3} copiés depuis le dossier mame, {4} déjà présents, {5} erreurs.
de: {1} fertig: {2} geladen und geprüft, {3} aus dem mame-Ordner kopiert, {4} schon vorhanden, {5} Fehler.
zh: {1} 结束：已下载并检查 {2}，从 mame 文件夹复制 {3}，已存在 {4}，错误 {5}。
ja: {1} 終了：ダウンロードと確認 {2}、mame フォルダからコピー {3}、既存 {4}、エラー {5}。

it: Non scaricati: {1}
en: Not downloaded: {1}
es: No descargados: {1}
fr: Non téléchargés : {1}
de: Nicht geladen: {1}
zh: 未下载：{1}
ja: ダウンロードできなかったもの：{1}

it: {1}: {2} scaricati, {3} copiati, {4} presenti, {5} errori
en: {1}: {2} downloaded, {3} copied, {4} present, {5} errors
es: {1}: {2} descargados, {3} copiados, {4} presentes, {5} errores
fr: {1} : {2} téléchargés, {3} copiés, {4} présents, {5} erreurs
de: {1}: {2} geladen, {3} kopiert, {4} vorhanden, {5} Fehler
zh: {1}：已下载 {2}，已复制 {3}，存在 {4}，错误 {5}
ja: {1}：ダウンロード {2}、コピー {3}、既存 {4}、エラー {5}

it: Main MiSTer: download non riuscito (nulla cambiato)
en: Main MiSTer: download failed (nothing changed)
es: Main MiSTer: descarga fallida (sin cambios)
fr: Main MiSTer : échec du téléchargement (rien n'a changé)
de: Main MiSTer: Download fehlgeschlagen (nichts geändert)
zh: Main MiSTer：下载失败（没有改变）
ja: Main MiSTer：ダウンロード失敗（変更なし）

it: Main MiSTer: file scaricato non valido (nulla cambiato)
en: Main MiSTer: downloaded file not valid (nothing changed)
es: Main MiSTer: archivo descargado no válido (sin cambios)
fr: Main MiSTer : fichier téléchargé non valide (rien n'a changé)
de: Main MiSTer: geladene Datei ungültig (nichts geändert)
zh: Main MiSTer：下载的文件无效（没有改变）
ja: Main MiSTer：ダウンロードしたファイルが無効（変更なし）

it: file non valido
en: file not valid
es: archivo no válido
fr: fichier non valide
de: ungültige Datei
zh: 文件无效
ja: ファイルが無効です

it: Main MiSTer: gia' aggiornato
en: Main MiSTer: already up to date
es: Main MiSTer: ya actualizado
fr: Main MiSTer : déjà à jour
de: Main MiSTer: schon aktuell
zh: Main MiSTer：已是最新
ja: Main MiSTer：最新です

it: Main MiSTer: installazione non riuscita
en: Main MiSTer: installation failed
es: Main MiSTer: instalación fallida
fr: Main MiSTer : échec de l'installation
de: Main MiSTer: Installation fehlgeschlagen
zh: Main MiSTer：安装失败
ja: Main MiSTer：インストール失敗

it: Main MiSTer aggiornato (il precedente e' in {1}.bak). Serve un riavvio.
en: Main MiSTer updated (the previous one is in {1}.bak). A restart is needed.
es: Main MiSTer actualizado (el anterior está en {1}.bak). Hace falta reiniciar.
fr: Main MiSTer mis à jour (le précédent est dans {1}.bak). Un redémarrage est nécessaire.
de: Main MiSTer aktualisiert (der alte liegt in {1}.bak). Ein Neustart ist nötig.
zh: Main MiSTer 已更新（旧版本在 {1}.bak）。需要重启。
ja: Main MiSTer を更新しました（以前の版は {1}.bak）。再起動が必要です。

it: aggiornato, precedente in MiSTer.bak
en: updated, previous one in MiSTer.bak
es: actualizado, el anterior en MiSTer.bak
fr: mis à jour, précédent dans MiSTer.bak
de: aktualisiert, alter in MiSTer.bak
zh: 已更新，旧版本在 MiSTer.bak
ja: 更新済み、以前の版は MiSTer.bak

it: elenco troppo grande
en: list too big
es: lista demasiado grande
fr: liste trop grande
de: Liste zu groß
zh: 列表太大
ja: リストが大きすぎます

it: elenco illeggibile: %s
en: unreadable list: %s
es: lista ilegible: %s
fr: liste illisible : %s
de: Liste unlesbar: %s
zh: 无法读取列表：%s
ja: リストを読めません：%s

it: elenco non di Insert-Coin
en: not an Insert-Coin list
es: la lista no es de Insert-Coin
fr: la liste n'est pas d'Insert-Coin
de: keine Insert-Coin-Liste
zh: 不是 Insert-Coin 的列表
ja: Insert-Coin のリストではありません

it: indirizzo dei file non ammesso
en: address of the files not allowed
es: dirección de los archivos no permitida
fr: adresse des fichiers non autorisée
de: Adresse der Dateien nicht erlaubt
zh: 不允许的文件地址
ja: 許可されていないファイルのアドレス

it: elenco file non valido
en: file list not valid
es: lista de archivos no válida
fr: liste de fichiers non valide
de: ungültige Dateiliste
zh: 文件列表无效
ja: ファイルリストが無効です

it: percorso non ammesso: %r
en: path not allowed: %r
es: ruta no permitida: %r
fr: chemin non autorisé : %r
de: Pfad nicht erlaubt: %r
zh: 不允许的路径：%r
ja: 許可されていないパス：%r

it: MD5 non valido: %s
en: MD5 not valid: %s
es: MD5 no válido: %s
fr: MD5 non valide : %s
de: ungültige MD5: %s
zh: MD5 无效：%s
ja: 無効な MD5：%s

it: dimensione non valida: %s
en: size not valid: %s
es: dimensión no válida: %s
fr: taille non valide : %s
de: ungültige Größe: %s
zh: 大小无效：%s
ja: 無効なサイズ：%s

it: indirizzo non ammesso: %s
en: address not allowed: %s
es: dirección no permitida: %s
fr: adresse non autorisée : %s
de: Adresse nicht erlaubt: %s
zh: 不允许的地址：%s
ja: 許可されていないアドレス：%s

it: percorso fuori dalla scheda: %s
en: path outside the card: %s
es: ruta fuera de la tarjeta: %s
fr: chemin hors de la carte : %s
de: Pfad außerhalb der Karte: %s
zh: 路径在存储卡之外：%s
ja: カードの外のパス：%s

it: al posto del file c'e' una cartella: %s
en: there is a folder in place of the file: %s
es: hay una carpeta en lugar del archivo: %s
fr: il y a un dossier à la place du fichier : %s
de: statt der Datei gibt es einen Ordner: %s
zh: 该文件的位置是一个文件夹：%s
ja: ファイルの場所にフォルダがあります：%s

it: names.ini non creato
en: names.ini not created
es: names.ini no creado
fr: names.ini non créé
de: names.ini nicht angelegt
zh: 没有创建 names.ini
ja: names.ini は作成されませんでした

it: Python non trovato: impossibile leggere l'elenco di Insert-Coin.
en: Python not found: cannot read the Insert-Coin list.
es: Python no encontrado: no se puede leer la lista de Insert-Coin.
fr: Python introuvable : impossible de lire la liste d'Insert-Coin.
de: Python nicht gefunden: Insert-Coin-Liste nicht lesbar.
zh: 找不到 Python：无法读取 Insert-Coin 列表。
ja: Python がありません：Insert-Coin のリストを読めません。

it: Scarico l'elenco ufficiale dei file di Insert-Coin...
en: Downloading the official list of the Insert-Coin files...
es: Descargando la lista oficial de archivos de Insert-Coin...
fr: Téléchargement de la liste officielle des fichiers Insert-Coin...
de: Offizielle Liste der Insert-Coin-Dateien wird geladen...
zh: 正在下载 Insert-Coin 文件的官方列表...
ja: Insert-Coin の公式ファイルリストをダウンロード中...

it: Elenco di Insert-Coin non scaricato (connessione internet?). Nulla e' stato cambiato.
en: Insert-Coin list not downloaded (internet connection?). Nothing was changed.
es: Lista de Insert-Coin no descargada (¿conexión a internet?). No se ha cambiado nada.
fr: Liste d'Insert-Coin non téléchargée (connexion internet ?). Rien n'a été changé.
de: Insert-Coin-Liste nicht geladen (Internetverbindung?). Nichts wurde geändert.
zh: Insert-Coin 列表未下载（网络连接？）。没有任何改变。
ja: Insert-Coin のリストをダウンロードできません（ネット接続？）。何も変更していません。

it: elenco non scaricato
en: list not downloaded
es: lista no descargada
fr: liste non téléchargée
de: Liste nicht geladen
zh: 列表未下载
ja: リストをダウンロードできません

it: Elenco di Insert-Coin rifiutato: {1}. Nulla e' stato cambiato.
en: Insert-Coin list refused: {1}. Nothing was changed.
es: Lista de Insert-Coin rechazada: {1}. No se ha cambiado nada.
fr: Liste d'Insert-Coin refusée : {1}. Rien n'a été changé.
de: Insert-Coin-Liste abgelehnt: {1}. Nichts wurde geändert.
zh: Insert-Coin 列表被拒绝：{1}。没有任何改变。
ja: Insert-Coin のリストを拒否：{1}。何も変更していません。

it: elenco rifiutato
en: list refused
es: lista rechazada
fr: liste refusée
de: Liste abgelehnt
zh: 列表被拒绝
ja: リストを拒否しました

it: Insert-Coin: file {1} di {2}\n{3}
en: Insert-Coin: file {1} of {2}\n{3}
es: Insert-Coin: archivo {1} de {2}\n{3}
fr: Insert-Coin : fichier {1} sur {2}\n{3}
de: Insert-Coin: Datei {1} von {2}\n{3}
zh: Insert-Coin：文件 {1} / {2}\n{3}
ja: Insert-Coin：ファイル {1} / {2}\n{3}

it: ERRORE cartella: {1}
en: ERROR folder: {1}
es: ERROR de carpeta: {1}
fr: ERREUR dossier : {1}
de: FEHLER Ordner: {1}
zh: 文件夹错误：{1}
ja: フォルダエラー：{1}

it: ERRORE download: {1}
en: ERROR download: {1}
es: ERROR de descarga: {1}
fr: ERREUR téléchargement : {1}
de: FEHLER Download: {1}
zh: 下载错误：{1}
ja: ダウンロードエラー：{1}

it: ERRORE controllo MD5: {1} (file scartato)
en: ERROR MD5 check: {1} (file discarded)
es: ERROR de control MD5: {1} (archivo descartado)
fr: ERREUR contrôle MD5 : {1} (fichier écarté)
de: FEHLER MD5-Prüfung: {1} (Datei verworfen)
zh: MD5 检查错误：{1}（已舍弃文件）
ja: MD5 確認エラー：{1}（ファイルを破棄）

it: MD5 diverso
en: different MD5
es: MD5 distinto
fr: MD5 différent
de: andere MD5
zh: MD5 不同
ja: MD5 が違います

it: NUOVO: {1}
en: NEW: {1}
es: NUEVO: {1}
fr: NOUVEAU : {1}
de: NEU: {1}
zh: 新增：{1}
ja: 新規：{1}

it: AGGIORNATO: {1}
en: UPDATED: {1}
es: ACTUALIZADO: {1}
fr: MIS À JOUR : {1}
de: AKTUALISIERT: {1}
zh: 已更新：{1}
ja: 更新：{1}

it: ERRORE scrittura: {1}
en: ERROR writing: {1}
es: ERROR de escritura: {1}
fr: ERREUR d'écriture : {1}
de: FEHLER beim Schreiben: {1}
zh: 写入错误：{1}
ja: 書き込みエラー：{1}

it: Insert-Coin: impostazioni (setup.ini, names.ini)...
en: Insert-Coin: settings (setup.ini, names.ini)...
es: Insert-Coin: ajustes (setup.ini, names.ini)...
fr: Insert-Coin : réglages (setup.ini, names.ini)...
de: Insert-Coin: Einstellungen (setup.ini, names.ini)...
zh: Insert-Coin：设置 (setup.ini, names.ini)...
ja: Insert-Coin：設定 (setup.ini, names.ini)...

it: Attenzione: setup.ini / names.ini non preparati ({1}).
en: Warning: setup.ini / names.ini not prepared ({1}).
es: Atención: setup.ini / names.ini no preparados ({1}).
fr: Attention : setup.ini / names.ini non préparés ({1}).
de: Achtung: setup.ini / names.ini nicht vorbereitet ({1}).
zh: 注意：setup.ini / names.ini 未准备好 ({1})。
ja: 注意：setup.ini / names.ini を準備できません ({1})。

it: Insert-Coin: fatto
en: Insert-Coin: done
es: Insert-Coin: hecho
fr: Insert-Coin : terminé
de: Insert-Coin: fertig
zh: Insert-Coin：完成
ja: Insert-Coin：完了

it: File di Insert-Coin: elenco ufficiale di {1} file.
en: Insert-Coin files: official list of {1} files.
es: Archivos de Insert-Coin: lista oficial de {1} archivos.
fr: Fichiers d'Insert-Coin : liste officielle de {1} fichiers.
de: Insert-Coin-Dateien: offizielle Liste mit {1} Dateien.
zh: Insert-Coin 文件：官方列表共 {1} 个文件。
ja: Insert-Coin のファイル：公式リスト {1} 個。

it: Risultato: {1} nuovi, {2} aggiornati, {3} gia' a posto, {4} errori.
en: Result: {1} new, {2} updated, {3} already fine, {4} errors.
es: Resultado: {1} nuevos, {2} actualizados, {3} ya correctos, {4} errores.
fr: Résultat : {1} nouveaux, {2} mis à jour, {3} déjà en ordre, {4} erreurs.
de: Ergebnis: {1} neu, {2} aktualisiert, {3} schon in Ordnung, {4} Fehler.
zh: 结果：新增 {1}，已更新 {2}，已正确 {3}，错误 {4}。
ja: 結果：新規 {1}、更新 {2}、変更不要 {3}、エラー {4}。

it: Le versioni precedenti dei file aggiornati sono in {1}
en: The previous versions of the updated files are in {1}
es: Las versiones anteriores de los archivos actualizados están en {1}
fr: Les versions précédentes des fichiers mis à jour sont dans {1}
de: Die alten Versionen der aktualisierten Dateien liegen in {1}
zh: 被更新文件的旧版本在 {1}
ja: 更新したファイルの以前の版は {1} にあります

it: {1} nuovi, {2} aggiornati, {3} uguali, {4} errori
en: {1} new, {2} updated, {3} the same, {4} errors
es: {1} nuevos, {2} actualizados, {3} iguales, {4} errores
fr: {1} nouveaux, {2} mis à jour, {3} identiques, {4} erreurs
de: {1} neu, {2} aktualisiert, {3} gleich, {4} Fehler
zh: 新增 {1}，已更新 {2}，相同 {3}，错误 {4}
ja: 新規 {1}、更新 {2}、同じ {3}、エラー {4}

it: Installa / aggiorna Insert-Coin
en: Install / update Insert-Coin
es: Instalar / actualizar Insert-Coin
fr: Installer / mettre à jour Insert-Coin
de: Insert-Coin installieren / aktualisieren
zh: 安装 / 更新 Insert-Coin
ja: Insert-Coin をインストール / 更新

it: File di Insert-Coin: esito
en: Insert-Coin files: result
es: Archivos de Insert-Coin: resultado
fr: Fichiers d'Insert-Coin : résultat
de: Insert-Coin-Dateien: Ergebnis
zh: Insert-Coin 文件：结果
ja: Insert-Coin のファイル：結果

it: run.sh di Insert-Coin non trovato in {1}
en: run.sh of Insert-Coin not found in {1}
es: run.sh de Insert-Coin no encontrado en {1}
fr: run.sh d'Insert-Coin introuvable dans {1}
de: run.sh von Insert-Coin nicht gefunden in {1}
zh: 在 {1} 中找不到 Insert-Coin 的 run.sh
ja: {1} に Insert-Coin の run.sh がありません

it: setup.ini non pronto
en: setup.ini not ready
es: setup.ini no está listo
fr: setup.ini n'est pas prêt
de: setup.ini nicht bereit
zh: setup.ini 未准备好
ja: setup.ini の準備ができていません

it: uscita {1}
en: exit code {1}
es: salida {1}
fr: sortie {1}
de: Ende-Code {1}
zh: 退出代码 {1}
ja: 終了コード {1}

it: === File di Insert-Coin (elenco ufficiale) ===
en: === Insert-Coin files (official list) ===
es: === Archivos de Insert-Coin (lista oficial) ===
fr: === Fichiers d'Insert-Coin (liste officielle) ===
de: === Insert-Coin-Dateien (offizielle Liste) ===
zh: === Insert-Coin 文件（官方列表） ===
ja: === Insert-Coin のファイル（公式リスト） ===

it: Insert-Coin non installato: aggiornamento annullato.
en: Insert-Coin not installed: update cancelled.
es: Insert-Coin no instalado: actualización cancelada.
fr: Insert-Coin non installé : mise à jour annulée.
de: Insert-Coin nicht installiert: Aktualisierung abgebrochen.
zh: Insert-Coin 未安装：已取消更新。
ja: Insert-Coin がインストールされていません：更新を中止しました。

it: Proseguo con i file di Insert-Coin gia' installati.
en: Going on with the Insert-Coin files already installed.
es: Sigo con los archivos de Insert-Coin ya instalados.
fr: On continue avec les fichiers Insert-Coin déjà installés.
de: Weiter mit den schon installierten Insert-Coin-Dateien.
zh: 继续使用已安装的 Insert-Coin 文件。
ja: インストール済みの Insert-Coin のファイルで続けます。

it: === Aggiornamento Insert-Coin (run.sh) ===
en: === Insert-Coin update (run.sh) ===
es: === Actualización de Insert-Coin (run.sh) ===
fr: === Mise à jour d'Insert-Coin (run.sh) ===
de: === Insert-Coin-Aktualisierung (run.sh) ===
zh: === Insert-Coin 更新 (run.sh) ===
ja: === Insert-Coin の更新 (run.sh) ===

it: run.sh di Insert-Coin terminato con errori.
en: run.sh of Insert-Coin ended with errors.
es: run.sh de Insert-Coin ha terminado con errores.
fr: run.sh d'Insert-Coin s'est terminé avec des erreurs.
de: run.sh von Insert-Coin endete mit Fehlern.
zh: Insert-Coin 的 run.sh 结束时有错误。
ja: Insert-Coin の run.sh がエラーで終了しました。

it: === ROM MAME ===
en: === MAME ROMs ===
es: === ROM MAME ===
fr: === ROM MAME ===
de: === MAME-ROMs ===
zh: === MAME ROM ===
ja: === MAME ROM ===

it: === ROM Neo Geo ===
en: === Neo Geo ROMs ===
es: === ROM Neo Geo ===
fr: === ROM Neo Geo ===
de: === Neo-Geo-ROMs ===
zh: === Neo Geo ROM ===
ja: === Neo Geo ROM ===

it: aggiornamento completo: {1}
en: full update: {1}
es: actualización completa: {1}
fr: mise à jour complète : {1}
de: volle Aktualisierung: {1}
zh: 完整更新：{1}
ja: 完全な更新：{1}

it: senza errori
en: without errors
es: sin errores
fr: sans erreurs
de: ohne Fehler
zh: 没有错误
ja: エラーなし

it: con errori
en: with errors
es: con errores
fr: avec des erreurs
de: mit Fehlern
zh: 有错误
ja: エラーあり

it: 15 kHz NTSC 60 Hz - 640x240p, testo 80x30 (consigliata)
en: 15 kHz NTSC 60 Hz - 640x240p, text 80x30 (recommended)
es: 15 kHz NTSC 60 Hz - 640x240p, texto 80x30 (recomendado)
fr: 15 kHz NTSC 60 Hz - 640x240p, texte 80x30 (conseillé)
de: 15 kHz NTSC 60 Hz - 640x240p, Text 80x30 (empfohlen)
zh: 15 kHz NTSC 60 Hz - 640x240p，文字 80x30（推荐）
ja: 15 kHz NTSC 60 Hz - 640x240p、文字 80x30（推奨）

it: 15 kHz PAL 50 Hz - 640x288p (non piu offerta: rompe la grafica)
en: 15 kHz PAL 50 Hz - 640x288p (no longer offered: it breaks the picture)
es: 15 kHz PAL 50 Hz - 640x288p (ya no se ofrece: rompe la imagen)
fr: 15 kHz PAL 50 Hz - 640x288p (plus proposé : casse l'image)
de: 15 kHz PAL 50 Hz - 640x288p (nicht mehr angeboten: stört das Bild)
zh: 15 kHz PAL 50 Hz - 640x288p（不再提供：画面会出错）
ja: 15 kHz PAL 50 Hz - 640x288p（提供終了：画面が乱れます）

it: 31 kHz VGA 60 Hz - 640x480p, testo 80x30
en: 31 kHz VGA 60 Hz - 640x480p, text 80x30
es: 31 kHz VGA 60 Hz - 640x480p, texto 80x30
fr: 31 kHz VGA 60 Hz - 640x480p, texte 80x30
de: 31 kHz VGA 60 Hz - 640x480p, Text 80x30
zh: 31 kHz VGA 60 Hz - 640x480p，文字 80x30
ja: 31 kHz VGA 60 Hz - 640x480p、文字 80x30

it: 31 kHz VGA 50 Hz - 640x576p (non piu offerta: rompe la grafica)
en: 31 kHz VGA 50 Hz - 640x576p (no longer offered: it breaks the picture)
es: 31 kHz VGA 50 Hz - 640x576p (ya no se ofrece: rompe la imagen)
fr: 31 kHz VGA 50 Hz - 640x576p (plus proposé : casse l'image)
de: 31 kHz VGA 50 Hz - 640x576p (nicht mehr angeboten: stört das Bild)
zh: 31 kHz VGA 50 Hz - 640x576p（不再提供：画面会出错）
ja: 31 kHz VGA 50 Hz - 640x576p（提供終了：画面が乱れます）

it: impostazione sconosciuta
en: unknown setting
es: ajuste desconocido
fr: réglage inconnu
de: unbekannte Einstellung
zh: 未知设置
ja: 不明な設定

it: scrittura di MiSTer.ini non riuscita
en: could not write MiSTer.ini
es: no se pudo escribir MiSTer.ini
fr: échec de l'écriture de MiSTer.ini
de: MiSTer.ini konnte nicht geschrieben werden
zh: 无法写入 MiSTer.ini
ja: MiSTer.ini に書き込めませんでした

it: impostazione {1}
en: setting {1}
es: ajuste {1}
fr: réglage {1}
de: Einstellung {1}
zh: 设置 {1}
ja: 設定 {1}

it: impostazione CRT non confermata: tornato tutto com'era
en: CRT setting not confirmed: everything is back as it was
es: ajuste CRT no confirmado: todo vuelve a estar como antes
fr: réglage CRT non confirmé : tout est revenu comme avant
de: CRT-Einstellung nicht bestätigt: alles ist wieder wie vorher
zh: CRT 设置未确认：一切恢复原样
ja: CRT 設定は確認されませんでした：すべて元に戻しました

it: non confermata entro il tempo: tornato tutto com'era
en: not confirmed in time: everything is back as it was
es: no confirmado a tiempo: todo vuelve a estar como antes
fr: non confirmé à temps : tout est revenu comme avant
de: nicht rechtzeitig bestätigt: alles ist wieder wie vorher
zh: 未及时确认：一切恢复原样
ja: 時間内に確認されませんでした：すべて元に戻しました

it: Impostazioni CRT: prova
en: CRT settings: test
es: Ajustes CRT: prueba
fr: Réglages CRT : essai
de: CRT-Einstellungen: Test
zh: CRT 设置：测试
ja: CRT 設定：テスト

it: Tieni
en: Keep
es: Mantener
fr: Garder
de: Behalten
zh: 保留
ja: 保持

it: Annulla
en: Cancel
es: Cancelar
fr: Annuler
de: Abbrechen
zh: 取消
ja: キャンセル

it: Nuova impostazione:\n{1}\n\nSi vede bene? Scegli "Tieni" entro {2} secondi per salvarla.\nSe non fai nulla tutto torna come prima.
en: New setting:\n{1}\n\nDoes it look right? Choose "Keep" within {2} seconds to save it.\nIf you do nothing everything goes back as before.
es: Nuevo ajuste:\n{1}\n\n¿Se ve bien? Elige "Mantener" antes de {2} segundos para guardarlo.\nSi no haces nada todo vuelve a estar como antes.
fr: Nouveau réglage :\n{1}\n\nL'image est bonne ? Choisissez "Garder" dans les {2} secondes pour l'enregistrer.\nSi vous ne faites rien, tout redevient comme avant.
de: Neue Einstellung:\n{1}\n\nIst das Bild gut? Innerhalb von {2} Sekunden "Behalten" wählen, um sie zu speichern.\nOhne Eingabe wird alles wieder wie vorher.
zh: 新设置：\n{1}\n\n画面正常吗？请在 {2} 秒内选择"保留"来保存。\n如果不操作，一切会恢复原样。
ja: 新しい設定：\n{1}\n\n正しく表示されていますか？保存するには {2} 秒以内に「保持」を選んでください。\n何もしなければすべて元に戻ります。

it: Nuova impostazione: {1}
en: New setting: {1}
es: Nuevo ajuste: {1}
fr: Nouveau réglage : {1}
de: Neue Einstellung: {1}
zh: 新设置：{1}
ja: 新しい設定：{1}

it: Disattivata (console come su HDMI)
en: Off (console as on HDMI)
es: Desactivado (consola como en HDMI)
fr: Désactivé (console comme sur HDMI)
de: Aus (Konsole wie auf HDMI)
zh: 关闭（控制台与 HDMI 相同）
ja: オフ（コンソールは HDMI と同じ）

it: Personalizzata (valori nel blocco CRT di MiSTer.ini)
en: Custom (values in the CRT block of MiSTer.ini)
es: Personalizado (valores en el bloque CRT de MiSTer.ini)
fr: Personnalisé (valeurs dans le bloc CRT de MiSTer.ini)
de: Eigene Werte (im CRT-Block von MiSTer.ini)
zh: 自定义（MiSTer.ini 的 CRT 区块中的值）
ja: カスタム（MiSTer.ini の CRT ブロックの値）

it: Impostazioni CRT
en: CRT settings
es: Ajustes CRT
fr: Réglages CRT
de: CRT-Einstellungen
zh: CRT 设置
ja: CRT 設定

it: In MiSTer.ini e' attivo vga_scaler={1} / direct_video={2}:\nl'uscita VGA copia quella HDMI e la console CRT di MiSTer non si puo' usare.\nPer usare queste impostazioni metti vga_scaler=0 e direct_video=0.
en: MiSTer.ini has vga_scaler={1} / direct_video={2}:\nthe VGA output copies the HDMI one and the MiSTer CRT console cannot be used.\nTo use these settings put vga_scaler=0 and direct_video=0.
es: En MiSTer.ini está activo vga_scaler={1} / direct_video={2}:\nla salida VGA copia la HDMI y no se puede usar la consola CRT de MiSTer.\nPara usar estos ajustes pon vga_scaler=0 y direct_video=0.
fr: Dans MiSTer.ini il y a vga_scaler={1} / direct_video={2} :\nla sortie VGA copie la sortie HDMI et la console CRT de MiSTer est inutilisable.\nPour utiliser ces réglages mettez vga_scaler=0 et direct_video=0.
de: In MiSTer.ini steht vga_scaler={1} / direct_video={2}:\nder VGA-Ausgang kopiert HDMI und die CRT-Konsole von MiSTer geht nicht.\nFür diese Einstellungen vga_scaler=0 und direct_video=0 setzen.
zh: MiSTer.ini 中有 vga_scaler={1} / direct_video={2}：\nVGA 输出会复制 HDMI 输出，无法使用 MiSTer 的 CRT 控制台。\n要使用这些设置，请设 vga_scaler=0 和 direct_video=0。
ja: MiSTer.ini に vga_scaler={1} / direct_video={2} があります：\nVGA 出力は HDMI と同じになり、MiSTer の CRT コンソールは使えません。\nこの設定を使うには vga_scaler=0 と direct_video=0 にしてください。

it: ATTENZIONE: 31 kHz e' per monitor VGA.\nUn televisore o un monitor arcade solo 15 kHz non lo visualizza e i CRT piu' vecchi possono soffrirne.\n\nIl tuo schermo accetta 31 kHz?
en: WARNING: 31 kHz is for VGA monitors.\nA TV or an arcade monitor with 15 kHz only cannot show it, and older CRTs may be harmed.\n\nDoes your screen accept 31 kHz?
es: ATENCIÓN: 31 kHz es para monitores VGA.\nUn televisor o un monitor arcade de solo 15 kHz no lo muestra y los CRT más viejos pueden sufrir.\n\n¿Tu pantalla acepta 31 kHz?
fr: ATTENTION : 31 kHz est pour les moniteurs VGA.\nUne télévision ou un moniteur arcade 15 kHz seulement ne l'affiche pas et les vieux CRT peuvent en souffrir.\n\nVotre écran accepte-t-il 31 kHz ?
de: ACHTUNG: 31 kHz ist für VGA-Monitore.\nEin Fernseher oder Arcade-Monitor mit nur 15 kHz zeigt es nicht an, und ältere CRTs können Schaden nehmen.\n\nVerträgt dein Bildschirm 31 kHz?
zh: 警告：31 kHz 用于 VGA 显示器。\n只支持 15 kHz 的电视或街机显示器无法显示，旧的 CRT 还可能受损。\n\n你的屏幕支持 31 kHz 吗？
ja: 警告：31 kHz は VGA モニター用です。\n15 kHz 専用のテレビやアーケードモニターでは表示できず、古い CRT は故障するおそれがあります。\n\nお使いの画面は 31 kHz に対応していますか？

it: Questa scelta cambia la frequenza video del menu:\nil menu di MiSTer si riavvia con la nuova impostazione.\n\nSe lo schermo si vede bene riapri questo script entro {1} secondi e conferma con "Tieni".\nSe non lo fai, dopo {1} secondi tutto torna da solo come prima.\n\nProcedo?
en: This choice changes the video frequency of the menu:\nthe MiSTer menu restarts with the new setting.\n\nIf the picture is good, open this script again within {1} seconds and confirm with "Keep".\nIf you do not, after {1} seconds everything goes back by itself.\n\nGo on?
es: Esta opción cambia la frecuencia de video del menú:\nel menú de MiSTer se reinicia con el nuevo ajuste.\n\nSi la pantalla se ve bien vuelve a abrir este script antes de {1} segundos y confirma con "Mantener".\nSi no lo haces, a los {1} segundos todo vuelve solo a como estaba.\n\n¿Continúo?
fr: Ce choix change la fréquence vidéo du menu :\nle menu de MiSTer redémarre avec le nouveau réglage.\n\nSi l'image est bonne, rouvrez ce script dans les {1} secondes et confirmez avec "Garder".\nSinon, après {1} secondes tout redevient comme avant.\n\nContinuer ?
de: Diese Wahl ändert die Videofrequenz des Menüs:\ndas MiSTer-Menü startet mit der neuen Einstellung neu.\n\nIst das Bild gut, dieses Script innerhalb von {1} Sekunden wieder öffnen und mit "Behalten" bestätigen.\nSonst wird nach {1} Sekunden alles von selbst wie vorher.\n\nFortfahren?
zh: 这个选择会改变菜单的视频频率：\nMiSTer 菜单将用新设置重启。\n\n如果画面正常，请在 {1} 秒内再次打开此脚本，并用"保留"确认。\n如果不确认，{1} 秒后一切会自动恢复原样。\n\n继续吗？
ja: この選択でメニューの映像周波数が変わります：\nMiSTer のメニューは新しい設定で再起動します。\n\n正しく表示されたら {1} 秒以内にこのスクリプトをもう一度開き、「保持」で確認してください。\n確認しなければ {1} 秒後に自動で元に戻ります。\n\n続けますか？

it: Riavvio del menu con: {1}
en: Restarting the menu with: {1}
es: Reinicio del menú con: {1}
fr: Redémarrage du menu avec : {1}
de: Menü startet neu mit: {1}
zh: 正在用以下设置重启菜单：{1}
ja: 次の設定でメニューを再起動中：{1}

it: Riapri lo script entro {1} secondi per confermare.
en: Open the script again within {1} seconds to confirm.
es: Vuelve a abrir el script antes de {1} segundos para confirmar.
fr: Rouvrez le script dans les {1} secondes pour confirmer.
de: Das Script innerhalb von {1} Sekunden wieder öffnen, um zu bestätigen.
zh: 请在 {1} 秒内再次打开脚本来确认。
ja: 確認するには {1} 秒以内にスクリプトをもう一度開いてください。

it: Togliere le impostazioni CRT da MiSTer.ini?\nLa console tornera' come su HDMI dal prossimo avvio del menu.
en: Remove the CRT settings from MiSTer.ini?\nThe console will be as on HDMI from the next start of the menu.
es: ¿Quitar los ajustes CRT de MiSTer.ini?\nLa consola volverá a ser como en HDMI desde el próximo arranque del menú.
fr: Enlever les réglages CRT de MiSTer.ini ?\nLa console redeviendra comme sur HDMI au prochain démarrage du menu.
de: CRT-Einstellungen aus MiSTer.ini entfernen?\nDie Konsole ist ab dem nächsten Start des Menüs wieder wie auf HDMI.
zh: 从 MiSTer.ini 中删除 CRT 设置吗？\n下次启动菜单后，控制台将与 HDMI 相同。
ja: MiSTer.ini から CRT 設定を削除しますか？\n次にメニューを起動すると、コンソールは HDMI と同じになります。

it: Impostazioni CRT tolte. Valgono dal prossimo avvio del menu.
en: CRT settings removed. It takes effect the next time the menu starts.
es: Ajustes CRT quitados. Vale desde el próximo arranque del menú.
fr: Réglages CRT enlevés. Valable au prochain démarrage du menu.
de: CRT-Einstellungen entfernt. Gilt ab dem nächsten Start des Menüs.
zh: CRT 设置已删除。下次启动菜单时生效。
ja: CRT 設定を削除しました。次のメニュー起動から有効です。

it: Prova dal vivo non disponibile (MiSTer non risponde ai comandi video).\nSalvare comunque "{1}"? Vale dal prossimo avvio del menu.
en: Live test not available (MiSTer does not answer to the video commands).\nSave "{1}" anyway? It takes effect the next time the menu starts.
es: Prueba en directo no disponible (MiSTer no responde a los comandos de video).\n¿Guardar igualmente "{1}"? Vale desde el próximo arranque del menú.
fr: Essai en direct non disponible (MiSTer ne répond pas aux commandes vidéo).\nEnregistrer quand même "{1}" ? Valable au prochain démarrage du menu.
de: Live-Test nicht möglich (MiSTer antwortet nicht auf Videobefehle).\n"{1}" trotzdem speichern? Gilt ab dem nächsten Start des Menüs.
zh: 无法实时测试（MiSTer 对视频命令没有响应）。\n仍然保存 "{1}" 吗？下次启动菜单时生效。
ja: その場でのテストはできません（MiSTer が映像コマンドに応答しません）。\nそれでも "{1}" を保存しますか？次のメニュー起動から有効です。

it: Salvata: {1}\n(blocco [Menu] in fondo a MiSTer.ini: vale solo per il menu e gli script, non per i core).
en: Saved: {1}\n([Menu] block at the end of MiSTer.ini: only for the menu and the scripts, not for the cores).
es: Guardado: {1}\n(bloque [Menu] al final de MiSTer.ini: vale solo para el menú y los scripts, no para los cores).
fr: Enregistré : {1}\n(bloc [Menu] à la fin de MiSTer.ini : seulement pour le menu et les scripts, pas pour les cores).
de: Gespeichert: {1}\n(Block [Menu] am Ende von MiSTer.ini: nur für Menü und Scripts, nicht für die Cores).
zh: 已保存：{1}\n（MiSTer.ini 末尾的 [Menu] 区块：只对菜单和脚本有效，不影响核心）。
ja: 保存しました：{1}\n（MiSTer.ini の最後の [Menu] ブロック：メニューとスクリプトだけに有効、コアには影響しません）。

it: prova {1} non confermata: nulla cambiato
en: test {1} not confirmed: nothing changed
es: prueba {1} no confirmada: sin cambios
fr: essai {1} non confirmé : rien n'a changé
de: Test {1} nicht bestätigt: nichts geändert
zh: 测试 {1} 未确认：没有改变
ja: テスト {1} は確認されませんでした：変更なし

it: Nessuna modifica: tutto e' tornato come prima.
en: No change: everything is back as before.
es: Sin cambios: todo vuelve a estar como antes.
fr: Aucun changement : tout est redevenu comme avant.
de: Keine Änderung: alles ist wieder wie vorher.
zh: 没有改变：一切恢复原样。
ja: 変更なし：すべて元に戻りました。

it: Impostazioni CRT (uscita VGA)
en: CRT settings (VGA output)
es: Ajustes CRT (salida VGA)
fr: Réglages CRT (sortie VGA)
de: CRT-Einstellungen (VGA-Ausgang)
zh: CRT 设置（VGA 输出）
ja: CRT 設定（VGA 出力）

it: Testo grande e progressivo sul CRT per menu e script (HDMI: stessa risoluzione video, testo piu' grande).\nAttuale: {1}\nOgni scelta si prova per {2} secondi: senza conferma tutto torna come prima.\nLe modalita' PAL 50 Hz (288 e 576 righe) non sono offerte: sul MiSTer rompono la grafica.
en: Big, progressive text on the CRT for menu and scripts (HDMI: same video resolution, bigger text).\nNow: {1}\nEvery choice is tested for {2} seconds: if you do not confirm, everything goes back.\nThe PAL 50 Hz modes (288 and 576 lines) are not offered: they break the picture on the MiSTer.
es: Texto grande y progresivo en el CRT para menú y scripts (HDMI: misma resolución, texto más grande).\nActual: {1}\nCada opción se prueba {2} segundos: sin confirmar todo vuelve a estar como antes.\nLos modos PAL 50 Hz (288 y 576 líneas) no se ofrecen: rompen la imagen en la MiSTer.
fr: Texte grand et progressif sur le CRT pour le menu et les scripts (HDMI : même résolution, texte plus grand).\nActuel : {1}\nChaque choix est essayé {2} secondes : sans confirmation tout redevient comme avant.\nLes modes PAL 50 Hz (288 et 576 lignes) ne sont pas proposés : ils cassent l'image sur la MiSTer.
de: Großer, progressiver Text auf dem CRT für Menü und Scripts (HDMI: gleiche Auflösung, größerer Text).\nJetzt: {1}\nJede Wahl wird {2} Sekunden getestet: ohne Bestätigung wird alles wie vorher.\nPAL 50 Hz (288 und 576 Zeilen) wird nicht angeboten: es stört das Bild auf der MiSTer.
zh: 在 CRT 上为菜单和脚本使用逐行扫描的大号文字（HDMI：分辨率相同，文字更大）。\n当前：{1}\n每个选择测试 {2} 秒：如果不确认，一切恢复原样。\n不提供 PAL 50 Hz 模式（288 和 576 行）：它们会使 MiSTer 的画面出错。
ja: CRT のメニューとスクリプトを大きなプログレッシブ表示にします（HDMI：解像度は同じで文字が大きくなります）。\n現在：{1}\n各設定を {2} 秒間テストします：確認しなければすべて元に戻ります。\nPAL 50 Hz（288 と 576 ライン）は MiSTer で画面が乱れるため選べません。

it: Disattiva (come prima, console come su HDMI)
en: Turn off (as before, console as on HDMI)
es: Desactivar (como antes, consola como en HDMI)
fr: Désactiver (comme avant, console comme sur HDMI)
de: Ausschalten (wie vorher, Konsole wie auf HDMI)
zh: 关闭（和以前一样，控制台与 HDMI 相同）
ja: オフ（以前と同じ、コンソールは HDMI と同じ）

it: Indietro
en: Back
es: Volver
fr: Retour
de: Zurück
zh: 返回
ja: 戻る

it: Si
en: Yes
es: Sí
fr: Oui
de: Ja
zh: 是
ja: はい

it: No
en: No
es: No
fr: Non
de: Nein
zh: 否
ja: いいえ

it: Esci
en: Exit
es: Salir
fr: Quitter
de: Ende
zh: 退出
ja: 終了

it: Errore nel salvataggio di {1}
en: Error saving {1}
es: Error al guardar {1}
fr: Erreur en enregistrant {1}
de: Fehler beim Speichern von {1}
zh: 保存 {1} 出错
ja: {1} の保存中にエラーが発生しました

it: Gestione risorse non disponibile: serve python3 (c'e' sempre sulla MiSTer).
en: File manager not available: python3 is needed (it is always there on the MiSTer).
es: Gestor de archivos no disponible: hace falta python3 (siempre está en la MiSTer).
fr: Gestionnaire de fichiers non disponible : il faut python3 (toujours présent sur la MiSTer).
de: Dateimanager nicht verfügbar: python3 fehlt (auf der MiSTer immer vorhanden).
zh: 文件管理器不可用：需要 python3（MiSTer 上总是有的）。
ja: ファイル管理は使えません：python3 が必要です（MiSTer には必ずあります）。

it: Gestione risorse: errore interno (dettagli nel registro tecnico).
en: File manager: internal error (details in the technical log).
es: Gestor de archivos: error interno (detalles en el registro técnico).
fr: Gestionnaire de fichiers : erreur interne (détails dans le journal technique).
de: Dateimanager: interner Fehler (Details im technischen Protokoll).
zh: 文件管理器：内部错误（详情见技术日志）。
ja: ファイル管理：内部エラー（詳細は技術ログにあります）。

it: File non trovato: {1}
en: File not found: {1}
es: Archivo no encontrado: {1}
fr: Fichier introuvable : {1}
de: Datei nicht gefunden: {1}
zh: 找不到文件：{1}
ja: ファイルがありません：{1}

it: Editor non disponibile: serve python3.
en: Editor not available: python3 is needed.
es: Editor no disponible: hace falta python3.
fr: Éditeur non disponible : il faut python3.
de: Editor nicht verfügbar: python3 fehlt.
zh: 编辑器不可用：需要 python3。
ja: エディタは使えません：python3 が必要です。

it: Avvio...
en: Starting...
es: Inicio...
fr: Démarrage...
de: Start...
zh: 正在启动...
ja: 開始中...

it: SI
en: YES
es: SÍ
fr: OUI
de: JA
zh: 是
ja: はい

it: NO
en: NO
es: NO
fr: NON
de: NEIN
zh: 否
ja: いいえ

it:  [ignorato da MiSTer]
en:  [ignored by MiSTer]
es:  [ignorado por MiSTer]
fr:  [ignoré par MiSTer]
de:  [von MiSTer ignoriert]
zh:  [MiSTer 会忽略]
ja:  [MiSTer は無視]

it: {1} [games/mame: {2} file]
en: {1} [games/mame: {2} files]
es: {1} [games/mame: {2} archivos]
fr: {1} [games/mame : {2} fichiers]
de: {1} [games/mame: {2} Dateien]
zh: {1} [games/mame：{2} 个文件]
ja: {1} [games/mame：ファイル {2} 個]

it: {1} {2}libero {3}{4}
en: {1} {2}free {3}{4}
es: {1} {2}libre {3}{4}
fr: {1} {2}libre {3}{4}
de: {1} {2}frei {3}{4}
zh: {1} {2}剩余 {3}{4}
ja: {1} {2}空き {3}{4}

it: {1} (predefinita)
en: {1} (default)
es: {1} (predeterminada)
fr: {1} (par défaut)
de: {1} (Standard)
zh: {1}（默认）
ja: {1}（標準）

it: Nessuna periferica USB montata in {1}/usbN.\nE' disponibile solo la micro SD.
en: No USB device mounted in {1}/usbN.\nOnly the micro SD is available.
es: Ningún dispositivo USB montado en {1}/usbN.\nSolo está disponible la micro SD.
fr: Aucun périphérique USB monté dans {1}/usbN.\nSeule la micro SD est disponible.
de: Kein USB-Gerät in {1}/usbN eingebunden.\nNur die micro SD ist verfügbar.
zh: {1}/usbN 中没有挂载 USB 设备。\n只有 micro SD 可用。
ja: {1}/usbN にマウントされた USB 機器がありません。\n使えるのは micro SD だけです。

it: Destinazione ROM MAME
en: MAME ROM destination
es: Destino de las ROM MAME
fr: Destination des ROM MAME
de: Ziel der MAME-ROMs
zh: MAME ROM 的目标位置
ja: MAME ROM の保存先

it: Attuale: {1}\nLe ROM andranno in <periferica>/games/mame
en: Now: {1}\nThe ROMs go to <device>/games/mame
es: Actual: {1}\nLas ROM irán a <dispositivo>/games/mame
fr: Actuelle : {1}\nLes ROM iront dans <périphérique>/games/mame
de: Jetzt: {1}\nDie ROMs kommen nach <Gerät>/games/mame
zh: 当前：{1}\nROM 将保存到 <设备>/games/mame
ja: 現在：{1}\nROM は <機器>/games/mame に保存されます

it: MiSTer legge le ROM solo da usb0..usb{1}.\n{2} non puo' essere usato.
en: MiSTer reads the ROMs only from usb0..usb{1}.\n{2} cannot be used.
es: MiSTer lee las ROM solo de usb0..usb{1}.\n{2} no se puede usar.
fr: MiSTer lit les ROM seulement depuis usb0..usb{1}.\n{2} ne peut pas être utilisé.
de: MiSTer liest ROMs nur von usb0..usb{1}.\n{2} kann nicht benutzt werden.
zh: MiSTer 只从 usb0..usb{1} 读取 ROM。\n{2} 不能使用。
ja: MiSTer は usb0..usb{1} からだけ ROM を読み込みます。\n{2} は使えません。

it: Destinazione non utilizzabile:\n{1}
en: Destination cannot be used:\n{1}
es: Destino no utilizable:\n{1}
fr: Destination inutilisable :\n{1}
de: Ziel nicht benutzbar:\n{1}
zh: 目标位置不能使用：\n{1}
ja: この保存先は使えません：\n{1}

it: Salvato: {1}\n\nMiSTer pero' usa {2} ({3} file), che ha priorita', e ignorera' {1}.\nVuoi spostare ora tutto il contenuto di {2} in {1}?
en: Saved: {1}\n\nBut MiSTer uses {2} ({3} files), which has priority, and will ignore {1}.\nDo you want to move everything from {2} to {1} now?
es: Guardado: {1}\n\nPero MiSTer usa {2} ({3} archivos), que tiene prioridad, e ignorará {1}.\n¿Quieres mover ahora todo el contenido de {2} a {1}?
fr: Enregistré : {1}\n\nMais MiSTer utilise {2} ({3} fichiers), prioritaire, et ignorera {1}.\nVoulez-vous déplacer maintenant tout le contenu de {2} vers {1} ?
de: Gespeichert: {1}\n\nMiSTer benutzt aber {2} ({3} Dateien), das Vorrang hat, und ignoriert {1}.\nJetzt den ganzen Inhalt von {2} nach {1} verschieben?
zh: 已保存：{1}\n\n但 MiSTer 使用优先的 {2}（{3} 个文件），会忽略 {1}。\n现在把 {2} 的所有内容移到 {1} 吗？
ja: 保存しました：{1}\n\nただし MiSTer は優先される {2}（ファイル {3} 個）を使い、{1} を無視します。\n今 {2} の内容をすべて {1} に移動しますか？

it: In {1} ci sono {2} file che MiSTer NON usa (usa {3}).\nVuoi spostarli in {4}?
en: {1} holds {2} files that MiSTer does NOT use (it uses {3}).\nDo you want to move them to {4}?
es: En {1} hay {2} archivos que MiSTer NO usa (usa {3}).\n¿Quieres moverlos a {4}?
fr: Dans {1} il y a {2} fichiers que MiSTer n'utilise PAS (il utilise {3}).\nVoulez-vous les déplacer vers {4} ?
de: In {1} liegen {2} Dateien, die MiSTer NICHT benutzt (es benutzt {3}).\nNach {4} verschieben?
zh: {1} 中有 {2} 个文件 MiSTer 不会使用（它使用 {3}）。\n把它们移到 {4} 吗？
ja: {1} に MiSTer が使わないファイルが {2} 個あります（使うのは {3}）。\n{4} に移動しますか？

it: Destinazione salvata: {1}\nMiSTer usera' questa cartella.
en: Destination saved: {1}\nMiSTer will use this folder.
es: Destino guardado: {1}\nMiSTer usará esta carpeta.
fr: Destination enregistrée : {1}\nMiSTer utilisera ce dossier.
de: Ziel gespeichert: {1}\nMiSTer benutzt diesen Ordner.
zh: 目标位置已保存：{1}\nMiSTer 将使用这个文件夹。
ja: 保存先を保存しました：{1}\nMiSTer はこのフォルダを使います。

it: Migrazione in corso
en: Moving the files
es: Migración en curso
fr: Migration en cours
de: Dateien werden verschoben
zh: 正在移动文件
ja: ファイルを移動中

it: Duplicati scartati rimasti in {1} ({2})
en: Discarded duplicates left in {1} ({2})
es: Duplicados descartados que quedan en {1} ({2})
fr: Doublons écartés restés dans {1} ({2})
de: Verworfene Duplikate noch in {1} ({2})
zh: {1} 中剩下的已舍弃重复文件 ({2})
ja: {1} に残っている除外した重複 ({2})

it: Ci sono {1} duplicati scartati in {2} ({3}):\ncopie peggiori (zip rovinato, MD5 o CRC diversi da quelli attesi, oppure piu' piccole) di ROM gia' presenti in {4}.\n\nEliminarli?\n  Si = vengono eliminati\n  No = restano in {3}
en: There are {1} discarded duplicates in {2} ({3}):\nworse copies (damaged zip, MD5 or CRC not as expected, or smaller) of ROMs already present in {4}.\n\nDelete them?\n  Yes = they are deleted\n  No = they stay in {3}
es: Hay {1} duplicados descartados en {2} ({3}):\ncopias peores (zip roto, MD5 o CRC distintos de los esperados, o menores) de ROM ya presentes en {4}.\n\n¿Borrarlos?\n  Sí = se borran\n  No = se quedan en {3}
fr: Il y a {1} doublons écartés dans {2} ({3}) :\ncopies moins bonnes (zip abîmé, MD5 ou CRC inattendus, ou plus petites) de ROM déjà présentes dans {4}.\n\nLes effacer ?\n  Oui = ils sont effacés\n  Non = ils restent dans {3}
de: In {2} ({3}) liegen {1} verworfene Duplikate:\nschlechtere Kopien (zip kaputt, MD5 oder CRC nicht wie erwartet, oder kleiner) von ROMs, die in {4} schon vorhanden sind.\n\nLöschen?\n  Ja = sie werden gelöscht\n  Nein = sie bleiben in {3}
zh: {2} 中有 {1} 个已舍弃的重复文件 ({3})：\n它们是 {4} 中已有 ROM 的较差副本（zip 损坏、MD5 或 CRC 与预期不符，或更小）。\n\n删除它们吗？\n  是 = 删除\n  否 = 保留在 {3} 中
ja: {2} に除外した重複が {1} 個あります ({3})：\n{4} にある ROM の質の悪いコピーです（壊れた zip、MD5 や CRC の不一致、または小さいサイズ）。\n\n削除しますか？\n  はい = 削除します\n  いいえ = {3} に残します

it: Duplicati scartati eliminati: {1}
en: Discarded duplicates deleted: {1}
es: Duplicados descartados borrados: {1}
fr: Doublons écartés effacés : {1}
de: Verworfene Duplikate gelöscht: {1}
zh: 已删除舍弃的重复文件：{1}
ja: 除外した重複を削除しました：{1}

it: Duplicati scartati mantenuti in {1}.
en: Discarded duplicates kept in {1}.
es: Duplicados descartados conservados en {1}.
fr: Doublons écartés gardés dans {1}.
de: Verworfene Duplikate bleiben in {1}.
zh: 舍弃的重复文件保留在 {1} 中。
ja: 除外した重複を {1} に残しました。

it: {1} contiene ancora file (conflitti o errori) e MiSTer continuerebbe a usarla.\nRinominarla in {2} (nulla viene cancellato)?
en: {1} still contains files (conflicts or errors) and MiSTer would go on using it.\nRename it to {2} (nothing is deleted)?
es: {1} todavía contiene archivos (conflictos o errores) y MiSTer seguiría usándola.\n¿Renombrarla a {2} (no se borra nada)?
fr: {1} contient encore des fichiers (conflits ou erreurs) et MiSTer continuerait à l'utiliser.\nLe renommer en {2} (rien n'est effacé) ?
de: {1} enthält noch Dateien (Konflikte oder Fehler) und MiSTer würde ihn weiter benutzen.\nIn {2} umbenennen (nichts wird gelöscht)?
zh: {1} 中还有文件（冲突或错误），MiSTer 会继续使用它。\n把它改名为 {2} 吗（不会删除任何文件）？
ja: {1} にはまだファイルがあり（競合またはエラー）、MiSTer はそれを使い続けます。\n{2} に名前を変えますか（何も削除しません）？

it: Rinominata in {1}
en: Renamed to {1}
es: Renombrada a {1}
fr: Renommé en {1}
de: Umbenannt in {1}
zh: 已改名为 {1}
ja: {1} に名前を変えました

it: Cartella usata ora da MiSTer: {1}
en: Folder now used by MiSTer: {1}
es: Carpeta que usa ahora MiSTer: {1}
fr: Dossier utilisé maintenant par MiSTer : {1}
de: Jetzt von MiSTer benutzter Ordner: {1}
zh: MiSTer 现在使用的文件夹：{1}
ja: MiSTer が今使っているフォルダ：{1}

it: Esito migrazione
en: Result of the move
es: Resultado de la migración
fr: Résultat de la migration
de: Ergebnis des Verschiebens
zh: 移动结果
ja: 移動の結果

it: Ricerca delle cartelle mame in corso...
en: Looking for the mame folders...
es: Buscando las carpetas mame...
fr: Recherche des dossiers mame...
de: Suche nach den mame-Ordnern...
zh: 正在查找 mame 文件夹...
ja: mame フォルダを検索中...

it: {1} file, {2}
en: {1} files, {2}
es: {1} archivos, {2}
fr: {1} fichiers, {2}
de: {1} Dateien, {2}
zh: {1} 个文件，{2}
ja: ファイル {1} 個、{2}

it: Nessuna cartella mame trovata.
en: No mame folder found.
es: Ninguna carpeta mame encontrada.
fr: Aucun dossier mame trouvé.
de: Kein mame-Ordner gefunden.
zh: 找不到 mame 文件夹。
ja: mame フォルダがありません。

it: Migrazione: sorgente
en: Move: source
es: Migración: origen
fr: Migration : source
de: Verschieben: Quelle
zh: 移动：来源
ja: 移動：移動元

it: Cartella da spostare (Attiva per MiSTer: {1})
en: Folder to move (active for MiSTer: {1})
es: Carpeta que mover (activa para MiSTer: {1})
fr: Dossier à déplacer (actif pour MiSTer : {1})
de: Zu verschiebender Ordner (für MiSTer aktiv: {1})
zh: 要移动的文件夹（MiSTer 正在使用：{1}）
ja: 移動するフォルダ（MiSTer が使用中：{1}）

it: Nessuna destinazione disponibile.
en: No destination available.
es: Ningún destino disponible.
fr: Aucune destination disponible.
de: Kein Ziel verfügbar.
zh: 没有可用的目标位置。
ja: 使える保存先がありません。

it: Migrazione: destinazione
en: Move: destination
es: Migración: destino
fr: Migration : destination
de: Verschieben: Ziel
zh: 移动：目标位置
ja: 移動：移動先

it: Sposta {1} in <periferica>/games/mame
en: Move {1} to <device>/games/mame
es: Mover {1} a <dispositivo>/games/mame
fr: Déplacer {1} vers <périphérique>/games/mame
de: {1} nach <Gerät>/games/mame verschieben
zh: 把 {1} 移到 <设备>/games/mame
ja: {1} を <機器>/games/mame に移動

it: Spostare tutto il contenuto di\n  {1}\nin\n  {2} ?\n\nOgni file viene copiato, riletto e confrontato (MD5) prima di eliminare l'originale.
en: Move everything from\n  {1}\nto\n  {2} ?\n\nEvery file is copied, read back and compared (MD5) before the original is deleted.
es: ¿Mover todo el contenido de\n  {1}\na\n  {2} ?\n\nCada archivo se copia, se relee y se compara (MD5) antes de borrar el original.
fr: Déplacer tout le contenu de\n  {1}\nvers\n  {2} ?\n\nChaque fichier est copié, relu et comparé (MD5) avant d'effacer l'original.
de: Den ganzen Inhalt von\n  {1}\nnach\n  {2} verschieben?\n\nJede Datei wird kopiert, neu gelesen und verglichen (MD5), erst dann wird das Original gelöscht.
zh: 把所有内容从\n  {1}\n移到\n  {2} 吗？\n\n删除原文件之前，每个文件都会复制、读回并比较 (MD5)。
ja: 次の内容をすべて移動しますか：\n  {1}\n移動先：\n  {2} ？\n\n元のファイルを削除する前に、すべてコピーし、読み直して比較 (MD5) します。

it: Impostare {1} come destinazione predefinita delle ROM MAME?
en: Set {1} as the default destination of the MAME ROMs?
es: ¿Poner {1} como destino predeterminado de las ROM MAME?
fr: Définir {1} comme destination par défaut des ROM MAME ?
de: {1} als Standardziel der MAME-ROMs setzen?
zh: 把 {1} 设为 MAME ROM 的默认目标位置吗？
ja: {1} を MAME ROM の標準の保存先にしますか？

it: Errore nel salvataggio.
en: Error while saving.
es: Error al guardar.
fr: Erreur d'enregistrement.
de: Fehler beim Speichern.
zh: 保存时出错。
ja: 保存中にエラーが発生しました。

it: Non ci sono ROM in cartelle che MiSTer non usa.\nCartella usata da MiSTer: {1}
en: There are no ROMs in folders MiSTer does not use.\nFolder used by MiSTer: {1}
es: No hay ROM en carpetas que MiSTer no usa.\nCarpeta que usa MiSTer: {1}
fr: Il n'y a pas de ROM dans des dossiers non utilisés par MiSTer.\nDossier utilisé par MiSTer : {1}
de: Es gibt keine ROMs in Ordnern, die MiSTer nicht benutzt.\nVon MiSTer benutzter Ordner: {1}
zh: MiSTer 不使用的文件夹中没有 ROM。\nMiSTer 使用的文件夹：{1}
ja: MiSTer が使わないフォルダに ROM はありません。\nMiSTer が使うフォルダ：{1}

it: ROM non usate da MiSTer
en: ROMs not used by MiSTer
es: ROM no usadas por MiSTer
fr: ROM non utilisées par MiSTer
de: Von MiSTer nicht benutzte ROMs
zh: MiSTer 不使用的 ROM
ja: MiSTer が使わない ROM

it: MiSTer legge le ROM solo da: {1}\nQueste cartelle vengono ignorate:
en: MiSTer reads the ROMs only from: {1}\nThese folders are ignored:
es: MiSTer lee las ROM solo de: {1}\nEstas carpetas se ignoran:
fr: MiSTer lit les ROM seulement depuis : {1}\nCes dossiers sont ignorés :
de: MiSTer liest ROMs nur aus: {1}\nDiese Ordner werden ignoriert:
zh: MiSTer 只从这里读取 ROM：{1}\n这些文件夹会被忽略：
ja: MiSTer が ROM を読み込む場所：{1}\n次のフォルダは無視されます：

it: ROM non usate: {1}
en: ROMs not used: {1}
es: ROM no usadas: {1}
fr: ROM non utilisées : {1}
de: Unbenutzte ROMs: {1}
zh: 未使用的 ROM：{1}
ja: 使われない ROM：{1}

it: {1} file in {2}.\nCartella usata da MiSTer: {3}
en: {1} files in {2}.\nFolder used by MiSTer: {3}
es: {1} archivos en {2}.\nCarpeta que usa MiSTer: {3}
fr: {1} fichiers dans {2}.\nDossier utilisé par MiSTer : {3}
de: {1} Dateien in {2}.\nVon MiSTer benutzter Ordner: {3}
zh: {2} 中有 {1} 个文件。\nMiSTer 使用的文件夹：{3}
ja: {2} にファイルが {1} 個あります。\nMiSTer が使うフォルダ：{3}

it: Spostale nella cartella usata da MiSTer (consigliato)
en: Move them to the folder MiSTer uses (recommended)
es: Moverlas a la carpeta que usa MiSTer (recomendado)
fr: Les déplacer dans le dossier utilisé par MiSTer (conseillé)
de: In den von MiSTer benutzten Ordner verschieben (empfohlen)
zh: 移到 MiSTer 使用的文件夹（推荐）
ja: MiSTer が使うフォルダへ移動（推奨）

it: Elimina solo quelle gia' presenti (identiche) in {1}
en: Delete only those already present (identical) in {1}
es: Borrar solo las ya presentes (idénticas) en {1}
fr: Effacer seulement celles déjà présentes (identiques) dans {1}
de: Nur die löschen, die in {1} schon vorhanden (identisch) sind
zh: 只删除 {1} 中已有（相同）的文件
ja: {1} にすでにある同一のものだけ削除

it: Elimina TUTTO il contenuto di {1}
en: Delete EVERYTHING in {1}
es: Borrar TODO el contenido de {1}
fr: Effacer TOUT le contenu de {1}
de: ALLES in {1} löschen
zh: 删除 {1} 中的所有内容
ja: {1} の内容をすべて削除

it: Spostare {1} file da\n  {2}\na\n  {3} ?\nQuelle gia' presenti e identiche vengono solo eliminate da {2}.
en: Move {1} files from\n  {2}\nto\n  {3} ?\nThose already present and identical are only deleted from {2}.
es: ¿Mover {1} archivos de\n  {2}\na\n  {3} ?\nLos ya presentes e idénticos solo se borran de {2}.
fr: Déplacer {1} fichiers de\n  {2}\nvers\n  {3} ?\nCeux déjà présents et identiques sont seulement effacés de {2}.
de: {1} Dateien von\n  {2}\nnach\n  {3} verschieben?\nSchon vorhandene, identische werden nur aus {2} gelöscht.
zh: 把 {1} 个文件从\n  {2}\n移到\n  {3} 吗？\n已存在且相同的文件只会从 {2} 中删除。
ja: {1} 個のファイルを移動しますか：\n  {2}\n移動先：\n  {3} ？\nすでにある同一のファイルは {2} から削除するだけです。

it: Eliminare da {1} le ROM che esistono gia' identiche (MD5) in {2}?\nLe altre vengono tenute.
en: Delete from {1} the ROMs that already exist, identical (MD5), in {2}?\nThe others are kept.
es: ¿Borrar de {1} las ROM que ya existen idénticas (MD5) en {2}?\nLas demás se conservan.
fr: Effacer de {1} les ROM qui existent déjà identiques (MD5) dans {2} ?\nLes autres sont gardées.
de: In {1} die ROMs löschen, die identisch (MD5) schon in {2} liegen?\nDie anderen bleiben.
zh: 从 {1} 中删除 {2} 里已有的相同 ROM (MD5) 吗？\n其他文件会保留。
ja: {2} にある同一 (MD5) の ROM を {1} から削除しますか？\nその他は残します。

it: Eliminazione ROM non usate
en: Deleting unused ROMs
es: Borrado de ROM no usadas
fr: Suppression des ROM non utilisées
de: Unbenutzte ROMs werden gelöscht
zh: 正在删除未使用的 ROM
ja: 使われない ROM を削除中

it: Esito
en: Result
es: Resultado
fr: Résultat
de: Ergebnis
zh: 结果
ja: 結果

it: ATTENZIONE
en: WARNING
es: ATENCIÓN
fr: ATTENTION
de: ACHTUNG
zh: 警告
ja: 警告

it: Eliminare DEFINITIVAMENTE tutti i {1} file ({2}) di\n  {3} ?\n\nLe ROM che non sono anche in {4} andranno perse e dovrai riscaricarle.
en: Delete PERMANENTLY all the {1} files ({2}) of\n  {3} ?\n\nThe ROMs that are not also in {4} will be lost and you will have to download them again.
es: ¿Borrar DEFINITIVAMENTE los {1} archivos ({2}) de\n  {3} ?\n\nLas ROM que no estén también en {4} se perderán y tendrás que descargarlas de nuevo.
fr: Effacer DÉFINITIVEMENT les {1} fichiers ({2}) de\n  {3} ?\n\nLes ROM qui ne sont pas aussi dans {4} seront perdues et il faudra les retélécharger.
de: Alle {1} Dateien ({2}) ENDGÜLTIG löschen in\n  {3} ?\n\nROMs, die nicht auch in {4} liegen, gehen verloren und müssen neu geladen werden.
zh: 永久删除以下位置的全部 {1} 个文件 ({2}) 吗：\n  {3} ？\n\n{4} 中没有的 ROM 将会丢失，需要重新下载。
ja: 次の場所の {1} 個のファイル ({2}) を完全に削除しますか：\n  {3} ？\n\n{4} にない ROM は失われ、もう一度ダウンロードが必要になります。

it: linee
en: lines
es: líneas
fr: lignes
de: Linien
zh: 线条
ja: 線

it: semplici + - |
en: simple + - |
es: simples + - |
fr: simples + - |
de: einfach + - |
zh: 简单 + - |
ja: 単純 + - |

it: automatico
en: automatic
es: automático
fr: automatique
de: automatisch
zh: 自动
ja: 自動

it: Impostazioni
en: Settings
es: Ajustes
fr: Réglages
de: Einstellungen
zh: 设置
ja: 設定

it: Le modifiche vengono salvate subito in\n{1}
en: Changes are saved at once in\n{1}
es: Los cambios se guardan enseguida en\n{1}
fr: Les changements sont enregistrés aussitôt dans\n{1}
de: Änderungen werden sofort gespeichert in\n{1}
zh: 更改会立即保存到\n{1}
ja: 変更はすぐに保存されます：\n{1}

it: Verifica dimensione + MD5 (archive.org): {1}
en: Check size + MD5 (archive.org): {1}
es: Comprobar dimensión + MD5 (archive.org): {1}
fr: Vérifier taille + MD5 (archive.org) : {1}
de: Größe + MD5 prüfen (archive.org): {1}
zh: 检查大小 + MD5 (archive.org)：{1}
ja: サイズ + MD5 を確認 (archive.org)：{1}

it: Test integrita' archivio zip: {1}
en: Test the zip archives: {1}
es: Probar los archivos zip: {1}
fr: Tester les archives zip : {1}
de: zip-Archive testen: {1}
zh: 测试 zip 压缩包：{1}
ja: zip ファイルをテスト：{1}

it: Rilettura dal dispositivo dopo la scrittura: {1}
en: Read back from the device after writing: {1}
es: Releer del dispositivo después de escribir: {1}
fr: Relire depuis le périphérique après l'écriture : {1}
de: Nach dem Schreiben vom Gerät neu lesen: {1}
zh: 写入后从设备读回：{1}
ja: 書き込み後に機器から読み直す：{1}

it: Tentativi per ogni ROM: {1}
en: Attempts for each ROM: {1}
es: Intentos por cada ROM: {1}
fr: Essais pour chaque ROM : {1}
de: Versuche pro ROM: {1}
zh: 每个 ROM 的尝试次数：{1}
ja: ROM ごとの試行回数：{1}

it: Usa la destinazione anche in update_all_insertcoin: {1}
en: Use the destination in update_all_insertcoin too: {1}
es: Usar el destino también en update_all_insertcoin: {1}
fr: Utiliser la destination aussi dans update_all_insertcoin : {1}
de: Ziel auch in update_all_insertcoin benutzen: {1}
zh: 在 update_all_insertcoin 中也使用目标位置：{1}
ja: update_all_insertcoin でも保存先を使う：{1}

it: Elimina duplicati dopo il download: {1}
en: Delete duplicates after the download: {1}
es: Borrar duplicados después de la descarga: {1}
fr: Effacer les doublons après le téléchargement : {1}
de: Duplikate nach dem Download löschen: {1}
zh: 下载后删除重复文件：{1}
ja: ダウンロード後に重複を削除：{1}

it: Finestre: {1}
en: Windows: {1}
es: Ventanas: {1}
fr: Fenêtres : {1}
de: Fenster: {1}
zh: 窗口：{1}
ja: ウィンドウ：{1}

it: classiche (solo tastiera)
en: classic (keyboard only)
es: clásicas (solo teclado)
fr: classiques (clavier seulement)
de: klassisch (nur Tastatur)
zh: 经典（仅键盘）
ja: 従来型（キーボードのみ）

it: nuove con mouse
en: new with mouse
es: nuevas con ratón
fr: nouvelles avec souris
de: neu mit Maus
zh: 新式，支持鼠标
ja: 新型（マウス対応）

it: Velocita' del mouse: {1} (1 lento - 5 veloce)
en: Mouse speed: {1} (1 slow - 5 fast)
es: Velocidad del ratón: {1} (1 lento - 5 rápido)
fr: Vitesse de la souris : {1} (1 lente - 5 rapide)
de: Maus-Geschwindigkeit: {1} (1 langsam - 5 schnell)
zh: 鼠标速度：{1}（1 慢 - 5 快）
ja: マウスの速度：{1}（1 遅い - 5 速い）

it: Bordi delle finestre: {1}
en: Window borders: {1}
es: Bordes de las ventanas: {1}
fr: Bords des fenêtres : {1}
de: Fensterrahmen: {1}
zh: 窗口边框：{1}
ja: ウィンドウの枠：{1}

it: Storico, errori e registro
en: History, errors and log
es: Historial, errores y registro
fr: Historique, erreurs et journal
de: Verlauf, Fehler und Protokoll
zh: 历史、错误和日志
ja: 履歴、エラー、ログ

it: Storico: {1}\nDatabase ROM: {2}
en: History: {1}\nROM database: {2}
es: Historial: {1}\nBase de datos de ROM: {2}
fr: Historique : {1}\nBase de données ROM : {2}
de: Verlauf: {1}\nROM-Datenbank: {2}
zh: 历史记录：{1}\nROM 数据库：{2}
ja: 履歴：{1}\nROM データベース：{2}

it: Storico operazioni (riepiloghi, dal piu' recente)
en: History of the operations (summaries, newest first)
es: Historial de operaciones (resúmenes, lo más reciente primero)
fr: Historique des opérations (résumés, du plus récent)
de: Verlauf der Vorgänge (Übersicht, neueste zuerst)
zh: 操作历史（摘要，最新的在前）
ja: 操作の履歴（要約、新しい順）

it: Errori registrati (dal piu' recente)
en: Recorded errors (newest first)
es: Errores registrados (lo más reciente primero)
fr: Erreurs enregistrées (de la plus récente)
de: Gespeicherte Fehler (neueste zuerst)
zh: 已记录的错误（最新的在前）
ja: 記録されたエラー（新しい順）

it: Stato database ROM (verificate, non valide, mai verificate)
en: ROM database status (checked, not valid, never checked)
es: Estado de la base de ROM (comprobadas, no válidas, nunca vistas)
fr: État de la base ROM (vérifiées, non valides, jamais vérifiées)
de: Stand der ROM-Datenbank (geprüft, ungültig, nie geprüft)
zh: ROM 数据库状态（已检查、无效、从未检查）
ja: ROM データベースの状態（確認済み、無効、未確認）

it: Registro tecnico (ultime 300 righe)
en: Technical log (last 300 lines)
es: Registro técnico (últimas 300 líneas)
fr: Journal technique (300 dernières lignes)
de: Technisches Protokoll (letzte 300 Zeilen)
zh: 技术日志（最后 300 行）
ja: 技術ログ（最後の 300 行）

it: Storico operazioni
en: History of the operations
es: Historial de operaciones
fr: Historique des opérations
de: Verlauf der Vorgänge
zh: 操作历史
ja: 操作の履歴

it: Nessun errore registrato.
en: No errors recorded.
es: Ningún error registrado.
fr: Aucune erreur enregistrée.
de: Keine Fehler gespeichert.
zh: 没有记录到错误。
ja: 記録されたエラーはありません。

it: Errori registrati
en: Recorded errors
es: Errores registrados
fr: Erreurs enregistrées
de: Gespeicherte Fehler
zh: 已记录的错误
ja: 記録されたエラー

it: Lettura database...
en: Reading the database...
es: Leyendo la base de datos...
fr: Lecture de la base...
de: Datenbank wird gelesen...
zh: 正在读取数据库...
ja: データベースを読み込み中...

it: Stato database ROM
en: ROM database status
es: Estado de la base de datos de ROM
fr: État de la base de données ROM
de: Stand der ROM-Datenbank
zh: ROM 数据库状态
ja: ROM データベースの状態

it: Registro tecnico
en: Technical log
es: Registro técnico
fr: Journal technique
de: Technisches Protokoll
zh: 技术日志
ja: 技術ログ

it: Registro vuoto.
en: The log is empty.
es: El registro está vacío.
fr: Le journal est vide.
de: Das Protokoll ist leer.
zh: 日志为空。
ja: ログは空です。

it: {1}\n(SPAZIO = attiva/disattiva, INVIO = salva)
en: {1}\n(SPACE = on/off, ENTER = save)
es: {1}\n(ESPACIO = activar/desactivar, INTRO = guardar)
fr: {1}\n(ESPACE = activer/désactiver, ENTRÉE = enregistrer)
de: {1}\n(LEERTASTE = an/aus, ENTER = speichern)
zh: {1}\n（空格 = 开/关，回车 = 保存）
ja: {1}\n（スペース = オン/オフ、Enter = 保存）

it: Single e Dual
en: Single and Dual
es: Single y Dual
fr: Single et Dual
de: Single und Dual
zh: Single 和 Dual
ja: Single と Dual

it: Cosa verra' fatto:
en: What will be done:
es: Qué se va a hacer:
fr: Ce qui sera fait :
de: Das wird gemacht:
zh: 将要执行：
ja: 実行する内容：

it:  - Core: {1}
en:  - Cores: {1}
es:  - Cores: {1}
fr:  - Cores : {1}
de:  - Cores: {1}
zh:  - 核心：{1}
ja:  - コア：{1}

it: ROM MAME in: {1}
en: MAME ROMs in: {1}
es: ROM MAME en: {1}
fr: ROM MAME dans : {1}
de: MAME-ROMs in: {1}
zh: MAME ROM 位置：{1}
ja: MAME ROM の場所：{1}

it: Neo Geo in: {1}
en: Neo Geo in: {1}
es: Neo Geo en: {1}
fr: Neo Geo dans : {1}
de: Neo Geo in: {1}
zh: Neo Geo 位置：{1}
ja: Neo Geo の場所：{1}

it: Game & Watch in: {1}
en: Game & Watch in: {1}
es: Game & Watch en: {1}
fr: Game & Watch dans : {1}
de: Game & Watch in: {1}
zh: Game & Watch 位置：{1}
ja: Game & Watch の場所：{1}

it: Come le ROM MAME ({1})
en: Same as the MAME ROMs ({1})
es: Como las ROM MAME ({1})
fr: Comme les ROM MAME ({1})
de: Wie die MAME-ROMs ({1})
zh: 与 MAME ROM 相同 ({1})
ja: MAME ROM と同じ ({1})

it: Neo Geo e Game & Watch
en: Neo Geo and Game & Watch
es: Neo Geo y Game & Watch
fr: Neo Geo et Game & Watch
de: Neo Geo und Game & Watch
zh: Neo Geo 和 Game & Watch
ja: Neo Geo と Game & Watch

it: Dove salvare le ROM Neo Geo e i Game & Watch.\nAttuale: {1} ({2})\n\nMiSTer usa la prima cartella NEOGEO / Game And Watch che trova (prima USB, poi SD): se cambi dispositivo i file gia' presenti vengono copiati, mai cancellati.
en: Where to save the Neo Geo ROMs and the Game & Watch.\nNow: {1} ({2})\n\nMiSTer uses the first NEOGEO / Game And Watch folder it finds (USB first, then SD): if you change device the files already present are copied, never deleted.
es: Dónde guardar las ROM Neo Geo y los Game & Watch.\nActual: {1} ({2})\n\nMiSTer usa la primera carpeta NEOGEO / Game And Watch que encuentra (antes USB, luego SD): si cambias de dispositivo los archivos ya presentes se copian, nunca se borran.
fr: Où enregistrer les ROM Neo Geo et les Game & Watch.\nActuel : {1} ({2})\n\nMiSTer utilise le premier dossier NEOGEO / Game And Watch trouvé (USB d'abord, puis SD) : si vous changez de périphérique, les fichiers déjà présents sont copiés, jamais effacés.
de: Wohin mit Neo-Geo-ROMs und Game & Watch.\nJetzt: {1} ({2})\n\nMiSTer benutzt den ersten Ordner NEOGEO / Game And Watch, den es findet (zuerst USB, dann SD): beim Wechsel des Geräts werden vorhandene Dateien kopiert, nie gelöscht.
zh: Neo Geo ROM 和 Game & Watch 保存在哪里。\n当前：{1} ({2})\n\nMiSTer 使用它找到的第一个 NEOGEO / Game And Watch 文件夹（先 USB，后 SD）：如果更换设备，已有的文件会被复制，绝不会删除。
ja: Neo Geo ROM と Game & Watch の保存先。\n現在：{1} ({2})\n\nMiSTer は最初に見つけた NEOGEO / Game And Watch フォルダを使います（USB、次に SD）：機器を変えると、すでにあるファイルはコピーされ、削除されることはありません。

it: Errore nel salvataggio delle impostazioni.
en: Error saving the settings.
es: Error al guardar los ajustes.
fr: Erreur en enregistrant les réglages.
de: Fehler beim Speichern der Einstellungen.
zh: 保存设置时出错。
ja: 設定の保存中にエラーが発生しました。

it: Creando {1} MiSTer usera' questa cartella al posto di\n{2}\n\nPer non perdere nulla (BIOS, romsets.xml, giochi) i file di {2} vengono prima copiati e verificati in {1}. Gli originali NON vengono cancellati.\n\nProcedo?
en: If {1} is created MiSTer will use this folder instead of\n{2}\n\nTo lose nothing (BIOS, romsets.xml, games) the files of {2} are first copied to {1} and checked. The originals are NOT deleted.\n\nGo on?
es: Al crear {1} MiSTer usará esta carpeta en lugar de\n{2}\n\nPara no perder nada (BIOS, romsets.xml, juegos) los archivos de {2} se copian antes en {1} y se comprueban. Los originales NO se borran.\n\n¿Continúo?
fr: En créant {1}, MiSTer utilisera ce dossier à la place de\n{2}\n\nPour ne rien perdre (BIOS, romsets.xml, jeux) les fichiers de {2} sont d'abord copiés dans {1} et vérifiés. Les originaux ne sont PAS effacés.\n\nContinuer ?
de: Wird {1} angelegt, benutzt MiSTer diesen Ordner statt\n{2}\n\nDamit nichts verloren geht (BIOS, romsets.xml, Spiele), werden die Dateien aus {2} zuerst nach {1} kopiert und geprüft. Die Originale werden NICHT gelöscht.\n\nFortfahren?
zh: 如果创建 {1}，MiSTer 将使用这个文件夹，而不是\n{2}\n\n为了不丢失任何内容（BIOS、romsets.xml、游戏），{2} 的文件会先复制到 {1} 并检查。原文件不会删除。\n\n继续吗？
ja: {1} を作成すると、MiSTer は次のフォルダの代わりにそれを使います：\n{2}\n\n何も失わないように（BIOS、romsets.xml、ゲーム）、{2} のファイルを先に {1} にコピーして確認します。元のファイルは削除しません。\n\n続けますか？

it: Download {1}
en: Download {1}
es: Descarga {1}
fr: Téléchargement {1}
de: Download {1}
zh: 下载 {1}
ja: ダウンロード {1}

it: Esito {1}
en: Result {1}
es: Resultado {1}
fr: Résultat {1}
de: Ergebnis {1}
zh: 结果 {1}
ja: 結果 {1}

it: Insert-Coin non trovato in {1} (manca run.sh).
en: Insert-Coin not found in {1} (run.sh is missing).
es: Insert-Coin no encontrado en {1} (falta run.sh).
fr: Insert-Coin introuvable dans {1} (il manque run.sh).
de: Insert-Coin nicht gefunden in {1} (run.sh fehlt).
zh: 在 {1} 中找不到 Insert-Coin（缺少 run.sh）。
ja: {1} に Insert-Coin がありません（run.sh がありません）。

it: Avvia aggiornamento Insert-Coin
en: Start the Insert-Coin update
es: Iniciar actualización de Insert-Coin
fr: Lancer la mise à jour d'Insert-Coin
de: Insert-Coin-Aktualisierung starten
zh: 开始更新 Insert-Coin
ja: Insert-Coin の更新を開始

it: {1}\n\nProcedo?
en: {1}\n\nGo on?
es: {1}\n\n¿Continúo?
fr: {1}\n\nContinuer ?
de: {1}\n\nFortfahren?
zh: {1}\n\n继续吗？
ja: {1}\n\n続けますか？

it: File di Insert-Coin (ultima versione ufficiale)
en: Insert-Coin files (latest official version)
es: Archivos de Insert-Coin (última versión oficial)
fr: Fichiers d'Insert-Coin (dernière version officielle)
de: Insert-Coin-Dateien (neueste offizielle Version)
zh: Insert-Coin 文件（最新官方版本）
ja: Insert-Coin のファイル（最新の公式版）

it: Aggiornamento dei file di Insert-Coin non riuscito.\nProseguo con la versione gia' installata?
en: The update of the Insert-Coin files failed.\nGo on with the version already installed?
es: No se pudieron actualizar los archivos de Insert-Coin.\n¿Sigo con la versión ya instalada?
fr: La mise à jour des fichiers d'Insert-Coin a échoué.\nContinuer avec la version déjà installée ?
de: Die Insert-Coin-Dateien konnten nicht aktualisiert werden.\nMit der installierten Version fortfahren?
zh: Insert-Coin 文件更新失败。\n用已安装的版本继续吗？
ja: Insert-Coin のファイルを更新できませんでした。\nインストール済みの版で続けますか？

it: == Aggiornamento Insert-Coin (run.sh) ==
en: == Insert-Coin update (run.sh) ==
es: == Actualización de Insert-Coin (run.sh) ==
fr: == Mise à jour d'Insert-Coin (run.sh) ==
de: == Insert-Coin-Aktualisierung (run.sh) ==
zh: == Insert-Coin 更新 (run.sh) ==
ja: == Insert-Coin の更新 (run.sh) ==

it: Download ROM MAME
en: MAME ROM download
es: Descarga de ROM MAME
fr: Téléchargement des ROM MAME
de: Download der MAME-ROMs
zh: 下载 MAME ROM
ja: MAME ROM のダウンロード

it: Esito ROM MAME
en: MAME ROMs: result
es: ROM MAME: resultado
fr: ROM MAME : résultat
de: MAME-ROMs: Ergebnis
zh: MAME ROM：结果
ja: MAME ROM：結果

it: Il Main MiSTer e' stato aggiornato: serve un riavvio.\nRiavviare adesso?
en: The MiSTer Main was updated: a restart is needed.\nRestart now?
es: El Main MiSTer se ha actualizado: hace falta reiniciar.\n¿Reiniciar ahora?
fr: Le Main MiSTer a été mis à jour : un redémarrage est nécessaire.\nRedémarrer maintenant ?
de: Main MiSTer wurde aktualisiert: ein Neustart ist nötig.\nJetzt neu starten?
zh: MiSTer Main 已更新：需要重启。\n现在重启吗？
ja: MiSTer Main を更新しました：再起動が必要です。\n今すぐ再起動しますか？

it: Aggiornamento Insert-Coin finito {1}.\nRegistro di run.sh: {2}/insertcoin_run.log
en: Insert-Coin update finished {1}.\nrun.sh log: {2}/insertcoin_run.log
es: Actualización de Insert-Coin terminada {1}.\nRegistro de run.sh: {2}/insertcoin_run.log
fr: Mise à jour d'Insert-Coin terminée {1}.\nJournal de run.sh : {2}/insertcoin_run.log
de: Insert-Coin-Aktualisierung beendet, {1}.\nProtokoll von run.sh: {2}/insertcoin_run.log
zh: Insert-Coin 更新结束 {1}。\nrun.sh 日志：{2}/insertcoin_run.log
ja: Insert-Coin の更新が終了しました {1}。\nrun.sh のログ：{2}/insertcoin_run.log

it: con errori: vedi Storico, errori e registro
en: with errors: see History, errors and log
es: con errores: mira Historial, errores y registro
fr: avec des erreurs : voir Historique, erreurs et journal
de: mit Fehlern: siehe Verlauf, Fehler und Protokoll
zh: 有错误：请看历史、错误和日志
ja: エラーあり：履歴、エラー、ログを見てください

it: Insert-Coin non e' installato in {1}.\nLo installo adesso? Scarico l'ultima versione ufficiale (lo stesso elenco di update_all).
en: Insert-Coin is not installed in {1}.\nInstall it now? The latest official version is downloaded (the same list update_all uses).
es: Insert-Coin no está instalado en {1}.\n¿Lo instalo ahora? Se descarga la última versión oficial (la misma lista de update_all).
fr: Insert-Coin n'est pas installé dans {1}.\nL'installer maintenant ? La dernière version officielle est téléchargée (la même liste qu'update_all).
de: Insert-Coin ist nicht in {1} installiert.\nJetzt installieren? Die neueste offizielle Version wird geladen (dieselbe Liste wie bei update_all).
zh: {1} 中没有安装 Insert-Coin。\n现在安装吗？将下载最新官方版本（与 update_all 使用的列表相同）。
ja: {1} に Insert-Coin がインストールされていません。\n今インストールしますか？最新の公式版をダウンロードします（update_all と同じリスト）。

it: Insert-Coin: setup e aggiornamento
en: Insert-Coin: setup and update
es: Insert-Coin: ajustes y actualización
fr: Insert-Coin : réglages et mise à jour
de: Insert-Coin: Einstellungen und Aktualisierung
zh: Insert-Coin：设置和更新
ja: Insert-Coin：設定と更新

it: Le scelte vengono salvate in setup.ini di Insert-Coin.\nLe ROM (MAME, Neo Geo, Game & Watch) vanno nella cartella che MiSTer usa davvero (SD o USB).
en: Your choices are saved in the Insert-Coin setup.ini.\nThe ROMs (MAME, Neo Geo, Game & Watch) go to the folder MiSTer really uses (SD or USB).
es: Las opciones se guardan en el setup.ini de Insert-Coin.\nLas ROM (MAME, Neo Geo, Game & Watch) van a la carpeta que MiSTer usa de verdad (SD o USB).
fr: Les choix sont enregistrés dans le setup.ini d'Insert-Coin.\nLes ROM (MAME, Neo Geo, Game & Watch) vont dans le dossier vraiment utilisé par MiSTer (SD ou USB).
de: Die Auswahl wird in setup.ini von Insert-Coin gespeichert.\nDie ROMs (MAME, Neo Geo, Game & Watch) kommen in den Ordner, den MiSTer wirklich benutzt (SD oder USB).
zh: 你的选择保存在 Insert-Coin 的 setup.ini 中。\nROM（MAME、Neo Geo、Game & Watch）会放到 MiSTer 实际使用的文件夹（SD 或 USB）。
ja: 選択は Insert-Coin の setup.ini に保存されます。\nROM（MAME、Neo Geo、Game & Watch）は MiSTer が実際に使うフォルダ（SD または USB）に保存されます。

it: Cosa aggiornare (MRA, core, ROM, Main beta)
en: What to update (MRA, cores, ROMs, Main beta)
es: Qué actualizar (MRA, cores, ROM, Main beta)
fr: Quoi mettre à jour (MRA, cores, ROM, Main beta)
de: Was aktualisieren (MRA, Cores, ROMs, Main beta)
zh: 更新内容（MRA、核心、ROM、Main 测试版）
ja: 更新するもの（MRA、コア、ROM、Main ベータ版）

it: Core: {1}
en: Cores: {1}
es: Cores: {1}
fr: Cores : {1}
de: Cores: {1}
zh: 核心：{1}
ja: コア：{1}

it: Core console da aggiornare
en: Console cores to update
es: Cores de consolas por actualizar
fr: Cores consoles à mettre à jour
de: Zu aktualisierende Konsolen-Cores
zh: 要更新的主机核心
ja: 更新する家庭用ゲーム機のコア

it: Pulizia
en: Clean up
es: Limpieza
fr: Nettoyage
de: Aufräumen
zh: 清理
ja: 整理

it: Cartelle e categorie del menu
en: Folders and categories of the menu
es: Carpetas y categorías del menú
fr: Dossiers et catégories du menu
de: Ordner und Kategorien des Menüs
zh: 菜单的文件夹和分类
ja: メニューのフォルダと分類

it: Neo Geo e Game & Watch su: {1}
en: Neo Geo and Game & Watch on: {1}
es: Neo Geo y Game & Watch en: {1}
fr: Neo Geo et Game & Watch sur : {1}
de: Neo Geo und Game & Watch auf: {1}
zh: Neo Geo 和 Game & Watch 位置：{1}
ja: Neo Geo と Game & Watch の場所：{1}

it: Ripristina i valori predefiniti di Insert-Coin
en: Put back the Insert-Coin default values
es: Restaurar los valores predeterminados de Insert-Coin
fr: Remettre les valeurs par défaut d'Insert-Coin
de: Standardwerte von Insert-Coin wiederherstellen
zh: 恢复 Insert-Coin 的默认值
ja: Insert-Coin を標準の値に戻す

it: Scarica solo le ROM Neo Geo
en: Download only the Neo Geo ROMs
es: Descargar solo las ROM Neo Geo
fr: Télécharger seulement les ROM Neo Geo
de: Nur die Neo-Geo-ROMs laden
zh: 只下载 Neo Geo ROM
ja: Neo Geo ROM だけをダウンロード

it: Scarica solo i Game & Watch
en: Download only the Game & Watch
es: Descargar solo los Game & Watch
fr: Télécharger seulement les Game & Watch
de: Nur Game & Watch laden
zh: 只下载 Game & Watch
ja: Game & Watch だけをダウンロード

it: Installa / aggiorna i file di Insert-Coin (ufficiale)
en: Install / update the Insert-Coin files (official)
es: Instalar / actualizar los archivos de Insert-Coin (oficial)
fr: Installer / mettre à jour les fichiers Insert-Coin (officiel)
de: Insert-Coin-Dateien installieren / aktualisieren (offiziell)
zh: 安装 / 更新 Insert-Coin 文件（官方）
ja: Insert-Coin のファイルをインストール / 更新（公式）

it: AVVIA AGGIORNAMENTO INSERT-COIN
en: START THE INSERT-COIN UPDATE
es: INICIAR ACTUALIZACIÓN DE INSERT-COIN
fr: LANCER LA MISE À JOUR D'INSERT-COIN
de: INSERT-COIN-AKTUALISIERUNG STARTEN
zh: 开始更新 INSERT-COIN
ja: INSERT-COIN の更新を開始

it: Cosa aggiornare
en: What to update
es: Qué actualizar
fr: Quoi mettre à jour
de: Was aktualisieren
zh: 更新内容
ja: 更新するもの

it: Opzioni di aggiornamento di Insert-Coin
en: Insert-Coin update options
es: Opciones de actualización de Insert-Coin
fr: Options de mise à jour d'Insert-Coin
de: Optionen der Insert-Coin-Aktualisierung
zh: Insert-Coin 更新选项
ja: Insert-Coin の更新オプション

it: Quali core arcade installare
en: Which arcade cores to install
es: Qué cores arcade instalar
fr: Quels cores arcade installer
de: Welche Arcade-Cores installieren
zh: 要安装哪些街机核心
ja: インストールするアーケードコア

it: Entrambi (Single e Dual)
en: Both (Single and Dual)
es: Ambos (Single y Dual)
fr: Les deux (Single et Dual)
de: Beide (Single und Dual)
zh: 两者（Single 和 Dual）
ja: 両方（Single と Dual）

it: Core console
en: Console cores
es: Cores de consolas
fr: Cores consoles
de: Konsolen-Cores
zh: 主机核心
ja: 家庭用ゲーム機のコア

it: File e core da eliminare durante l'aggiornamento
en: Files and cores to delete during the update
es: Archivos y cores que borrar durante la actualización
fr: Fichiers et cores à effacer pendant la mise à jour
de: Dateien und Cores, die beim Aktualisieren gelöscht werden
zh: 更新时要删除的文件和核心
ja: 更新時に削除するファイルとコア

it: Cartelle e categorie
en: Folders and categories
es: Carpetas y categorías
fr: Dossiers et catégories
de: Ordner und Kategorien
zh: 文件夹和分类
ja: フォルダと分類

it: Come organizzare il menu Insert-Coin
en: How to arrange the Insert-Coin menu
es: Cómo organizar el menú Insert-Coin
fr: Comment organiser le menu Insert-Coin
de: Aufbau des Insert-Coin-Menüs
zh: 如何安排 Insert-Coin 菜单
ja: Insert-Coin メニューの構成

it: Riportare tutte le opzioni di Insert-Coin ai valori predefiniti?
en: Put every Insert-Coin option back to its default value?
es: ¿Volver a poner todas las opciones de Insert-Coin en sus valores predeterminados?
fr: Remettre toutes les options d'Insert-Coin à leur valeur par défaut ?
de: Alle Insert-Coin-Optionen auf die Standardwerte zurücksetzen?
zh: 把 Insert-Coin 的所有选项恢复为默认值吗？
ja: Insert-Coin のすべてのオプションを標準の値に戻しますか？

it: Destinazione: {1} [{2}]
en: Destination: {1} [{2}]
es: Destino: {1} [{2}]
fr: Destination : {1} [{2}]
de: Ziel: {1} [{2}]
zh: 目标位置：{1} [{2}]
ja: 保存先：{1} [{2}]

it: nessuna (verra' creata)
en: none (it will be created)
es: ninguna (se creará)
fr: aucun (il sera créé)
de: keiner (wird angelegt)
zh: 无（将会创建）
ja: なし（作成されます）

it: Usata da MiSTer: {1}
en: Used by MiSTer: {1}
es: Usada por MiSTer: {1}
fr: Utilisé par MiSTer : {1}
de: Von MiSTer benutzt: {1}
zh: MiSTer 使用：{1}
ja: MiSTer が使用：{1}

it: Scegli destinazione (micro SD / USB)
en: Choose destination (micro SD / USB)
es: Elegir destino (micro SD / USB)
fr: Choisir la destination (micro SD / USB)
de: Ziel wählen (micro SD / USB)
zh: 选择目标位置 (micro SD / USB)
ja: 保存先を選ぶ (micro SD / USB)

it: Scarica / aggiorna ROM MAME (solo MAME)
en: Download / update MAME ROMs (MAME only)
es: Descargar / actualizar ROM MAME (solo MAME)
fr: Télécharger / mettre à jour les ROM MAME (MAME seulement)
de: MAME-ROMs laden / aktualisieren (nur MAME)
zh: 下载 / 更新 MAME ROM（仅 MAME）
ja: MAME ROM をダウンロード / 更新（MAME のみ）

it: Insert-Coin: setup e aggiornamento (core, MRA, Neo Geo...)
en: Insert-Coin: setup and update (cores, MRA, Neo Geo...)
es: Insert-Coin: ajustes y actualización (cores, MRA, Neo Geo...)
fr: Insert-Coin : réglages et mise à jour (cores, MRA, Neo Geo...)
de: Insert-Coin: Einstellungen und Update (Cores, MRA, Neo Geo...)
zh: Insert-Coin：设置和更新（核心、MRA、Neo Geo...）
ja: Insert-Coin：設定と更新（コア、MRA、Neo Geo...）

it: Impostazioni CRT (uscita VGA 15/31 kHz)
en: CRT settings (VGA output 15/31 kHz)
es: Ajustes CRT (salida VGA 15/31 kHz)
fr: Réglages CRT (sortie VGA 15/31 kHz)
de: CRT-Einstellungen (VGA-Ausgang 15/31 kHz)
zh: CRT 设置（VGA 输出 15/31 kHz）
ja: CRT 設定（VGA 出力 15/31 kHz）

it: Gestione risorse: file SD / USB, editor di testo, formatta USB
en: File manager: SD / USB files, text editor, format USB
es: Gestor de archivos: SD / USB, editor de texto, formatear USB
fr: Gestionnaire de fichiers : SD / USB, éditeur, formater USB
de: Dateimanager: SD / USB, Texteditor, USB formatieren
zh: 文件管理器：SD / USB 文件、文本编辑、格式化 USB
ja: ファイル管理：SD / USB、テキスト編集、USB のフォーマット

it: Verifica integrita' ROM presenti
en: Check ROM integrity
es: Comprobar integridad de las ROM
fr: Vérifier l'intégrité des ROM
de: ROMs prüfen
zh: 检查 ROM 完整性
ja: ROM の整合性を確認

it: Cerca ed elimina duplicati
en: Find and delete duplicates
es: Buscar y borrar duplicados
fr: Chercher et effacer les doublons
de: Duplikate suchen und löschen
zh: 查找并删除重复文件
ja: 重複ファイルを探して削除

it: Migra cartella games/mame su un'altra periferica
en: Move the games/mame folder to another device
es: Mover la carpeta games/mame a otro dispositivo
fr: Déplacer le dossier games/mame vers un autre périphérique
de: Ordner games/mame verschieben (auf ein anderes Gerät)
zh: 移动 games/mame 文件夹到其他设备
ja: games/mame フォルダを別の機器に移動

it: ROM non usate da MiSTer (es. su SD): sposta o elimina
en: ROMs not used by MiSTer (e.g. on SD): move or delete
es: ROM no usadas por MiSTer (p.ej. en SD): mover o borrar
fr: ROM non utilisées par MiSTer (ex. sur SD) : déplacer/effacer
de: Unbenutzte ROMs (z.B. auf SD): verschieben oder löschen
zh: MiSTer 不使用的 ROM（例如在 SD 上）：移动或删除
ja: MiSTer が使わない ROM（SD など）：移動または削除

it: Verifica file MRA
en: Check the MRA files
es: Comprobar los archivos MRA
fr: Vérifier les fichiers MRA
de: MRA-Dateien prüfen
zh: 检查 MRA 文件
ja: MRA ファイルを確認

it: Esito download
en: Download result
es: Resultado de la descarga
fr: Résultat du téléchargement
de: Ergebnis des Downloads
zh: 下载结果
ja: ダウンロードの結果

it: Verifica integrita' ROM
en: Check ROM integrity
es: Comprobar integridad de las ROM
fr: Vérifier l'intégrité des ROM
de: ROMs prüfen
zh: 检查 ROM 完整性
ja: ROM の整合性を確認

it: La verifica veloce rilegge solo le ROM nuove o cambiate dall'ultimo controllo (database).\nQuella completa rilegge tutto (lenta).
en: The quick check reads only the ROMs that are new or changed since the last check (database).\nThe full one reads everything (slow).
es: La comprobación rápida relee solo las ROM nuevas o cambiadas desde el último control (base de datos).\nLa completa relee todo (lenta).
fr: La vérification rapide relit seulement les ROM nouvelles ou modifiées depuis le dernier contrôle (base).\nLa complète relit tout (lente).
de: Die schnelle Prüfung liest nur neue oder seit der letzten Prüfung geänderte ROMs (Datenbank).\nDie volle liest alles neu (langsam).
zh: 快速检查只读取上次检查之后新增或改变的 ROM（数据库）。\n完整检查会读取全部（较慢）。
ja: 簡易確認は、前回の確認から新規または変更された ROM だけを読みます（データベース）。\n完全な確認はすべてを読み直します（時間がかかります）。

it: Veloce: solo ROM nuove o cambiate (consigliata)
en: Quick: only new or changed ROMs (recommended)
es: Rápida: solo ROM nuevas o cambiadas (recomendada)
fr: Rapide : seulement ROM nouvelles ou modifiées (conseillé)
de: Schnell: nur neue oder geänderte ROMs (empfohlen)
zh: 快速：只检查新增或改变的 ROM（推荐）
ja: 簡易：新規または変更された ROM だけ（推奨）

it: Completa: rilegge e ricontrolla tutte le ROM
en: Full: reads and checks every ROM again
es: Completa: relee y comprueba todas las ROM
fr: Complète : relit et revérifie toutes les ROM
de: Voll: liest und prüft alle ROMs neu
zh: 完整：重新读取并检查所有 ROM
ja: 完全：すべての ROM を読み直して確認

it: ROM da riscaricare
en: ROMs to download again
es: ROM por descargar de nuevo
fr: ROM à retélécharger
de: Neu zu ladende ROMs
zh: 需要重新下载的 ROM
ja: 再ダウンロードが必要な ROM

it: Riscaricare le {1} ROM non valide?\nIl file attuale viene sostituito solo se il nuovo e' corretto.
en: Download the {1} ROMs that are not valid again?\nThe current file is replaced only if the new one is good.
es: ¿Descargar de nuevo las {1} ROM no válidas?\nEl archivo actual se sustituye solo si el nuevo es correcto.
fr: Retélécharger les {1} ROM non valides ?\nLe fichier actuel est remplacé seulement si le nouveau est correct.
de: Die {1} ungültigen ROMs neu laden?\nDie jetzige Datei wird nur ersetzt, wenn die neue in Ordnung ist.
zh: 重新下载 {1} 个无效的 ROM 吗？\n只有新文件正常时才会替换当前文件。
ja: 無効な {1} 個の ROM をもう一度ダウンロードしますか？\n新しいファイルが正常な場合だけ現在のファイルを置き換えます。

it: Nuovo download ROM non valide
en: Downloading the ROMs that are not valid
es: Nueva descarga de las ROM no válidas
fr: Nouveau téléchargement des ROM non valides
de: Ungültige ROMs werden neu geladen
zh: 正在重新下载无效的 ROM
ja: 無効な ROM を再ダウンロード中

it: Esito nuovo download
en: New download: result
es: Nueva descarga: resultado
fr: Nouveau téléchargement : résultat
de: Neuer Download: Ergebnis
zh: 重新下载：结果
ja: 再ダウンロード：結果

it: Esito verifica
en: Check result
es: Resultado de la comprobación
fr: Résultat de la vérification
de: Ergebnis der Prüfung
zh: 检查结果
ja: 確認の結果

it: Analisi duplicati in corso
en: Looking for duplicates
es: Buscando duplicados
fr: Recherche des doublons
de: Suche nach Duplikaten
zh: 正在查找重复文件
ja: 重複を検索中

it: Duplicati
en: Duplicates
es: Duplicados
fr: Doublons
de: Duplikate
zh: 重复文件
ja: 重複

it: Eliminare i {1} file elencati?\n(Vengono tenute le copie nella cartella usata da MiSTer.)
en: Delete the {1} files listed?\n(The copies in the folder MiSTer uses are kept.)
es: ¿Borrar los {1} archivos de la lista?\n(Se conservan las copias de la carpeta que usa MiSTer.)
fr: Effacer les {1} fichiers de la liste ?\n(Les copies du dossier utilisé par MiSTer sont gardées.)
de: Die {1} aufgelisteten Dateien löschen?\n(Die Kopien im von MiSTer benutzten Ordner bleiben.)
zh: 删除列出的 {1} 个文件吗？\n（MiSTer 使用的文件夹中的副本会保留。）
ja: リストの {1} 個のファイルを削除しますか？\n（MiSTer が使うフォルダのコピーは残します。）

it: Lingua: {1}
en: Language: {1}
es: Idioma: {1}
fr: Langue : {1}
de: Sprache: {1}
zh: 语言：{1}
ja: 言語：{1}

it: Lingua non valida: {1} (it, en, es, fr, de, zh, ja)
en: Language not valid: {1} (it, en, es, fr, de, zh, ja)
es: Idioma no válido: {1} (it, en, es, fr, de, zh, ja)
fr: Langue non valide : {1} (it, en, es, fr, de, zh, ja)
de: Ungültige Sprache: {1} (it, en, es, fr, de, zh, ja)
zh: 无效的语言：{1} (it, en, es, fr, de, zh, ja)
ja: 無効な言語：{1} (it, en, es, fr, de, zh, ja)

it: Impostazioni CRT tolte da {1}
en: CRT settings removed from {1}
es: Ajustes CRT quitados de {1}
fr: Réglages CRT enlevés de {1}
de: CRT-Einstellungen aus {1} entfernt
zh: 已从 {1} 中删除 CRT 设置
ja: {1} から CRT 設定を削除しました

it: == Storico operazioni ==
en: == History of the operations ==
es: == Historial de operaciones ==
fr: == Historique des opérations ==
de: == Verlauf der Vorgänge ==
zh: == 操作历史 ==
ja: == 操作の履歴 ==

it: == Errori ==
en: == Errors ==
es: == Errores ==
fr: == Erreurs ==
de: == Fehler ==
zh: == 错误 ==
ja: == エラー ==

it: Opzione sconosciuta: {1} (usa --help)
en: Unknown option: {1} (use --help)
es: Opción desconocida: {1} (usa --help)
fr: Option inconnue : {1} (utilisez --help)
de: Unbekannte Option: {1} (--help benutzen)
zh: 未知选项：{1}（请用 --help）
ja: 不明なオプション：{1}（--help を使ってください）

it: Impossibile leggere %s: %s
en: Cannot read %s: %s
es: No se puede leer %s: %s
fr: Impossible de lire %s : %s
de: %s kann nicht gelesen werden: %s
zh: 无法读取 %s：%s
ja: %s を読めません：%s

it: spazio esaurito sulla destinazione
en: no space left on the destination
es: espacio agotado en el destino
fr: plus d'espace sur la destination
de: kein Platz mehr auf dem Ziel
zh: 目标位置空间已满
ja: 保存先の空き容量がありません

it: permesso negato
en: permission denied
es: permiso denegado
fr: permission refusée
de: Zugriff verweigert
zh: 没有权限
ja: 権限がありません

it: operazione non permessa
en: operation not allowed
es: operación no permitida
fr: opération non autorisée
de: Vorgang nicht erlaubt
zh: 不允许的操作
ja: 許可されていない操作です

it: disco in sola lettura
en: read-only disk
es: disco de solo lectura
fr: disque en lecture seule
de: Disk schreibgeschützt
zh: 磁盘只读
ja: ディスクは読み取り専用です

it: errore di lettura/scrittura (disco rovinato o staccato?)
en: read/write error (disk damaged or unplugged?)
es: error de lectura/escritura (¿disco estropeado o desconectado?)
fr: erreur de lecture/écriture (disque abîmé ou débranché ?)
de: Lese-/Schreibfehler (Disk kaputt oder abgezogen?)
zh: 读写错误（磁盘损坏或已拔出？）
ja: 読み書きエラー（ディスクの破損または取り外し？）

it: file o cartella non trovato
en: file or folder not found
es: archivo o carpeta no encontrado
fr: fichier ou dossier introuvable
de: Datei oder Ordner nicht gefunden
zh: 找不到文件或文件夹
ja: ファイルまたはフォルダがありません

it: esiste gia'
en: already exists
es: ya existe
fr: existe déjà
de: gibt es schon
zh: 已存在
ja: すでに存在します

it: nome troppo lungo
en: name too long
es: nombre demasiado largo
fr: nom trop long
de: Name zu lang
zh: 名称太长
ja: 名前が長すぎます

it: nome non valido per questo disco (caratteri come : * ? " < > | non sono ammessi su FAT/exFAT)
en: name not valid for this disk (characters like : * ? " < > | are not allowed on FAT/exFAT)
es: nombre no válido para este disco (caracteres como : * ? " < > | no se admiten en FAT/exFAT)
fr: nom non valide pour ce disque (les caractères comme : * ? " < > | sont interdits sur FAT/exFAT)
de: Name für diese Disk ungültig (Zeichen wie : * ? " < > | sind auf FAT/exFAT nicht erlaubt)
zh: 名称对此磁盘无效（FAT/exFAT 不允许 : * ? " < > | 等字符）
ja: このディスクでは無効な名前です（FAT/exFAT では : * ? " < > | などは使えません）

it: cartella non vuota
en: folder not empty
es: carpeta no vacía
fr: dossier non vide
de: Ordner nicht leer
zh: 文件夹不是空的
ja: フォルダが空ではありません

it: dischi diversi
en: different disks
es: discos distintos
fr: disques différents
de: verschiedene Disks
zh: 不同的磁盘
ja: 別のディスクです

it: in uso
en: in use
es: en uso
fr: en cours d'utilisation
de: in Benutzung
zh: 正在使用
ja: 使用中です

it: file troppo grande per questo disco (FAT32: massimo 4 GB per file)
en: file too big for this disk (FAT32: at most 4 GB per file)
es: archivo demasiado grande para este disco (FAT32: máximo 4 GB por archivo)
fr: fichier trop grand pour ce disque (FAT32 : 4 Go maximum par fichier)
de: Datei zu groß für diese Disk (FAT32: höchstens 4 GB pro Datei)
zh: 文件对此磁盘太大（FAT32：每个文件最多 4 GB）
ja: このディスクには大きすぎます（FAT32：1 ファイル最大 4 GB）

it: SD interna
en: Internal SD
es: SD interna
fr: SD interne
de: Interne SD
zh: 内部 SD
ja: 内蔵 SD

it: Interrompi
en: Stop
es: Parar
fr: Interrompre
de: Stopp
zh: 停止
ja: 停止

it: Aiuto
en: Help
es: Ayuda
fr: Aide
de: Hilfe
zh: 帮助
ja: ヘルプ

it: Disco
en: Disk
es: Disco
fr: Disque
de: Disk
zh: 磁盘
ja: ディスク

it: Vedi
en: View
es: Ver
fr: Voir
de: Ansicht
zh: 查看
ja: 表示

it: Modif.
en: Edit
es: Editar
fr: Modif.
de: Bearb.
zh: 编辑
ja: 編集

it: Copia
en: Copy
es: Copia
fr: Copie
de: Kopie
zh: 复制
ja: コピー

it: Sposta
en: Move
es: Mover
fr: Déplacer
de: Verschieben
zh: 移动
ja: 移動

it: Crea
en: Create
es: Crear
fr: Créer
de: Neu
zh: 新建
ja: 作成

it: Elimina
en: Delete
es: Borrar
fr: Effacer
de: Löschen
zh: 删除
ja: 削除

it: Menu
en: Menu
es: Menú
fr: Menu
de: Menü
zh: 菜单
ja: メニュー

it: Nessuna chiavetta USB: a destra c'e' la SD. F2 = scegli disco.
en: No USB stick: the SD is shown on the right too. F2 = choose disk.
es: Ninguna memoria USB: a la derecha está la SD. F2 = elegir disco.
fr: Aucune clé USB : la SD est affichée à droite. F2 = choisir le disque.
de: Kein USB-Stick: rechts wird die SD gezeigt. F2 = Disk wählen.
zh: 没有 U 盘：右侧也显示 SD。F2 = 选择磁盘。
ja: USB メモリがありません：右側にも SD を表示します。F2 = ディスクを選ぶ。

it: Gestione risorse
en: File manager
es: Gestor archivos
fr: Fichiers
de: Dateimanager
zh: 文件管理器
ja: ファイル管理

it: tasto destro = menu   doppio clic = apri   Tab = pannello
en: right button = menu   double click = open   Tab = panel
es: botón derecho = menú   doble clic = abrir   Tab = panel
fr: bouton droit = menu   double clic = ouvrir   Tab = panneau
de: rechte Taste = Menü   Doppelklick = öffnen   Tab = Seite
zh: 右键 = 菜单   双击 = 打开   Tab = 切换面板
ja: 右ボタン = メニュー   ダブルクリック = 開く   Tab = パネル

it: Selezionati: %d (%s)
en: Selected: %d (%s)
es: Seleccionados: %d (%s)
fr: Sélectionnés : %d (%s)
de: Ausgewählt: %d (%s)
zh: 已选择：%d (%s)
ja: 選択：%d (%s)

it: <CARTELLA>
en: <FOLDER>
es: <CARPETA>
fr: <DOSSIER>
de: <ORDNER>
zh: <文件夹>
ja: <フォルダ>

it:    Libero: %s
en:    Free: %s
es:    Libre: %s
fr:    Libre : %s
de:    Frei: %s
zh:    剩余：%s
ja:    空き：%s

it:    Appunti: %d da %s
en:    Clipboard: %d to %s
es:    Portapapeles: %d para %s
fr:    Presse-papiers : %d à %s
de:    Ablage: %d zu %s
zh:    剪贴板：%d 个待%s
ja:    クリップボード：%d 個を%s

it: copiare
en: copy
es: copiar
fr: copier
de: kopieren
zh: 复制
ja: コピー

it: spostare
en: move
es: mover
fr: déplacer
de: verschieben
zh: 移动
ja: 移動

it:  Nome
en:  Name
es:  Nombre
fr:  Nom
de:  Name
zh:  名称
ja:  名前

it: Dimens.
en: Size
es: Bytes
fr: Taille
de: Größe
zh: 大小
ja: サイズ

it:   Data
en:   Date
es:   Fecha
fr:   Date
de:   Datum
zh:   日期
ja:   日付

it: Errore: %s
en: Error: %s
es: Error: %s
fr: Erreur : %s
de: Fehler: %s
zh: 错误：%s
ja: エラー：%s

it: Il disco del pannello e' stato scollegato: torno alla SD.
en: The disk of this panel was unplugged: back to the SD.
es: El disco del panel se ha desconectado: vuelvo a la SD.
fr: Le disque du panneau a été débranché : retour à la SD.
de: Die Disk dieser Seite wurde abgezogen: zurück zur SD.
zh: 此面板的磁盘已拔出：返回 SD。
ja: このパネルのディスクが取り外されました：SD に戻ります。

it: Impossibile aprire la cartella.
en: Cannot open the folder.
es: No se puede abrir la carpeta.
fr: Impossible d'ouvrir le dossier.
de: Der Ordner kann nicht geöffnet werden.
zh: 无法打开文件夹。
ja: フォルダを開けません。

it: Collegamento
en: Link
es: Enlace
fr: Lien
de: Link
zh: 链接
ja: リンク

it: %s e' un collegamento simbolico: non viene aperto.
en: %s is a symbolic link: it is not opened.
es: %s es un enlace simbólico: no se abre.
fr: %s est un lien symbolique : il n'est pas ouvert.
de: %s ist ein symbolischer Link: er wird nicht geöffnet.
zh: %s 是符号链接：不会打开。
ja: %s はシンボリックリンクです：開きません。

it: File
en: File
es: Archivo
fr: Fichier
de: Datei
zh: 文件
ja: ファイル

it: %s\n\nDimensione: %s\nNon e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo.
en: %s\n\nSize: %s\nIt is not a text file (ROM, core, image...):\nit is not opened in the editor, so as not to damage it.
es: %s\n\nDimensión: %s\nNo es un archivo de texto (ROM, core, imagen...):\nno se abre en el editor para no estropearlo.
fr: %s\n\nTaille : %s\nCe n'est pas un fichier texte (ROM, core, image...) :\nil n'est pas ouvert dans l'éditeur pour ne pas l'abîmer.
de: %s\n\nGröße: %s\nKeine Textdatei (ROM, Core, Bild...):\nsie wird nicht im Editor geöffnet, damit sie nicht kaputtgeht.
zh: %s\n\n大小：%s\n这不是文本文件（ROM、核心、图片...）：\n为避免损坏，不会在编辑器中打开。
ja: %s\n\nサイズ：%s\nテキストファイルではありません（ROM、コア、画像など）：\n壊さないため、エディタでは開きません。

it: Gestione risorse: aiuto
en: File manager: help
es: Gestor de archivos: ayuda
fr: Gestionnaire de fichiers : aide
de: Dateimanager: Hilfe
zh: 文件管理器：帮助
ja: ファイル管理：ヘルプ

it: MOUSE: clic = scegli, doppio clic = apri, tasto destro = menu\n(Copia, Taglia, Incolla, Elimina, Rinomina...), clic sulla colonna\na sinistra del nome = seleziona, rotella = scorri (premerla non fa nulla),\nclic sul titolo del pannello = cambia disco.\n\nTASTIERA: frecce, Invio = apri, Backspace = cartella sopra,\nTab = altro pannello, Spazio/Ins = seleziona, + tutto, - niente,\n* inverti, lettera = vai al nome.\nF2 disco  F3 vedi  F4 modifica testo  F5 copia nell'altro pannello\nF6 sposta nell'altro pannello  F7 nuova cartella  F8 elimina\nF9 menu  F10/Esc esci.\n\nOgni copia, spostamento, cancellazione e formattazione chiede OK.\nLe copie vengono rilette e confrontate con l'originale; spostando\nsu un altro disco l'originale si cancella solo a copia verificata.
en: MOUSE: click = select, double click = open, right button = menu\n(Copy, Cut, Paste, Delete, Rename...), click on the column\nat the left of the name = mark, wheel = scroll (no click),\nclick on the panel title = change disk.\n\nKEYBOARD: arrows, Enter = open, Backspace = folder above,\nTab = other panel, Space/Ins = mark, + all, - none,\n* invert, letter = go to the name.\nF2 disk  F3 view  F4 edit text  F5 copy to the other panel\nF6 move to the other panel  F7 new folder  F8 delete\nF9 menu  F10/Esc exit.\n\nEvery copy, move, deletion and format asks for OK.\nCopies are read back and compared with the original; when moving\nto another disk the original is deleted only after a checked copy.
es: RATÓN: clic = elegir, doble clic = abrir, botón derecho = menú\n(Copiar, Cortar, Pegar, Borrar, Renombrar...), clic en la columna\na la izquierda del nombre = marcar, rueda = desplazar,\nclic en el título del panel = cambiar disco.\n\nTECLADO: flechas, Intro = abrir, Retroceso = carpeta superior,\nTab = otro panel, Espacio/Ins = marcar, + todo, - nada,\n* invertir, letra = ir al nombre.\nF2 disco  F3 ver  F4 editar texto  F5 copiar al otro panel\nF6 mover al otro panel  F7 carpeta nueva  F8 borrar\nF9 menú  F10/Esc salir.\n\nCada copia, movimiento, borrado y formateo pide OK.\nLas copias se releen y se comparan con el original; al mover\na otro disco el original se borra solo con la copia comprobada.
fr: SOURIS : clic = choisir, double clic = ouvrir, bouton droit = menu\n(Copier, Couper, Coller, Effacer, Renommer...), clic sur la colonne\nà gauche du nom = marquer, molette = défiler (l'appuyer ne fait rien),\nclic sur le titre du panneau = changer de disque.\n\nCLAVIER : flèches, Entrée = ouvrir, Retour arrière = dossier parent,\nTab = autre panneau, Espace/Ins = marquer, + tout, - rien,\n* inverser, lettre = aller au nom.\nF2 disque  F3 voir  F4 modifier texte  F5 copier dans l'autre panneau\nF6 déplacer dans l'autre panneau  F7 nouveau dossier  F8 effacer\nF9 menu  F10/Échap quitter.\n\nChaque copie, déplacement, suppression et formatage demande OK.\nLes copies sont relues et comparées à l'original ; en déplaçant\nvers un autre disque, l'original n'est effacé qu'après vérification.
de: MAUS: Klick = wählen, Doppelklick = öffnen, rechte Taste = Menü\n(Kopieren, Ausschneiden, Einfügen, Löschen, Umbenennen...), Klick\nauf die Spalte links vom Namen = markieren, Rad = blättern,\nKlick auf den Titel der Seite = Disk wechseln.\n\nTASTATUR: Pfeile, Enter = öffnen, Backspace = Ordner darüber,\nTab = andere Seite, Leertaste/Einfg = markieren, + alles, - nichts,\n* umkehren, Buchstabe = zum Namen.\nF2 Disk  F3 ansehen  F4 Text bearbeiten  F5 auf andere Seite kopieren\nF6 auf andere Seite verschieben  F7 neuer Ordner  F8 löschen\nF9 Menü  F10/Esc Ende.\n\nJedes Kopieren, Verschieben, Löschen und Formatieren fragt nach OK.\nKopien werden neu gelesen und mit dem Original verglichen; beim\nVerschieben auf eine andere Disk wird es erst danach gelöscht.
zh: 鼠标：单击 = 选择，双击 = 打开，右键 = 菜单\n（复制、剪切、粘贴、删除、改名...），单击名称左侧的列\n= 标记，滚轮 = 滚动（按下滚轮无作用），\n单击面板标题 = 更换磁盘。\n\n键盘：方向键，Enter = 打开，Backspace = 上级文件夹，\nTab = 另一个面板，空格/Ins = 标记，+ 全选，- 全不选，\n* 反选，字母 = 跳到该名称。\nF2 磁盘  F3 查看  F4 编辑文本  F5 复制到另一个面板\nF6 移动到另一个面板  F7 新建文件夹  F8 删除\nF9 菜单  F10/Esc 退出。\n\n每次复制、移动、删除和格式化都会要求确认。\n副本会读回并与原文件比较；移动到另一个磁盘时，\n只有副本检查无误后才会删除原文件。
ja: マウス：クリック = 選択、ダブルクリック = 開く、右 = メニュー\n（コピー、切り取り、貼り付け、削除、名前の変更...）、\n名前の左の列をクリック = マーク、ホイール = スクロール、\nパネルのタイトルをクリック = ディスクの変更。\n\nキーボード：矢印、Enter = 開く、Backspace = 上のフォルダ、\nTab = 別のパネル、スペース/Ins = マーク、+ 全部、- なし、\n* 反転、文字 = その名前へ移動。\nF2 ディスク  F3 表示  F4 テキスト編集  F5 別のパネルへコピー\nF6 別のパネルへ移動  F7 新しいフォルダ  F8 削除\nF9 メニュー  F10/Esc 終了。\n\nコピー、移動、削除、フォーマットは毎回確認を求めます。\nコピーは読み直して元と比較します。別のディスクへ移動する\n場合、元のファイルはコピーの確認後にだけ削除します。

it: %-10s %-14s %-6s libero %s
en: %-10s %-14s %-6s free %s
es: %-10s %-14s %-6s libre %s
fr: %-10s %-14s %-6s libre %s
de: %-10s %-14s %-6s frei %s
zh: %-10s %-14s %-6s 剩余 %s
ja: %-10s %-14s %-6s 空き %s

it: Formatta una chiavetta / disco USB...
en: Format a USB stick / disk...
es: Formatear una memoria / disco USB...
fr: Formater une clé / un disque USB...
de: USB-Stick / USB-Disk formatieren...
zh: 格式化 U 盘 / USB 磁盘...
ja: USB メモリ / ディスクをフォーマット...

it: Scegli il disco
en: Choose the disk
es: Elegir el disco
fr: Choisir le disque
de: Disk wählen
zh: 选择磁盘
ja: ディスクを選ぶ

it: Disco da mostrare nel pannello %s:
en: Disk to show in the %s panel:
es: Disco que mostrar en el panel %s:
fr: Disque à afficher dans le panneau %s :
de: Disk für die %s Seite:
zh: 要在%s面板中显示的磁盘：
ja: %sのパネルに表示するディスク：

it: sinistro
en: left
es: izquierdo
fr: gauche
de: linke
zh: 左侧
ja: 左

it: destro
en: right
es: derecho
fr: droit
de: rechte
zh: 右侧
ja: 右

it: Copia (%d)
en: Copy (%d)
es: Copiar (%d)
fr: Copier (%d)
de: Kopieren (%d)
zh: 复制 (%d)
ja: コピー (%d)

it: Taglia (%d)
en: Cut (%d)
es: Cortar (%d)
fr: Couper (%d)
de: Ausschneiden (%d)
zh: 剪切 (%d)
ja: 切り取り (%d)

it: Incolla qui (%d da %s)
en: Paste here (%d to %s)
es: Pegar aquí (%d para %s)
fr: Coller ici (%d à %s)
de: Hier einfügen (%d zu %s)
zh: 粘贴到这里（%d 个待%s）
ja: ここに貼り付け（%d 個を%s）

it: Copia nell'altro pannello (F5)
en: Copy to the other panel (F5)
es: Copiar al otro panel (F5)
fr: Copier dans l'autre panneau (F5)
de: Auf die andere Seite kopieren (F5)
zh: 复制到另一个面板 (F5)
ja: 別のパネルへコピー (F5)

it: Sposta nell'altro pannello (F6)
en: Move to the other panel (F6)
es: Mover al otro panel (F6)
fr: Déplacer dans l'autre panneau (F6)
de: Auf die andere Seite verschieben (F6)
zh: 移动到另一个面板 (F6)
ja: 別のパネルへ移動 (F6)

it: Elimina (%d)
en: Delete (%d)
es: Borrar (%d)
fr: Effacer (%d)
de: Löschen (%d)
zh: 删除 (%d)
ja: 削除 (%d)

it: Rinomina
en: Rename
es: Renombrar
fr: Renommer
de: Umbenennen
zh: 改名
ja: 名前の変更

it: Modifica come testo (F4)
en: Edit as text (F4)
es: Editar como texto (F4)
fr: Modifier comme texte (F4)
de: Als Text bearbeiten (F4)
zh: 作为文本编辑 (F4)
ja: テキストとして編集 (F4)

it: Vedi (F3)
en: View (F3)
es: Ver (F3)
fr: Voir (F3)
de: Ansehen (F3)
zh: 查看 (F3)
ja: 表示 (F3)

it: Nuova cartella (F7)
en: New folder (F7)
es: Carpeta nueva (F7)
fr: Nouveau dossier (F7)
de: Neuer Ordner (F7)
zh: 新建文件夹 (F7)
ja: 新しいフォルダ (F7)

it: Nuovo file di testo
en: New text file
es: Archivo de texto nuevo
fr: Nouveau fichier texte
de: Neue Textdatei
zh: 新建文本文件
ja: 新しいテキストファイル

it: Seleziona tutto
en: Select all
es: Seleccionar todo
fr: Tout sélectionner
de: Alles auswählen
zh: 全选
ja: すべて選択

it: Deseleziona tutto
en: Select none
es: Quitar selección
fr: Tout désélectionner
de: Auswahl aufheben
zh: 取消选择
ja: 選択を解除

it: Svuota appunti
en: Empty the clipboard
es: Vaciar el portapapeles
fr: Vider le presse-papiers
de: Ablage leeren
zh: 清空剪贴板
ja: クリップボードを空にする

it: Cambia disco (F2) / Formatta USB
en: Change disk (F2) / Format USB
es: Cambiar disco (F2) / Formatear USB
fr: Changer de disque (F2) / Formater USB
de: Disk wechseln (F2) / USB formatieren
zh: 更换磁盘 (F2) / 格式化 USB
ja: ディスクの変更 (F2) / USB のフォーマット

it: Copiati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla.
en: In the clipboard to copy: %d. Go to the destination folder and choose Paste.
es: En el portapapeles: %d. Ve a la carpeta de destino y elige Pegar.
fr: Dans le presse-papiers : %d. Allez dans le dossier de destination et choisissez Coller.
de: In der Ablage: %d. Zum Zielordner gehen und Einfügen wählen.
zh: 剪贴板中待复制：%d。请到目标文件夹选择"粘贴"。
ja: クリップボード（コピー）：%d 個。移動先のフォルダで「貼り付け」を選んでください。

it: Tagliati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla.
en: In the clipboard to move: %d. Go to the destination folder and choose Paste.
es: Cortados en el portapapeles: %d. Ve a la carpeta de destino y elige Pegar.
fr: Coupés dans le presse-papiers : %d. Allez dans le dossier de destination et choisissez Coller.
de: Ausgeschnitten: %d. Zum Zielordner gehen und Einfügen wählen.
zh: 剪贴板中待移动：%d。请到目标文件夹选择"粘贴"。
ja: クリップボード（移動）：%d 個。移動先のフォルダで「貼り付け」を選んでください。

it: Nuova cartella
en: New folder
es: Carpeta nueva
fr: Nouveau dossier
de: Neuer Ordner
zh: 新建文件夹
ja: 新しいフォルダ

it: Cartella dentro %s
en: Folder inside %s
es: Carpeta dentro de %s
fr: Dossier dans %s
de: Ordner in %s
zh: 在 %s 中新建文件夹
ja: %s の中のフォルダ

it: Nome:
en: Name:
es: Nombre:
fr: Nom :
de: Name:
zh: 名称：
ja: 名前：

it: Nome non valido.
en: Name not valid.
es: Nombre no válido.
fr: Nom non valide.
de: Ungültiger Name.
zh: 名称无效。
ja: 名前が無効です。

it: Impossibile creare %s:\n%s
en: Cannot create %s:\n%s
es: No se puede crear %s:\n%s
fr: Impossible de créer %s :\n%s
de: %s kann nicht angelegt werden:\n%s
zh: 无法创建 %s：\n%s
ja: %s を作成できません：\n%s

it: File dentro %s (qualsiasi estensione, anche nessuna)
en: File inside %s (any extension, or none)
es: Archivo dentro de %s (cualquier extensión, o ninguna)
fr: Fichier dans %s (n'importe quelle extension, ou aucune)
de: Datei in %s (beliebige Endung, auch keine)
zh: 在 %s 中新建文件（扩展名任意，也可没有）
ja: %s の中のファイル（拡張子は自由、なくてもよい）

it: nuovo.txt
en: new.txt
es: nuevo.txt
fr: nouveau.txt
de: neu.txt
zh: new.txt
ja: new.txt

it: Nuovo file
en: New file
es: Archivo nuevo
fr: Nouveau fichier
de: Neue Datei
zh: 新建文件
ja: 新しいファイル

it: %s esiste gia'.
en: %s already exists.
es: %s ya existe.
fr: %s existe déjà.
de: %s gibt es schon.
zh: %s 已存在。
ja: %s はすでに存在します。

it: Nuovo nome per %s
en: New name for %s
es: Nombre nuevo para %s
fr: Nouveau nom pour %s
de: Neuer Name für %s
zh: %s 的新名称
ja: %s の新しい名前

it: %s esiste gia': scegli un altro nome.
en: %s already exists: choose another name.
es: %s ya existe: elige otro nombre.
fr: %s existe déjà : choisissez un autre nom.
de: %s gibt es schon: einen anderen Namen wählen.
zh: %s 已存在：请选择其他名称。
ja: %s はすでに存在します：別の名前を選んでください。

it: rinominare
en: rename
es: renombrar
fr: renommer
de: umbenennen
zh: 改名
ja: 名前変更

it: Impossibile rinominare:\n%s
en: Cannot rename:\n%s
es: No se puede renombrar:\n%s
fr: Impossible de renommer :\n%s
de: Umbenennen nicht möglich:\n%s
zh: 无法改名：\n%s
ja: 名前を変更できません：\n%s

it: %s non e' un file di testo.
en: %s is not a text file.
es: %s no es un archivo de texto.
fr: %s n'est pas un fichier texte.
de: %s ist keine Textdatei.
zh: %s 不是文本文件。
ja: %s はテキストファイルではありません。

it: Modifica
en: Edit
es: Editar
fr: Modifier
de: Bearbeiten
zh: 编辑
ja: 編集

it: %s e' un collegamento: non viene modificato.
en: %s is a link: it is not changed.
es: %s es un enlace: no se modifica.
fr: %s est un lien : il n'est pas modifié.
de: %s ist ein Link: er wird nicht geändert.
zh: %s 是链接：不会修改。
ja: %s はリンクです：変更しません。

it: %s non e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo.
en: %s is not a text file (ROM, core, image...):\nit is not opened in the editor, so as not to damage it.
es: %s no es un archivo de texto (ROM, core, imagen...):\nno se abre en el editor para no estropearlo.
fr: %s n'est pas un fichier texte (ROM, core, image...) :\nil n'est pas ouvert dans l'éditeur pour ne pas l'abîmer.
de: %s ist keine Textdatei (ROM, Core, Bild...):\nsie wird nicht im Editor geöffnet, damit sie nicht kaputtgeht.
zh: %s 不是文本文件（ROM、核心、图片...）：\n为避免损坏，不会在编辑器中打开。
ja: %s はテキストファイルではありません（ROM、コア、画像など）：\n壊さないため、エディタでは開きません。

it: %s e' troppo grande per l'editor (massimo 2 MB).
en: %s is too big for the editor (at most 2 MB).
es: %s es demasiado grande para el editor (máximo 2 MB).
fr: %s est trop grand pour l'éditeur (2 Mo maximum).
de: %s ist zu groß für den Editor (höchstens 2 MB).
zh: %s 对编辑器来说太大（最多 2 MB）。
ja: %s はエディタには大きすぎます（最大 2 MB）。

it: ATTENZIONE: file di sistema
en: WARNING: system files
es: ATENCIÓN: archivos de sistema
fr: ATTENTION : fichiers système
de: ACHTUNG: Systemdateien
zh: 警告：系统文件
ja: 警告：システムファイル

it: Stai per %s file di sistema della MiSTer:\n%s\n\nSenza questi file la MiSTer puo' non avviarsi o perdere le impostazioni.\nSei proprio sicuro?
en: You are about to %s MiSTer system files:\n%s\n\nWithout these files the MiSTer may not start or may lose its settings.\nAre you really sure?
es: Vas a %s archivos de sistema de la MiSTer:\n%s\n\nSin estos archivos la MiSTer puede no arrancar o perder los ajustes.\n¿Estás seguro de verdad?
fr: Vous allez %s des fichiers système de la MiSTer :\n%s\n\nSans ces fichiers la MiSTer peut ne plus démarrer ou perdre ses réglages.\nÊtes-vous vraiment sûr ?
de: Du willst Systemdateien der MiSTer %s:\n%s\n\nOhne diese Dateien startet die MiSTer vielleicht nicht mehr oder verliert ihre Einstellungen.\nWirklich sicher?
zh: 你将要%s MiSTer 的系统文件：\n%s\n\n没有这些文件，MiSTer 可能无法启动或丢失设置。\n你真的确定吗？
ja: MiSTer のシステムファイルを%sしようとしています：\n%s\n\nこのファイルがないと MiSTer が起動しない、または設定が失われることがあります。\n本当によろしいですか？

it: Niente da %s: seleziona prima uno o piu' file.
en: Nothing to %s: select one or more files first.
es: Nada que %s: selecciona antes uno o más archivos.
fr: Rien à %s : sélectionnez d'abord un ou plusieurs fichiers.
de: Nichts zu %s: zuerst eine oder mehrere Dateien auswählen.
zh: 没有可%s的内容：请先选择一个或多个文件。
ja: %sするものがありません：先にファイルを選んでください。

it: Non puoi mettere la cartella %s dentro se stessa.
en: You cannot put the folder %s inside itself.
es: No puedes poner la carpeta %s dentro de sí misma.
fr: Impossible de mettre le dossier %s dans lui-même.
de: Der Ordner %s kann nicht in sich selbst liegen.
zh: 不能把文件夹 %s 放进它自己里面。
ja: フォルダ %s をその中に入れることはできません。

it: Origine e destinazione sono la stessa cartella: niente da spostare.
en: Source and destination are the same folder: nothing to move.
es: El origen y el destino son la misma carpeta: nada que mover.
fr: La source et la destination sont le même dossier : rien à déplacer.
de: Quelle und Ziel sind derselbe Ordner: nichts zu verschieben.
zh: 来源和目标是同一个文件夹：没有需要移动的内容。
ja: 移動元と移動先が同じフォルダです：移動するものはありません。

it: %s:\n  %d file, %d cartelle, %s\nda:  %s\na:   %s\n\nSpazio libero sulla destinazione: %s
en: %s:\n  %d files, %d folders, %s\nfrom: %s\nto:   %s\n\nFree space on the destination: %s
es: %s:\n  %d archivos, %d carpetas, %s\nde:  %s\na:   %s\n\nEspacio libre en el destino: %s
fr: %s :\n  %d fichiers, %d dossiers, %s\nde :  %s\nvers : %s\n\nEspace libre sur la destination : %s
de: %s:\n  %d Dateien, %d Ordner, %s\nvon:  %s\nnach: %s\n\nFreier Platz auf dem Ziel: %s
zh: %s：\n  %d 个文件，%d 个文件夹，%s\n从：%s\n到：%s\n\n目标位置剩余空间：%s
ja: %s：\n  ファイル %d 個、フォルダ %d 個、%s\n元：%s\n先：%s\n\n保存先の空き容量：%s

it: Spostamento
en: Move
es: Movimiento
fr: Déplacement
de: Verschieben
zh: 移动
ja: 移動

it: \nGli originali vengono cancellati solo dopo la copia verificata.
en: \nThe originals are deleted only after the checked copy.
es: \nLos originales se borran solo después de comprobar la copia.
fr: \nLes originaux sont effacés seulement après vérification de la copie.
de: \nDie Originale werden erst nach geprüften Kopien gelöscht.
zh: \n副本检查无误后才会删除原文件。
ja: \nコピーの確認後にだけ元のファイルを削除します。

it: \nStessa cartella: le copie avranno il nome "... - copia".
en: \nSame folder: the copies will be named "... - copy".
es: \nMisma carpeta: las copias se llamarán "... - copia".
fr: \nMême dossier : les copies s'appelleront "... - copie".
de: \nGleicher Ordner: die Kopien heißen "... - Kopie".
zh: \n同一文件夹：副本将命名为 "... - copy"。
ja: \n同じフォルダ：コピーの名前は "... - copy" になります。

it: \n%d collegamenti simbolici vengono saltati (FAT/exFAT non li supporta).
en: \n%d symbolic links are skipped (FAT/exFAT does not support them).
es: \n%d enlaces simbólicos se omiten (FAT/exFAT no los admite).
fr: \n%d liens symboliques sont ignorés (FAT/exFAT ne les accepte pas).
de: \n%d symbolische Links werden übersprungen (FAT/exFAT kennt sie nicht).
zh: \n将跳过 %d 个符号链接（FAT/exFAT 不支持）。
ja: \nシンボリックリンク %d 個は省略します（FAT/exFAT は非対応）。

it: \nATTENZIONE: %d file piu' grandi di 4 GB non possono andare su FAT32: verranno saltati.
en: \nWARNING: %d files bigger than 4 GB cannot go on FAT32: they will be skipped.
es: \nATENCIÓN: %d archivos de más de 4 GB no caben en FAT32: se omitirán.
fr: \nATTENTION : %d fichiers de plus de 4 Go ne vont pas sur FAT32 : ils seront ignorés.
de: \nACHTUNG: %d Dateien über 4 GB passen nicht auf FAT32: sie werden übersprungen.
zh: \n警告：%d 个大于 4 GB 的文件不能放在 FAT32 上：将会跳过。
ja: \n警告：4 GB を超えるファイル %d 個は FAT32 に保存できないため省略します。

it: \n\nSPAZIO INSUFFICIENTE: servono %s, liberi %s.\nOperazione annullata.
en: \n\nNOT ENOUGH SPACE: %s needed, %s free.\nOperation cancelled.
es: \n\nESPACIO INSUFICIENTE: hacen falta %s, libres %s.\nOperación cancelada.
fr: \n\nESPACE INSUFFISANT : il faut %s, libre %s.\nOpération annulée.
de: \n\nZU WENIG PLATZ: %s nötig, %s frei.\nVorgang abgebrochen.
zh: \n\n空间不足：需要 %s，剩余 %s。\n操作已取消。
ja: \n\n空き容量が不足：必要 %s、空き %s。\n操作を中止しました。

it: %s: conferma
en: %s: confirm
es: %s: confirmar
fr: %s : confirmation
de: %s: Bestätigung
zh: %s：确认
ja: %s：確認

it: \n\nProcedo?
en: \n\nGo on?
es: \n\n¿Continúo?
fr: \n\nContinuer ?
de: \n\nFortfahren?
zh: \n\n继续吗？
ja: \n\n続けますか？

it: %s - copia%s%s
en: %s - copy%s%s
es: %s - copia%s%s
fr: %s - copie%s%s
de: %s - Kopie%s%s
zh: %s - copy%s%s
ja: %s - copy%s%s

it: File gia' presente
en: File already present
es: Archivo ya presente
fr: Fichier déjà présent
de: Datei schon vorhanden
zh: 文件已存在
ja: ファイルがすでにあります

it: Esiste gia':\n%s\n(%s)\n\nCosa faccio?
en: This already exists:\n%s\n(%s)\n\nWhat should I do?
es: Ya existe:\n%s\n(%s)\n\n¿Qué hago?
fr: Existe déjà :\n%s\n(%s)\n\nQue faire ?
de: Gibt es schon:\n%s\n(%s)\n\nWas tun?
zh: 已经存在：\n%s\n(%s)\n\n要怎么做？
ja: すでに存在します：\n%s\n(%s)\n\nどうしますか？

it: Sostituisci
en: Replace
es: Sustituir
fr: Remplacer
de: Ersetzen
zh: 替换
ja: 置き換え

it: Sost. tutti
en: Replace all
es: Sust. todos
fr: Rempl. tout
de: Alle ers.
zh: 全部替换
ja: 全て置換

it: Salta
en: Skip
es: Omitir
fr: Ignorer
de: Lassen
zh: 跳过
ja: 省略

it: Salta tutti
en: Skip all
es: Omitir todos
fr: Tout ignorer
de: Alle lassen
zh: 全部跳过
ja: 全て省略

it: %s\n%s (%s di %s)
en: %s\n%s (%s of %s)
es: %s\n%s (%s de %s)
fr: %s\n%s (%s sur %s)
de: %s\n%s (%s von %s)
zh: %s\n%s (%s / %s)
ja: %s\n%s (%s / %s)

it: la copia riletta non e' uguale all'originale
en: the copy read back differs from the original
es: la copia releída no es igual al original
fr: la copie relue diffère de l'original
de: die neu gelesene Kopie weicht vom Original ab
zh: 读回的副本与原文件不同
ja: 読み直したコピーが元のファイルと違います

it: %s in corso
en: %s in progress
es: %s en curso
fr: %s en cours
de: %s läuft
zh: 正在%s
ja: %s中

it: Sposto %s
en: Moving %s
es: Muevo %s
fr: Déplacement de %s
de: %s wird verschoben
zh: 正在移动 %s
ja: 移動中 %s

it: %s: esiste gia' una cartella con questo nome, saltato
en: %s: a folder with this name already exists, skipped
es: %s: ya existe una carpeta con este nombre, omitido
fr: %s : un dossier avec ce nom existe déjà, ignoré
de: %s: ein Ordner mit diesem Namen existiert schon, übersprungen
zh: %s：已有同名文件夹，已跳过
ja: %s：同じ名前のフォルダがあるため省略

it: %s: piu' grande di 4 GB, non entra su FAT32
en: %s: bigger than 4 GB, does not fit on FAT32
es: %s: más de 4 GB, no cabe en FAT32
fr: %s : plus de 4 Go, ne va pas sur FAT32
de: %s: größer als 4 GB, passt nicht auf FAT32
zh: %s：大于 4 GB，不能放在 FAT32 上
ja: %s：4 GB を超えるため FAT32 に保存できません

it: %s: cartella di destinazione mancante
en: %s: destination folder missing
es: %s: falta la carpeta de destino
fr: %s : dossier de destination manquant
de: %s: Zielordner fehlt
zh: %s：缺少目标文件夹
ja: %s：保存先のフォルダがありません

it: Cancello gli originali verificati...
en: Deleting the checked originals...
es: Borrando los originales comprobados...
fr: Suppression des originaux vérifiés...
de: Geprüfte Originale werden gelöscht...
zh: 正在删除已检查的原文件...
ja: 確認済みの元のファイルを削除中...

it: %s: copiato ma non cancellato: %s
en: %s: copied but not deleted: %s
es: %s: copiado pero no borrado: %s
fr: %s : copié mais non effacé : %s
de: %s: kopiert, aber nicht gelöscht: %s
zh: %s：已复制但未删除：%s
ja: %s：コピーしましたが削除していません：%s

it: %s %s.\n\nRiusciti: %d   Saltati: %d   Errori: %d
en: %s: %s.\n\nDone: %d   Skipped: %d   Errors: %d
es: %s: %s.\n\nHechos: %d   Omitidos: %d   Errores: %d
fr: %s : %s.\n\nRéussis : %d   Ignorés : %d   Erreurs : %d
de: %s: %s.\n\nErledigt: %d   Übersprungen: %d   Fehler: %d
zh: %s：%s。\n\n完成：%d   跳过：%d   错误：%d
ja: %s：%s。\n\n完了：%d   省略：%d   エラー：%d

it: INTERROTTO
en: STOPPED
es: INTERRUMPIDO
fr: INTERROMPU
de: ABGEBROCHEN
zh: 已中断
ja: 中断

it: finito
en: finished
es: terminado
fr: terminé
de: fertig
zh: 已结束
ja: 終了

it: \n... altri %d
en: \n... %d more
es: \n... otros %d
fr: \n... %d autres
de: \n... %d weitere
zh: \n... 还有 %d 个
ja: \n... 他 %d 個

it: \n... e altri %d
en: \n... and %d more
es: \n... y otros %d
fr: \n... et %d autres
de: \n... und %d weitere
zh: \n... 还有 %d 个
ja: \n... 他 %d 個

it: Elimino DEFINITIVAMENTE (non c'e' un cestino):\n%s\n\nIn tutto: %d file, %d cartelle, %s\nda: %s
en: PERMANENT deletion (there is no recycle bin):\n%s\n\nIn all: %d files, %d folders, %s\nfrom: %s
es: Borrado DEFINITIVO (no hay papelera):\n%s\n\nEn total: %d archivos, %d carpetas, %s\nde: %s
fr: Suppression DÉFINITIVE (il n'y a pas de corbeille) :\n%s\n\nEn tout : %d fichiers, %d dossiers, %s\nde : %s
de: ENDGÜLTIG löschen (es gibt keinen Papierkorb):\n%s\n\nInsgesamt: %d Dateien, %d Ordner, %s\naus: %s
zh: 永久删除（没有回收站）：\n%s\n\n共计：%d 个文件，%d 个文件夹，%s\n从：%s
ja: 完全に削除します（ごみ箱はありません）：\n%s\n\n合計：ファイル %d 個、フォルダ %d 個、%s\n場所：%s

it: Elimina: conferma
en: Delete: confirm
es: Borrar: confirmar
fr: Effacer : confirmation
de: Löschen: Bestätigung
zh: 删除：确认
ja: 削除：確認

it: \n\nConfermi?
en: \n\nConfirm?
es: \n\n¿Confirmas?
fr: \n\nConfirmer ?
de: \n\nWirklich löschen?
zh: \n\n确认吗？
ja: \n\nよろしいですか？

it: eliminare
en: delete
es: borrar
fr: effacer
de: löschen
zh: 删除
ja: 削除

it: Eliminazione in corso
en: Deleting
es: Borrado en curso
fr: Suppression en cours
de: Löschen läuft
zh: 正在删除
ja: 削除中

it: Elimino %s
en: Deleting %s
es: Borro %s
fr: Suppression de %s
de: %s wird gelöscht
zh: 正在删除 %s
ja: 削除中 %s

it: Eliminazione %s.\nEliminati %d file.
en: Deletion %s.\n%d files deleted.
es: Borrado %s.\n%d archivos borrados.
fr: Suppression %s.\n%d fichiers effacés.
de: Löschen %s.\n%d Dateien gelöscht.
zh: 删除%s。\n已删除 %d 个文件。
ja: 削除：%s。\nファイルを %d 個削除しました。

it: INTERROTTA
en: STOPPED
es: INTERRUMPIDO
fr: INTERROMPUE
de: ABGEBROCHEN
zh: 已中断
ja: 中断

it: finita
en: finished
es: terminado
fr: terminée
de: beendet
zh: 已结束
ja: 終了

it: \n\nErrori:\n
en: \n\nErrors:\n
es: \n\nErrores:\n
fr: \n\nErreurs :\n
de: \n\nFehler:\n
zh: \n\n错误：\n
ja: \n\nエラー：\n

it: Salva
en: Save
es: Guardar
fr: Enregistrer
de: Speichern
zh: 保存
ja: 保存

it: Cerca
en: Find
es: Buscar
fr: Chercher
de: Suchen
zh: 查找
ja: 検索

it: Succ.
en: Next
es: Sig.
fr: Suiv.
de: Weiter
zh: 下个
ja: 次へ

it: VaiRiga
en: GoLine
es: IrLínea
fr: AllerLigne
de: ZuZeile
zh: 跳行
ja: 行移動

it: CancRiga
en: DelLine
es: BorrLínea
fr: EffLigne
de: ZeileWeg
zh: 删行
ja: 行削除

it: Il file e' in Latin-1 e contiene caratteri che Latin-1 non puo' scrivere.\nToglili e riprova: il file non e' stato toccato.
en: The file is in Latin-1 and contains characters that Latin-1 cannot write.\nRemove them and try again: the file was not touched.
es: El archivo es Latin-1 y contiene caracteres que Latin-1 no puede escribir.\nQuítalos y vuelve a probar: el archivo no se ha tocado.
fr: Le fichier est en Latin-1 et contient des caractères que Latin-1 ne peut pas écrire.\nEnlevez-les et réessayez : le fichier n'a pas été touché.
de: Die Datei ist Latin-1 und enthält Zeichen, die Latin-1 nicht schreiben kann.\nEntfernen und neu versuchen: die Datei wurde nicht angerührt.
zh: 文件是 Latin-1 编码，其中有 Latin-1 无法写入的字符。\n请删除这些字符后重试：文件没有改动。
ja: ファイルは Latin-1 で、Latin-1 で書けない文字が含まれています。\nその文字を消してやり直してください：ファイルは変更していません。

it: il file riletto non e' uguale a quello scritto
en: the file read back differs from the one written
es: el archivo releído no es igual al escrito
fr: le fichier relu diffère de celui écrit
de: die neu gelesene Datei weicht von der geschriebenen ab
zh: 读回的文件与写入的不同
ja: 読み直したファイルが書き込んだものと違います

it: Salvataggio NON riuscito: %s\nIl file originale non e' stato toccato.
en: NOT saved: %s\nThe original file was not touched.
es: NO se ha guardado: %s\nEl archivo original no se ha tocado.
fr: NON enregistré : %s\nLe fichier original n'a pas été touché.
de: NICHT gespeichert: %s\nDie Originaldatei wurde nicht angerührt.
zh: 未保存：%s\n原文件没有改动。
ja: 保存できませんでした：%s\n元のファイルは変更していません。

it: Salvato (%d righe). Copia dell'originale: %s.bak
en: Saved (%d lines). Copy of the original: %s.bak
es: Guardado (%d líneas). Copia del original: %s.bak
fr: Enregistré (%d lignes). Copie de l'original : %s.bak
de: Gespeichert (%d Zeilen). Kopie des Originals: %s.bak
zh: 已保存（%d 行）。原文件副本：%s.bak
ja: 保存しました（%d 行）。元のファイルのコピー：%s.bak

it: Editor:
en: Editor:
es: Editor:
fr: Éditeur :
de: Editor:
zh: 编辑器：
ja: エディタ：

it:  misti
en:  mixed
es:  mezclados
fr:  mélangés
de:  gemischt
zh:  混合
ja:  混在

it:  Riga %d/%d  Col %d  %s  %s  %s%s
en:  Line %d/%d  Col %d  %s  %s  %s%s
es:  Línea %d/%d  Col %d  %s  %s  %s%s
fr:  Ligne %d/%d  Col %d  %s  %s  %s%s
de:  Zeile %d/%d  Sp. %d  %s  %s  %s%s
zh:  行 %d/%d  列 %d  %s  %s  %s%s
ja:  行 %d/%d  桁 %d  %s  %s  %s%s

it: SOV
en: OVR
es: SOB
fr: REC
de: ÜB
zh: 覆盖
ja: 上書き

it: INS
en: INS
es: INS
fr: INS
de: EINF
zh: 插入
ja: 挿入

it:   MODIFICATO
en:   CHANGED
es:   MODIFICADO
fr:   MODIFIÉ
de:   GEÄNDERT
zh:   已修改
ja:   変更あり

it: Testo:
en: Text:
es: Texto:
fr: Texte :
de: Text:
zh: 文本：
ja: 文字列：

it: "%s" non trovato
en: "%s" not found
es: "%s" no encontrado
fr: "%s" introuvable
de: "%s" nicht gefunden
zh: 找不到 "%s"
ja: "%s" が見つかりません

it: Vai alla riga
en: Go to line
es: Ir a la línea
fr: Aller à la ligne
de: Zur Zeile
zh: 跳到行
ja: 行へ移動

it: Riga:
en: Line:
es: Línea:
fr: Ligne :
de: Zeile:
zh: 行号：
ja: 行番号：

it: Editor: aiuto
en: Editor: help
es: Editor: ayuda
fr: Éditeur : aide
de: Editor: Hilfe
zh: 编辑器：帮助
ja: エディタ：ヘルプ

it: Frecce, Home/Fine, PagSu/PagGiu': muovi   Invio: nuova riga\nBackspace / Canc: cancella   Tab: tabulazione   Ins: inserisci/sovrascrivi\nF2 o Ctrl-S: salva   F3 o Ctrl-F: cerca   F4: cerca ancora\nF5 o Ctrl-G: vai alla riga   F8 o Ctrl-Y: cancella la riga\nF10 o Esc: esci (se hai modificato chiede se salvare)\n\nMouse: clic = sposta il cursore, rotella = scorri, clic sui tasti in basso.\n\nIl file mantiene i suoi a capo (Windows CR LF o Linux LF) e la sua\ncodifica. Al primo salvataggio l'originale resta in <nome>.bak.\nIl salvataggio scrive un file temporaneo, lo rilegge e solo se e'\nidentico sostituisce il file: un .ini non resta mai mezzo scritto.
en: Arrows, Home/End, PgUp/PgDn: move   Enter: new line\nBackspace / Del: delete   Tab: tabulation   Ins: insert/overwrite\nF2 or Ctrl-S: save   F3 or Ctrl-F: find   F4: find next\nF5 or Ctrl-G: go to line   F8 or Ctrl-Y: delete the line\nF10 or Esc: exit (if you changed something it asks to save)\n\nMouse: click = move the cursor, wheel = scroll, click on the keys.\n\nThe file keeps its line endings (Windows CR LF or Linux LF) and its\nencoding. At the first save the original is kept as <name>.bak.\nSaving writes a temporary file, reads it back and only if it is\nidentical replaces the file: an .ini is never left half written.
es: Flechas, Inicio/Fin, RePag/AvPag: mover   Intro: línea nueva\nRetroceso / Supr: borrar   Tab: tabulación   Ins: insertar/sobrescribir\nF2 o Ctrl-S: guardar   F3 o Ctrl-F: buscar   F4: buscar otra vez\nF5 o Ctrl-G: ir a la línea   F8 o Ctrl-Y: borrar la línea\nF10 o Esc: salir (si has cambiado algo pregunta si guardar)\n\nRatón: clic = mover el cursor, rueda = desplazar, clic en las teclas.\n\nEl archivo conserva sus finales de línea (Windows CR LF o Linux LF) y su\ncodificación. La primera vez el original queda en <nombre>.bak.\nAl guardar se escribe un archivo temporal, se relee y solo si es\nidéntico sustituye al archivo: un .ini nunca queda a medio escribir.
fr: Flèches, Début/Fin, PgPréc/PgSuiv : bouger   Entrée : nouvelle ligne\nRetour arrière / Suppr : effacer   Tab : tabulation   Ins : ins./rec.\nF2 ou Ctrl-S : enregistrer   F3 ou Ctrl-F : chercher   F4 : suivant\nF5 ou Ctrl-G : aller à la ligne   F8 ou Ctrl-Y : effacer la ligne\nF10 ou Échap : quitter (demande d'enregistrer si besoin)\n\nSouris : clic = curseur, molette = défiler, clic sur les touches.\n\nLe fichier garde ses fins de ligne (Windows CR LF ou Linux LF) et son\nencodage. Au premier enregistrement l'original reste dans <nom>.bak.\nL'enregistrement écrit un fichier temporaire, le relit et remplace\nle fichier seulement s'il est identique : jamais de .ini à moitié écrit.
de: Pfeile, Pos1/Ende, Bild auf/ab: bewegen   Enter: neue Zeile\nBackspace / Entf: löschen   Tab: Tabulator   Einfg: Modus\nF2 oder Strg-S: speichern   F3 oder Strg-F: suchen   F4: weitersuchen\nF5 oder Strg-G: zur Zeile   F8 oder Strg-Y: Zeile löschen\nF10 oder Esc: Ende (nach Änderungen wird nach Speichern gefragt)\n\nMaus: Klick = Cursor setzen, Rad = blättern, Klick auf die Tasten.\n\nDie Datei behält ihre Zeilenenden (Windows CR LF oder Linux LF) und die\nKodierung. Beim ersten Speichern bleibt das Original als <Name>.bak.\nGespeichert wird in eine Hilfsdatei, die neu gelesen wird; nur wenn sie\ngleich ist, ersetzt sie die Datei: nie eine halb geschriebene .ini.
zh: 方向键、Home/End、PgUp/PgDn：移动   Enter：换行\nBackspace / Del：删除   Tab：制表符   Ins：插入/覆盖\nF2 或 Ctrl-S：保存   F3 或 Ctrl-F：查找   F4：查找下一个\nF5 或 Ctrl-G：跳到行   F8 或 Ctrl-Y：删除行\nF10 或 Esc：退出（如有修改会询问是否保存）\n\n鼠标：单击 = 移动光标，滚轮 = 滚动，可单击底部按键。\n\n文件会保持原来的换行格式（Windows CR LF 或 Linux LF）\n和编码。第一次保存时，原文件会保留为 <名称>.bak。\n保存时先写入临时文件并读回，只有完全相同时才会\n替换原文件：.ini 文件绝不会只写了一半。
ja: 矢印、Home/End、PgUp/PgDn：移動   Enter：改行\nBackspace / Del：削除   Tab：タブ   Ins：挿入/上書き\nF2 または Ctrl-S：保存   F3 または Ctrl-F：検索   F4：次を検索\nF5 または Ctrl-G：行へ移動   F8 または Ctrl-Y：行を削除\nF10 または Esc：終了（変更があれば保存するか聞きます）\n\nマウス：クリック = カーソル移動、ホイール = スクロール、\n下のキー表示もクリックできます。\n改行の種類（Windows CR LF または Linux LF）と文字コードは\nそのままです。最初の保存時に元のファイルを <名前>.bak に残します。\n保存時は一時ファイルに書いて読み直し、同一の場合だけ\n置き換えます：.ini が書きかけになることはありません。

it: Esci dall'editor
en: Leave the editor
es: Salir del editor
fr: Quitter l'éditeur
de: Editor beenden
zh: 退出编辑器
ja: エディタを終了

it: Il file e' stato modificato.\nVuoi salvare le modifiche?
en: The file was changed.\nDo you want to save the changes?
es: El archivo ha cambiado.\n¿Quieres guardar los cambios?
fr: Le fichier a été modifié.\nVoulez-vous enregistrer les changements ?
de: Die Datei wurde geändert.\nÄnderungen speichern?
zh: 文件已修改。\n要保存更改吗？
ja: ファイルが変更されました。\n変更を保存しますか？

it: Non salvare
en: Do not save
es: No guardar
fr: Ne pas enr.
de: Nicht speich.
zh: 不保存
ja: 保存しない

it: Non e' un file di testo: non lo apro per non rovinarlo (%s).
en: It is not a text file: not opened, so as not to damage it (%s).
es: No es un archivo de texto: no lo abro para no estropearlo (%s).
fr: Ce n'est pas un fichier texte : non ouvert pour ne pas l'abîmer (%s).
de: Keine Textdatei: nicht geöffnet, damit sie nicht kaputtgeht (%s).
zh: 这不是文本文件：为避免损坏，没有打开 (%s)。
ja: テキストファイルではありません：壊さないため開きません (%s)。

it: File troppo grande per l'editor (massimo 2 MB).
en: File too big for the editor (at most 2 MB).
es: Archivo demasiado grande para el editor (máximo 2 MB).
fr: Fichier trop grand pour l'éditeur (2 Mo maximum).
de: Datei zu groß für den Editor (höchstens 2 MB).
zh: 文件对编辑器来说太大（最多 2 MB）。
ja: エディタには大きすぎるファイルです（最大 2 MB）。

it: disco USB
en: USB disk
es: disco USB
fr: disque USB
de: USB-Disk
zh: USB 磁盘
ja: USB ディスク

it: contiene la SD di sistema
en: it holds the system SD
es: contiene la SD del sistema
fr: contient la SD du système
de: enthält die System-SD
zh: 这是系统所在的 SD
ja: システムの SD です

it: nessun supporto inserito
en: no media inserted
es: sin medio insertado
fr: aucun support inséré
de: kein Medium eingelegt
zh: 没有插入存储介质
ja: メディアが入っていません

it: Passo %d di %d: %s\nNon scollegare il disco e non spegnere la MiSTer.
en: Step %d of %d: %s\nDo not unplug the disk and do not turn off the MiSTer.
es: Paso %d de %d: %s\nNo desconectes el disco ni apagues la MiSTer.
fr: Étape %d sur %d : %s\nNe débranchez pas le disque et n'éteignez pas la MiSTer.
de: Schritt %d von %d: %s\nDisk nicht abziehen und MiSTer nicht ausschalten.
zh: 步骤 %d / %d：%s\n请不要拔出磁盘，也不要关闭 MiSTer。
ja: 手順 %d / %d：%s\nディスクを抜いたり、MiSTer の電源を切ったりしないでください。

it: Formattazione di %s (%s)
en: Formatting %s (%s)
es: Formateo de %s (%s)
fr: Formatage de %s (%s)
de: Formatieren von %s (%s)
zh: 正在格式化 %s (%s)
ja: %s をフォーマット中 (%s)

it: smonto il disco
en: unmounting the disk
es: desmonto el disco
fr: démontage du disque
de: Disk wird ausgehängt
zh: 卸载磁盘
ja: ディスクをアンマウント

it: Non riesco a smontare %s (in uso?): %s\nNessun dato e' stato toccato.
en: Cannot unmount %s (in use?): %s\nNo data was touched.
es: No consigo desmontar %s (¿en uso?): %s\nNo se ha tocado ningún dato.
fr: Impossible de démonter %s (en cours d'utilisation ?) : %s\nAucune donnée n'a été touchée.
de: %s kann nicht ausgehängt werden (in Benutzung?): %s\nKeine Daten wurden angerührt.
zh: 无法卸载 %s（正在使用？）：%s\n没有改动任何数据。
ja: %s をアンマウントできません（使用中？）：%s\nデータは変更していません。

it: Il disco risulta ancora montato.\nNessun dato e' stato toccato.
en: The disk is still mounted.\nNo data was touched.
es: El disco sigue montado.\nNo se ha tocado ningún dato.
fr: Le disque est encore monté.\nAucune donnée n'a été touchée.
de: Die Disk ist noch eingebunden.\nKeine Daten wurden angerührt.
zh: 磁盘仍处于挂载状态。\n没有改动任何数据。
ja: ディスクがまだマウントされています。\nデータは変更していません。

it: cancello la vecchia tabella delle partizioni
en: deleting the old partition table
es: borro la tabla de particiones vieja
fr: suppression de l'ancienne table de partitions
de: alte Partitionstabelle wird gelöscht
zh: 删除旧的分区表
ja: 古いパーティション表を削除

it: Scrittura sul disco non riuscita: %s
en: Writing to the disk failed: %s
es: No se pudo escribir en el disco: %s
fr: Échec de l'écriture sur le disque : %s
de: Schreiben auf die Disk fehlgeschlagen: %s
zh: 写入磁盘失败：%s
ja: ディスクへの書き込みに失敗しました：%s

it: creo la partizione (%s)
en: creating the partition (%s)
es: creo la partición (%s)
fr: création de la partition (%s)
de: Partition wird angelegt (%s)
zh: 创建分区 (%s)
ja: パーティションを作成 (%s)

it: Creazione della partizione non riuscita:\n%s
en: Creating the partition failed:\n%s
es: No se pudo crear la partición:\n%s
fr: Échec de la création de la partition :\n%s
de: Partition konnte nicht angelegt werden:\n%s
zh: 创建分区失败：\n%s
ja: パーティションの作成に失敗しました：\n%s

it: attendo la nuova partizione
en: waiting for the new partition
es: espero la partición nueva
fr: attente de la nouvelle partition
de: warte auf die neue Partition
zh: 等待新分区
ja: 新しいパーティションを待っています

it: La partizione %s non e' comparsa.\nScollega e ricollega il disco, poi riprova.
en: The partition %s did not appear.\nUnplug the disk, plug it in again, then retry.
es: La partición %s no ha aparecido.\nDesconecta y vuelve a conectar el disco, luego prueba otra vez.
fr: La partition %s n'est pas apparue.\nDébranchez et rebranchez le disque, puis réessayez.
de: Die Partition %s ist nicht erschienen.\nDisk abziehen, wieder anstecken und neu versuchen.
zh: 分区 %s 没有出现。\n请拔出磁盘，重新插入后再试。
ja: パーティション %s が現れません。\nディスクを抜いて差し直し、もう一度試してください。

it: La nuova partizione e' stata montata dal sistema e non si smonta.\nScollega e ricollega il disco, poi riprova.
en: The new partition was mounted by the system and cannot be unmounted.\nUnplug the disk, plug it in again, then retry.
es: El sistema ha montado la partición nueva y no se puede desmontar.\nDesconecta y vuelve a conectar el disco, luego prueba otra vez.
fr: La nouvelle partition a été montée par le système et ne se démonte pas.\nDébranchez et rebranchez le disque, puis réessayez.
de: Die neue Partition wurde vom System eingebunden und lässt sich nicht aushängen.\nDisk abziehen, wieder anstecken und neu versuchen.
zh: 新分区已被系统挂载，无法卸载。\n请拔出磁盘，重新插入后再试。
ja: 新しいパーティションがシステムにマウントされ、アンマウントできません。\nディスクを抜いて差し直し、もう一度試してください。

it: Scrittura sulla partizione non riuscita: %s
en: Writing to the partition failed: %s
es: No se pudo escribir en la partición: %s
fr: Échec de l'écriture sur la partition : %s
de: Schreiben auf die Partition fehlgeschlagen: %s
zh: 写入分区失败：%s
ja: パーティションへの書き込みに失敗しました：%s

it: creo il file system %s (puo' richiedere qualche minuto)
en: creating the %s file system (it can take some minutes)
es: creo el sistema de archivos %s (puede tardar unos minutos)
fr: création du système de fichiers %s (peut prendre quelques minutes)
de: Dateisystem %s wird angelegt (kann einige Minuten dauern)
zh: 创建 %s 文件系统（可能需要几分钟）
ja: %s ファイルシステムを作成（数分かかることがあります）

it: Formattazione non riuscita:\n%s
en: Format failed:\n%s
es: No se pudo formatear:\n%s
fr: Échec du formatage :\n%s
de: Formatieren fehlgeschlagen:\n%s
zh: 格式化失败：\n%s
ja: フォーマットに失敗しました：\n%s

it: rimonto il disco
en: mounting the disk again
es: vuelvo a montar el disco
fr: remontage du disque
de: Disk wird wieder eingebunden
zh: 重新挂载磁盘
ja: ディスクを再マウント

it: fatto
en: done
es: hecho
fr: terminé
de: fertig
zh: 完成
ja: 完了

it: Formatta
en: Format
es: Formatear
fr: Formater
de: Formatieren
zh: 格式化
ja: フォーマット

it: Nessun disco USB collegato.\n(La micro SD interna non si puo' formattare da qui.)
en: No USB disk connected.\n(The internal micro SD cannot be formatted here.)
es: Ningún disco USB conectado.\n(La micro SD interna no se puede formatear desde aquí.)
fr: Aucun disque USB connecté.\n(La micro SD interne ne peut pas être formatée ici.)
de: Keine USB-Disk angeschlossen.\n(Die interne micro SD kann hier nicht formatiert werden.)
zh: 没有连接 USB 磁盘。\n（内部 micro SD 不能在这里格式化。）
ja: USB ディスクが接続されていません。\n（内蔵 micro SD はここではフォーマットできません。）

it: non montato
en: not mounted
es: no montado
fr: non monté
de: nicht eingebunden
zh: 未挂载
ja: マウントなし

it: NON FORMATTABILE: %s
en: CANNOT BE FORMATTED: %s
es: NO FORMATEABLE: %s
fr: NON FORMATABLE : %s
de: NICHT FORMATIERBAR: %s
zh: 不能格式化：%s
ja: フォーマット不可：%s

it: Formatta un disco USB
en: Format a USB disk
es: Formatear un disco USB
fr: Formater un disque USB
de: USB-Disk formatieren
zh: 格式化 USB 磁盘
ja: USB ディスクをフォーマット

it: Scegli il disco da formattare. TUTTI i suoi dati verranno cancellati.
en: Choose the disk to format. ALL its data will be deleted.
es: Elige el disco que formatear. TODOS sus datos se borrarán.
fr: Choisissez le disque à formater. TOUTES ses données seront effacées.
de: Disk zum Formatieren wählen. ALLE ihre Daten werden gelöscht.
zh: 选择要格式化的磁盘。其中的所有数据都会被删除。
ja: フォーマットするディスクを選んでください。すべてのデータが削除されます。

it: %s non si puo' formattare: %s.
en: %s cannot be formatted: %s.
es: %s no se puede formatear: %s.
fr: %s ne peut pas être formaté : %s.
de: %s kann nicht formatiert werden: %s.
zh: %s 不能格式化：%s。
ja: %s はフォーマットできません：%s。

it: FAT32  - consigliato: va ovunque (file fino a 4 GB)
en: FAT32  - recommended: works everywhere (files up to 4 GB)
es: FAT32  - recomendado: sirve en todas partes (hasta 4 GB)
fr: FAT32  - conseillé : va partout (fichiers jusqu'à 4 Go)
de: FAT32  - empfohlen: geht überall (Dateien bis 4 GB)
zh: FAT32  - 推荐：到处都能用（文件最大 4 GB）
ja: FAT32  - 推奨：どこでも使えます（ファイルは 4 GB まで）

it: exFAT  - file anche piu' grandi di 4 GB, va su Windows e Mac
en: exFAT  - files over 4 GB too, works on Windows and Mac
es: exFAT  - también archivos de más de 4 GB, Windows y Mac
fr: exFAT  - aussi fichiers de plus de 4 Go, Windows et Mac
de: exFAT  - auch Dateien über 4 GB, Windows und Mac
zh: exFAT  - 支持大于 4 GB 的文件，可用于 Windows 和 Mac
ja: exFAT  - 4 GB を超えるファイルも可、Windows と Mac で使用可

it: FAT16  - vecchio formato, solo dischi fino a 2 GB
en: FAT16  - old format, only disks up to 2 GB
es: FAT16  - formato viejo, solo discos de hasta 2 GB
fr: FAT16  - ancien format, seulement disques jusqu'à 2 Go
de: FAT16  - altes Format, nur Disks bis 2 GB
zh: FAT16  - 旧格式，只用于 2 GB 以下的磁盘
ja: FAT16  - 古い形式、2 GB までのディスクのみ

it: Linux ext4 - solo MiSTer / Linux (Windows non lo legge)
en: Linux ext4 - only MiSTer / Linux (Windows cannot read it)
es: Linux ext4 - solo MiSTer / Linux (Windows no lo lee)
fr: Linux ext4 - seulement MiSTer / Linux (illisible sous Windows)
de: Linux ext4 - nur MiSTer / Linux (Windows liest es nicht)
zh: Linux ext4 - 仅 MiSTer / Linux（Windows 不能读取）
ja: Linux ext4 - MiSTer / Linux のみ（Windows では読めません）

it: Formatta %s
en: Format %s
es: Formatear %s
fr: Formater %s
de: %s formatieren
zh: 格式化 %s
ja: %s をフォーマット

it: Formato per %s (%s, %s):
en: Format for %s (%s, %s):
es: Formato para %s (%s, %s):
fr: Format pour %s (%s, %s) :
de: Format für %s (%s, %s):
zh: %s 的格式 (%s, %s)：
ja: %s の形式 (%s, %s)：

it: Nome del disco
en: Disk name
es: Nombre del disco
fr: Nom du disque
de: Name der Disk
zh: 磁盘名称
ja: ディスク名

it: Nome (etichetta) del disco: lettere, numeri, _ e -, al massimo %d caratteri.
en: Name (label) of the disk: letters, numbers, _ and -, at most %d characters.
es: Nombre (etiqueta) del disco: letras, números, _ y -, máximo %d caracteres.
fr: Nom (étiquette) du disque : lettres, chiffres, _ et -, %d caractères maximum.
de: Name der Disk: Buchstaben, Zahlen, _ und -, höchstens %d Zeichen.
zh: 磁盘名称（卷标）：字母、数字、_ 和 -，最多 %d 个字符。
ja: ディスクの名前（ラベル）：英字、数字、_ と -、最大 %d 文字。

it: Nome non valido: usa solo lettere, numeri, _ e -, al massimo %d caratteri.
en: Name not valid: use only letters, numbers, _ and -, at most %d characters.
es: Nombre no válido: usa solo letras, números, _ y -, máximo %d caracteres.
fr: Nom non valide : seulement lettres, chiffres, _ et -, %d caractères maximum.
de: Ungültiger Name: nur Buchstaben, Zahlen, _ und -, höchstens %d Zeichen.
zh: 名称无效：只能使用字母、数字、_ 和 -，最多 %d 个字符。
ja: 無効な名前：使えるのは英字、数字、_ と - だけ、最大 %d 文字。

it: \nATTENZIONE: su questo disco ci sono le ROM MAME (games/mame)!
en: \nWARNING: this disk holds the MAME ROMs (games/mame)!
es: \n¡ATENCIÓN: en este disco están las ROM MAME (games/mame)!
fr: \nATTENTION : ce disque contient les ROM MAME (games/mame) !
de: \nACHTUNG: auf dieser Disk liegen die MAME-ROMs (games/mame)!
zh: \n警告：这个磁盘中有 MAME ROM (games/mame)！
ja: \n警告：このディスクには MAME ROM (games/mame) があります！

it: \nOra contiene %s di dati.
en: \nIt now holds %s of data.
es: \nAhora contiene %s de datos.
fr: \nIl contient maintenant %s de données.
de: \nSie enthält jetzt %s Daten.
zh: \n其中现有 %s 数据。
ja: \n現在 %s のデータがあります。

it: Stai per FORMATTARE:\n\n  %s  %s  %s\n  montato in: %s\n\nformato: %s   nome: %s\n%s%s\n\nTUTTI I DATI DEL DISCO VERRANNO CANCELLATI per sempre.\nVuoi continuare?
en: You are about to FORMAT:\n\n  %s  %s  %s\n  mounted at: %s\n\nformat: %s   name: %s\n%s%s\n\nALL THE DATA ON THE DISK WILL BE DELETED for ever.\nDo you want to go on?
es: Vas a FORMATEAR:\n\n  %s  %s  %s\n  montado en: %s\n\nformato: %s   nombre: %s\n%s%s\n\nTODOS LOS DATOS DEL DISCO SE BORRARÁN para siempre.\n¿Quieres continuar?
fr: Vous allez FORMATER :\n\n  %s  %s  %s\n  monté dans : %s\n\nformat : %s   nom : %s\n%s%s\n\nTOUTES LES DONNÉES DU DISQUE SERONT EFFACÉES pour toujours.\nVoulez-vous continuer ?
de: FORMATIERT wird jetzt:\n\n  %s  %s  %s\n  eingebunden in: %s\n\nFormat: %s   Name: %s\n%s%s\n\nALLE DATEN DER DISK WERDEN für immer GELÖSCHT.\nFortfahren?
zh: 你将要格式化：\n\n  %s  %s  %s\n  挂载在：%s\n\n格式：%s   名称：%s\n%s%s\n\n磁盘上的所有数据将被永久删除。\n要继续吗？
ja: フォーマットします：\n\n  %s  %s  %s\n  マウント先：%s\n\n形式：%s   名前：%s\n%s%s\n\nディスクのデータはすべて完全に削除されます。\n続けますか？

it: ATTENZIONE: formattazione
en: WARNING: format
es: ATENCIÓN: formateo
fr: ATTENTION : formatage
de: ACHTUNG: Formatieren
zh: 警告：格式化
ja: 警告：フォーマット

it: Continua
en: Go on
es: Seguir
fr: Continuer
de: Weiter
zh: 继续
ja: 続ける

it: Conferma finale
en: Final confirmation
es: Confirmación final
fr: Confirmation finale
de: Letzte Bestätigung
zh: 最后确认
ja: 最終確認

it: Per confermare scrivi il nome del disco: %s\n(qualsiasi altra cosa annulla)
en: To confirm type the name of the disk: %s\n(anything else cancels)
es: Para confirmar escribe el nombre del disco: %s\n(cualquier otra cosa cancela)
fr: Pour confirmer tapez le nom du disque : %s\n(toute autre chose annule)
de: Zum Bestätigen den Namen der Disk eingeben: %s\n(alles andere bricht ab)
zh: 请输入磁盘名称来确认：%s\n（输入其他内容则取消）
ja: 確認のためディスク名を入力してください：%s\n（他の入力でキャンセル）

it: Disco:
en: Disk:
es: Disco:
fr: Disque :
de: Disk:
zh: 磁盘：
ja: ディスク：

it: Formattazione annullata: non e' stato toccato niente.
en: Format cancelled: nothing was touched.
es: Formateo cancelado: no se ha tocado nada.
fr: Formatage annulé : rien n'a été touché.
de: Formatieren abgebrochen: nichts wurde angerührt.
zh: 已取消格式化：没有任何改动。
ja: フォーマットを中止しました：何も変更していません。

it: Il disco e' cambiato nel frattempo: formattazione annullata.
en: The disk changed in the meantime: format cancelled.
es: El disco ha cambiado mientras tanto: formateo cancelado.
fr: Le disque a changé entre-temps : formatage annulé.
de: Die Disk hat sich inzwischen geändert: Formatieren abgebrochen.
zh: 磁盘在此期间发生了变化：已取消格式化。
ja: 途中でディスクが変わりました：フォーマットを中止しました。

it: Formattazione NON riuscita
en: Format FAILED
es: Formateo NO realizado
fr: Formatage ÉCHOUÉ
de: Formatieren FEHLGESCHLAGEN
zh: 格式化失败
ja: フォーマット失敗

it: Formattazione riuscita
en: Format done
es: Formateo terminado
fr: Formatage réussi
de: Formatieren fertig
zh: 格式化完成
ja: フォーマット完了

it: %s formattato in %s (nome %s) e montato in %s.
en: %s formatted as %s (name %s) and mounted at %s.
es: %s formateado en %s (nombre %s) y montado en %s.
fr: %s formaté en %s (nom %s) et monté dans %s.
de: %s als %s formatiert (Name %s) und in %s eingebunden.
zh: %s 已格式化为 %s（名称 %s），挂载在 %s。
ja: %s を %s でフォーマットし（名前 %s）、%s にマウントしました。

it: %s formattato in %s (nome %s).\nNon sono riuscito a rimontarlo: scollegalo e ricollegalo.
en: %s formatted as %s (name %s).\nI could not mount it again: unplug it and plug it in again.
es: %s formateado en %s (nombre %s).\nNo he podido volver a montarlo: desconéctalo y vuelve a conectarlo.
fr: %s formaté en %s (nom %s).\nImpossible de le remonter : débranchez-le et rebranchez-le.
de: %s als %s formatiert (Name %s).\nWiedereinbinden nicht möglich: abziehen und wieder anstecken.
zh: %s 已格式化为 %s（名称 %s）。\n无法重新挂载：请拔出后重新插入。
ja: %s を %s でフォーマットしました（名前 %s）。\n再マウントできませんでした：抜いて差し直してください。
LANGEOF
}

# ----- dots of the Chinese / Japanese characters used above ------------------
# From GNU Unifont, (c) Roman Czyborra, Paul Hardy, Qianqian Fang, Andrew Miller,
# Johnnie Weaver, David Corbett, Nils Moskopp, Rebecca Bettencourt et al.
# (Japanese: Izumi public domain glyphs), GPL-2+ with the GNU font embedding
# exception, https://unifoundry.com/unifont/
# One line per language: 2 bytes of code + 32 bytes of dots each, zlib, base64.
MS_GLYPHS_ID="5f151e3b"
ms_glyph_table() {
   cat <<'GLYPHEOF'
zh eNp1ew94HMWVZ027PC4Jxa4ZjfGYGFTTblltQdDYOMEm/qSecdu0RCK1RuPYDgYJ2cZeIJxDAhFGSG0xQBPDeSxE8O2yQfBpF5Psfptv78+3uY9jFQ5y3iRcDMdm2btsViYmyWU3iSA+Mtit1r1XNaMZGXbeN93z53X1q1ev3vu9V9XpCPmYFycNJEo0+TmtfRxHA4kDNcjP3Zf8Nx9eyt1dr5EqLSnVftMkf/dleN3Cb5YmNK4xoAWu7k8QMhoQj3gREiFLrKWijsdYimboURKR1L2cE6SmgBMB1FEiDGn+tDy7RHQnCGma5fJ16ZlzKYcODZQ6ZHsdJdUuykUJE5x3lDjrNlBSaiGNBrZ8dU11TfQmsvhTwmLdrXiV5lELr0mx70UjZDF1f6ryqaOUYhXCzwscm5iH1Bl2Wl3ic8IhnUGnoaguqKOMdN8QISkSA4qQ0ZLUlU8d6jDGmWCW64nuz2oEh3c0qN6tKoPs7XZKkJbNwCWCW8KyUL+WZlHBeJpNR7sd2Rcg6I3FPeFl8DP8y1lHwCm00Ql34SkOXRVc4K2ppXmV/qeT0MZNmrwjSFIiODQWjiHqNEkMsg3l6Mf/oS/p2JlVfAt/g8d4zI2JGBgB11YgxyPVqyPepfpcivbx70lN/+bDj+H4Exwgw25xjMNG1si2ZWfbLYIWQaSW4C6vMXIZaDcGlPbTvusXXe5iv+Dox+jlWvcPa8dWsNPrUHNSe0BCWKL7dTS2y0rc58V0MT3pvlQs8EJMthmncTPBu/9n5ZoFchNu3I37wk/RLC1o3T9hoO16K747fmjj6eucW51xJ+7At2xci2uxkJPun7Mi85nPPf7y9dNpz7WKFrdABp3HeT2Pcq37XEXSehEDK5yOQj9Bf2p0cB51v0s4hQtScvSk+PAyLNNNgxyaRrXuf60jYIUvgdx0I1COjmMfKpSIs+4PUP46AWMVbBQbRV4UxapQNaeo+yIY5NBl0yCdlQbqD6WkZVoFc7UnWenLqjA9CRqbLE7ySWhRj+lxPX5VgvRcUdV6OvnjX6jxqp2VPTuk1gMl6XWBkrQRvqNHAIlIz+ehJ2jDZFWQJmmWY+MsxiWBlE3I0Yf/MykVSDrjzpxwY27cWXk+mVXS9uzEu0Br0OnrTufUqDiNp+MOh05yk/OePbX20fYrnPtolTHpq7ZTjfTsrSNIsTDubfQ2eW6p6HGkgKuz1zOg5n4sjGkb6SbhihNmzIgbcT2hg0YnQY5RlKYpBHOzDgb77Sm7JRCWbqUs4aUsPX3N8p5jMLR01atwSWLfW4P5qfy6fHPenBATKapTI2Gynj+p40gx3hhs4Bt4Lz/BUU8oaZwlaJL2vIAtJGwDrjwA9GdwRoIWCrot2/gntPR64I+z60ppy7WeDvgM6ixhK531/BZ7FAPP1lq8a+DFk9euM6ev5qYwT1/NxUDKW0fcrajzFQFyX1fayPpK46yxFJfvOMNxcb8Y50htk3r7oD1o/NWUOWWeAiq2nTJNYYsxdy/cBUZNkLWlQbavNEnaQlNbW0L9CKkV9xTaYvKCYRjmbeGAeMkygmZ7nW0Mq6OwezPK06mR6yiBL5U+HqTL8qzITrf3OtJHkaZSimSkj1nE0T5NejvBJ7MYA72K6v/AkV3g+Dxa0IoZmGzWaOm5st/XfQrjzcfE2PRI7wFKtLLX0jwk2YKQ/oZbzIv2HvqojUXAi6lr0I/1fpkKRR1B5RMVo+BHlecWtPcrHE1WkJoop+5X8dq99+E9RwM8rpipHjFuKN/XO6R611EyHKTKGftd5ni4IlOGImULWds2nISbsMqxsvcJUvbVKhKq43xYdoym4L3/AeZ6aGlFmMlNJb4Q16tRvfeviWXJkV4WUDsBZNjnYEYYthp/YvV+P2JlREqsDTVxufhkEBe6WBu8A0c4hzrou3eGENW/WkJ/ikzWVR7pvYBSVmN1RMZq1a8MBa3T3ouRS3DD4isIy0UJdlyNJQTKZ99RI6PulYLom1uG/ioWcJvbV9mzNp7j0KMkxJAI1UzKc6sIHS0wyowmI2akgHLG1w0KxGDGC9BpbjVwoFRG5yJKGHGaotaE5+c+CdfTBI3D1dbUy4YuqRUmhyiIQtMESCqI9sArXdmu8mv+15VPXdkvZh/uYoVcmtB5kIPDlRljfopNMYMZo/BmdEWhhHJ8hqJYtGPKhtP8OfzSMWUArSs0U7g9y31eWSHaVDvTHd1pd8pHprNW0+C5P1qmDQG0mR9rjbeO/wu87xh/cXxNvDXeqfljrJ7R3B3V69vL165LIlqgDLCQOyBy/45oo68QrWNMjIvxjnESH33Tztk5OGbt7OgPLDt3CjCJNQzvSEDs0BZIBadgF+bQZ6PWXyRiWP5sB8MGGJihjrbdbc8WIqbG+5aiOSKaFLy/WCxyoKaiRA8wLitgVvZdLv16QSKDyfS0653w4l4C5r2kEU76bsC4BmLAsGdFBuwhY2WFzR0OvxGcv32ZWlRzKcpB6uuq9UGLbbHMsVO6AKt2xim+ClffbbU4vYzLK5hc/tb3FUJGhkF99oitjpbt2Ha+y8lZAyis1fc1jHp1okO2gn4EfZXES6cYoNRlpb4hidKHHdu3mT0Kb2Zfa5u2mW9zZmFGQxtj4J9CQT6O8CYe6XukzOEhtQVovymKMU6nNnXMIu87VsshefBcFIC2LK8/hDaelRxeirTMGtzglaPwjKLj5wpHSd8rKi40zZZ7UlzLfrQj4kV5UpDpZWSI9P0A2lD+A+JBA8TEeoaxlU+CB5rclnw82vcjRC1zAQWrsgumb/pgGy5EQmG7tn8U8Fbf6yr3ULkLTCTAZrrA6IVW8HgyHe17QyEJnXRI9LMM7lPH1F2sySXJNdG+n4A/9fRAt9tt3ZZHUzdbTl3gWa6Zmq2N9f0DmOlwhx9jrIh+1aMds6yMCqPTyfTM8r63tXJ0S7gGDCr07FKOn2NfOkqCfZTwV7DTX9RmWtICIEcBp8NkfuJaou/XVY5qJoaxRUUoi/b9Dj0/pnRNPLZA+FmmeeD5+2TLtByPRgNBa9vET33vL86zVI4VA/wVJUu95GHoy+8rVo6ZkJzDJRMM1Gf4WlFirO8PtX3BeMUwy5wlSo5JYuXZR/HpYjnykCp3BOjs287jseWcIV94hu8JwfKfQCmWzTKeEINK1yDJrxhbkCO/HO2jSeW4obr5qlIC3S5MnUfB3+VjUhvoQ0B/N75ql1/4ScXb/CpClswOgUfpVBRAykiH6E3nZSJoEp5fp/JsyLHJ0oG65Ab6PW1x1py/uppZbEh+L7piBqfiIo42zDAgD6dImI9LWQOMBjZ9NKA033UplqrVmWzjwapOr397OgoeHnASUvspvYj5S/5xSpbD3GPDzJ4H35G019itQOBP4Bccyfzr6CaGvJuCLgp0vmsC6chE13lIbqiW0FgerHDFz+7JwSu/663c7lw+l+t/E75/UctTd6nLijt3aBLBKI8pmOGY5vVvI85pOa0QyhcOgWzDcrYNR0SEg7/0GgYQQ1V+/cLPKqNfGXc19vhLh7TaL4So9Sxkfzee+5ydK2TojleHtm6jVmEHzRRwPHeZytbR+pjMpXYF1UwK7WFXWmVckDldM7cptr9xKmbENsXMK/WzekYjcIdd1gKHmBOxrTGh6EpxVmTEMuTowZFqDHEUAuQ9xPfzqSv1d3S77Hh37VJ3bASMEkh8AtwWn1wzeZZnGaVM23UMEUocMxbABXEDfHEiw46SSowhZPc3dQY5J0GMNpc3zhmYvwB2v4H9vJRlEHfYHqrucpUVH9Bd3cnZE3ZCZmcJay2xwGvvWYYGu2I2KfZbS7w1MJObZqV/KB853/MJVQ0SpH+2KH9pml18xZ7LK/prt/SBrJt1pgBrqRwQPKrlWXuuKM9Ksdmi3hKrwfsySNfAN4qIFfGWk8NkT8ul8biK2dErTUf3tP5bHJXMfM8GNRtq50MVjXM+0LBnSwVJq6j6Uby+50HoLc44FnBDGKI5NISD5okRRhTAS+0ZU/OQD4cyNugQtw3sL7x1iOWg0x+Ws3YrcIwCtDBmECcwAXuaELO8gBRudhfXYRYjEKyy3LxLzhcZWZpmVK2nyiU5dtOKHZPGEudpCAdPh5WRiFncu/mhahvAxVi6bno5+mYMIHQZYKmbH0MOnDtZVvbeMBmTVhSk0gYa+GF28+M1cpQrPOVsDHrM7YGtN5+s5Sj7HSKzDIhReLz5j6sclUwJRqmEI7We3AhWePM3Kxx+gXoUcl3EeNBfQEuUJ9kAvfm7CxxGjEOmJ8frnz+oerqbP1TDMsK1UAPkkSgyl7kJyHh1UAjGub0UoyYgXNYe6vKsO6EZNTHz1lkX4NO9UbhvqY51cXPStFjxMp7kV4enIb9nRbjUZWLviuo4IYaIAUpKaRntqFYZl70x9W+drKzC/4kMjyxU6xrA1vdeWbG+S/S6UIfZ217xdHAkYraNpEhKHUv9cDcv3NtTQQ6AcQDftJUwxeoIdJFFO4U/9u6stFD5B4+GBXDb3M53sEL0ll/UxmyMeCtKWGcQnuV5Xgd4mFt+i/5aVT4VAkVeBvFS8TQFt7yHuKYcw4E6ZssOTqZkTWBjt7xf5cBJ8VGOW68Fmxyed5g74kAMynNHWBnytwprmCkeIbduVhpDfR0/p7JozNVj5QoncOxEOaml/JPyUfNhDLT5xuVljvsqubrKxlUWXltzvPVJjLcdIWgZtK8TwzO9thLi3P4Qe0u8WycUB8qfombBKBiYaaGFgaN7FjR261MLHFtbpkHbQC0hehIjvr1+x46CfuufK47qqKydEaQN0DLkKtOPpDcvv/UCxtuLJeasCrmztjRkXVZilmNdH3DrGmsbzJd+UtuLSj9q+9K/RN4lUFXmJsiaVe1C5cnI07+COMQGsiCWwP3aZVyANvQV8aF6ESVaf19tDjRaXgeorAfg9/6dlbFVOA49FFxRBMQDmOa1qEb6vwySYmbPMnxUhwz0VbiSZ/RRgLGdzC8mB/oLss4LIjkD7GSMfkZzyZPBQmUTInL/wyqWrA0cOK8K0wD5wdPBzMbxx9yw38c2cBbfJOto15Vy9rgTT8dFnMf9xmic9P93IutBiHjA1plM9QHI2/ECOPslMAP7XyMwBzQegdkKgMSBDKrQqXVpj8cZeIGWWYv0/4Oc2ay8EgC2RUg9X8/WX3MIgMyyGWjjX8pRvZR08o4LJD0y1mFB0jhLRPvnFDaOg93YPoP8QQe/EyGsgGXQR0GOgUglQlWw4XQU/vedApZJJcdyWf0KEsQgN87KlYcSJYvaaKngk9XBTpETLiRqsaBSSwakQQY+q9KDxWhxURuD5b6ESS9fdIu98RO5WD5ejJsJE/BKIaYNvFZuTfQGu8Wu+QkSC2J04Z2INdy2Av0G3gfxSnVuaqSX9kJTK2ZvG1xb0tna0kb27dIkeSGYmjKmFIoBZDOzNnlNdHAFTDaTGCMGZM7tzTMJBOogA/j1jVYXeSSiDaJ3d4jVISu5QuVskK/p8daNdpf1yFFt8HJp6xVLV3HbbDdJfNnGoS7xyBINcgW2bM3mGZzt7Z4eSoTsY3abYRk2BgFz8PNoO0hg5aqi6Ml6o/SXmGkM9pVRn5CYD9KRpEiLM2Wtu5BdDh6s2PVcCZIHJ+GsdtKnzzj8FP9WrD4XNbTBP8IlIM5j4ZxEMivJarKBvCE/x0kORnzwTnkXwCiBzAtWBkmapmfk58bApYIMjvAi94G84KXGae4l/KSfLp4ZgFGbiiVyDYIOehVLUJJCG4W0D3JgncXt9ddFB7+O9TNAvsacgceVwWpalkOLaS74t8E3gSNEuebkuK+kwEHfCBQC60WOt6A9B8suF0OQwksGG+w37JgZg7GLm3k7NTb4fwG9lhDFzoJ2Ut9Z1522fi7rzViJnwTsOPiv4LS3xmZQp6hZ1OmG4A2qVoJ6gxTdFymj8SBQ1siS7LrwDIP+OxCyAbrt09T/alzQ+nFc3ijPhz6QdN8ykJnGNsem56B3PEyQ1QH0RdmxukudXBeCqy9oCZtbnwxBXzB7+RnUmOuvpfv6YVxwvcoPSqg70IexwXgDdIdacAvAMShXJkoxdoGvBN2q/8HD4eqY30vXafvuxtWKmDavxcJGvpKvno/hmkI4PhYfS4zlx8xw3ziXNbFV3yzJ8yefgZGV3/GbWxTFfX+GVXywDzLH4HfwP0nr+lDKWuQDvSfX0X0v1PRlIsauoGnyxoJ32IX6OAU+q8g9sELeiLLy1Ry0rmoHYS/Ex30/xp6CLv3Al71VvZEWEzOkxs5w5Q/onDyCjREYF/RKkDHlJo2RfW+Co4UoKayS1QZzd731mb3nAEu37MWS4AuBTffvhvkItpDipUnMcj51fpP97vnmBNB5g04B6N7/OvoP9CAl0vKSMXXN1PUvzUBrKch3DOdvdljWgbYq5pc4ZlZ5vmod5sBnML44luM5YSfr8h2g3e4h1xGA+Pw6Wq8d2IJ+I/BouJQtZVF/2Ld8y7VcW+x2B/wM1bQD7cLC8mLoiTDF2n0DyQUStpv3H0OO7eW574VhjMVBe8O+7QIBx7C/HTkcXPklYr6dQP+z9tEpA/wc4wmum1nHK0S0A4eZ6BStgrXPQ4beaftT3AxNnWf5fjNpbrJfGTvwVYkHXmb26FSnMWq28k7T36FWrxFxz4cHHtXKORT6GeS+dKX5wNNYX9eAuMQE0PdwVFYjK3TgLyHq0J1D3ZZtjVr2SLez0zng2ECWM+oTP8IOfIcD5BgdIpYOueb8CHOYMwrvVqfT8X0TrPHAdytylFfPZ6ULk0uAgAZg8h+YQXRR2bkA6K7sccHnFkTBGvbIgXcXV78+Wgk78EuIJYFOK3TpZ0EOfIBoBksd20MsnsInH3siPzGs5dzetpDXLNSuKhnMerKdPBTe3l6Ro3Kklo1ZoZNwVey7/Ygg7cPQqD0v80TrEn7Obz//cWs4HXCPehIlq6dn2m+fx9EaAdwXhglX9zPRZy9p42BNjMXWdFntaS/qbpt43836S6IH66qIf8UsIpu2WQemMn5WGc7BJp3ow6Oq7jlcrn7Ced6mBb2QSYyxg62XrtAs8ZZadTILV6toB69eXC8fDT7CcU0li1L/Vf7tOacyKeDAeSsAjfHFHBm6wHEDeBiZA8xx9JNb+E6gEzwWj8XhtTxBDm7DSCl9EOV+2t/s5908OMnqToSD/VU5q9XNtT7eDatycJfbaiskVx4+u1z5EiUNrkUfPLCoqgBouaIR1QK0MQrKXRObUbFyg73F3mnvNE+YEhWacTsxdrBYw0E2hNgXXEuWHEAJfvAZQhbXZmIcJa+R9F3VF6WpjtKZyxfbLCGHlslVMcAPAeCUtNgsdpo7jfGaNfFD18cox7UVAjEbouSWIA/o8cmavQiHNiuEIrFDNl3YUsrzvF58tRGnrclfbdQObQGty3Xni3DcyD5b+oKdc8Zr0PihrZVIeJEnJtPW5smdyVz0KfguCc6Hdiygi1CO7XB5bOVvuHfjkNwLgdh6DpD1pz/YTPK+C+AVsj1wH5g33JFCPa2C6AW9LUk5WF+piLslJhUav6M1Jlfu0X4gr7CAw+krjTuNGMGRg96ZIoDuIAoFEVrH6sGXcWtmUkzibg8dsgim3Tm4UA9YqGpUCbV+577a3UOX8kiO/aqmAnHPaXGNAZU3AuHumqwF3uVOaWOVK5W9gqZ4SljTS8gaMkPuPIYoOLDE3tTMVsu+9caZ/faEw9JM5znx9W1RT7vzdeWlVN40H4ryrpWOoFKBv/PHqtKnan3xGi7JgxxvEbUCVABsXGyfFNPlFaGxdWObx8QIIXdtVnlWE4nQCHuwuHQS7HFh7mOF5K6snNdSJ5At8rrJyj6026KqhnLXc4SkpJUfhdiWX56E8dPZWax2Spy4fPldf08sIePpowHAxPI+jhkvRXRusLaA0rt+BZLKfSqepTgaAVPOWGo1uw20/qWbCG15NWEn8g/ntwOtBGrOv7uwM4OxL/kQv5wY2JRnbSt1sXq5n+IdpjCHbmr8S38gpCVI0AR9FPCKTXEnjiHO6S1/YaQNvfn56FV3LxVyLwyxHipZVk/IiNqXUW4F2rh7swYaBgt8eUxkrW0vxQtxyD7eeVmXKGL9Kc7vLsJdwoRIWA8H2+l2wJYrg2bjnDBOrTda9TSMy93/G3uLtj7m2IWMaMQVVP+su1Y08/VO6pEIuftsBHzbKsAeHrkxtBAzhsb4ufHmO9btMDSjntIvfwZmtnmVoYvrwi4x5SYA/XDcS6UR4vi2XbDvuZFUa+Xl9Yimmeq2J0vc4zDmrOmc6SSd5MEgY2fs++1OE4h38i6zy3587J7/ApjCYRBgTRgFxBdJy5w8PcmK4DlZPW3QvvKoWivQiG23+TGuOz3niKitf37lO4REgjnMASTefBCPefDpxTXFs/FsnC7/alRy4O8Skz4YVHKANWJG4G65e5sq1eKOAKvFRxft7MNZea9JFq141Z4hKzQ9fu+nP7ouVj7XR7SIRsJ7P1vZydlzDncPqCOeccLjfod790TJUCDXfe0vTtzGyCXxX7B7D2DWWSq9yL7N/2KyZJ2afDH5rehflj5kj7EIi5Qi7L4Cl7X2keFsIVvYRrP2CG7No0gjNAsY5r4fcFn7qu47sWhlpwnuNSHkvp/U1voiC6tJ1f0o972NKycYd3hxXtZfUq4lqv9DG7+trmdeelaf7isB2ApYgRXCAoOsc02htdAaOAW/gL/hP1+7jJRGy/VGVW1smjV5z6zCKPj+WlMl2lbRjnpjHQz79rV3ZYVxeMRWq+JqZSshkZduZ0GdQ+CiIqUAQQ/k+Fv9/eF+bUoztOYLW+EoEoQN3S0x/zAvxJgebh3fP74/nBqHYAmfm+Opeo0OfS/CiD9bbAnRHu7hb07kp3Zt7mU5fg/PTy17iRTuvwH1Ud3RW6kapyhWjNHT3f8mA4ucFfwUnwqej+kbxA1G3sibRQmC+XQjuX+WeWu8WY9DZjhH4xCTN5/KT/UaJ/R4OWbff1G2gZI6QRqitrOlmG/PZ09MAbzjfCDmHTlSrZ6jfsjCPqfKXqcjR2vr6yknIqo1KJUVHHlacTj6eIJCryDnOm04rX6KgZ+SY3vkhws7VAPc/lzJLoA8ZXlH/lHubRUjAIap3AfSHKyn6+kK+h7N0AjE2AfWoSV3jDjFh7FYDygjDThI7gPBl8vFA9eI8v9y9xDOE1mvXUKX0tXmWYgrD3RWOBZZstyFRQUFb/mAV+Hg5DKQvOW0WolcWI9MPvC0sNqBw5P2XH2rWit6uweeq94F9fbsOS7AF9bg+uEHFur8gcJkA0zug17Q6fBJ9EoTIi92t2N1AvHWTrqTnlD1DUCuwxdxL4NcGbA6MGPlSaw/0ir6HPlzVbNP0e3hBYhDkBnZgUEMQtfQGduCuT/yAqJgjNiOXyryZ0QhY39oZ8yIeQV/x7TtyNjIf8ZYi1igk38oP2X4hVPZQ5q5xj5nO4WYNvK3WMUQlrF3+0zJ4reunYG7OFaa6GtyM4AuiDZyWsoBXusmHoBV4n6NIGpNE5HkZz1rAOT4MaJPwQxup0sOL6zVLDIHgIUs+OSR/6UiSUtoixJ4a1w2mQvAMuiV9CzNQL9HfnrpXTLJC9HtYAmrAR9k4DzyTxWOLv7/AtzblTE+DHA1cLV2VrPwLv+M9Q8h1oaOVYIsYG1ojQMsLJLi6jhEj+WUjPySC7m7zeg69b5oxFWVwxdObQPHcIV4R0n6G5Q0FUB+LwApa2LCcue4VVwSrjFB62NLtNHLsQ6DOWYXvRjEiU62BRfz2/JLgysBY3TakYbR9RAwsa9aL3kv1Pk60TX8PuT92vBG+xU4avboDRhVt4reoGhwI4R3Y5gXmMPs9ff7S6mmjfaS8j6FbCI30ZXH3VRd+a58buK28t7A0bvV/nqczbgH6aM+01sCOSHrOKMJzZLroWRFKS5ry14ZF3pLP8Ixm+TKKyuf7DVUMK6GEcNfTLiA6v212g/DCK5xEVYrg5rZHijQsLPO/OGIRbIj2Wx7lozA9+zhESub7cra7UdjxBoSjugJHTJEnCL01DiC/Z3AnQk3BSfp0Ssi5H7SedVN453x++Od8Z438dx1RddEz5ku1+En+dFfq13zi59cqP029onaXSjVeFjlfMhVqy71QtYlSF0JMmlxdegAKIZ/Jpn10E8r6zJqN1IMfGHFD6hszf8cI3XyGQsHV3AhG8Mq/UKeBbbt70J00vJTxCarpkX7bew58FQSYZy+lhmgU/9QtbJV8XRLCfOTrin+LlkfbSD+tzFZI/zDsC4eS6zk4F/sE7IGW8k8/dcYaPRqkDQJw/R3QX25lQZ/k/taOgqz4bGjlVVfFesxMsN3gBBrvCVe9PBm9tgjuM8J/+0Ay2kJsuxYCVdhesmTpZWcz6y66rHvVSok1T1I8WK8KCs6Y+mx6ZHHvi9kvfBDWicx3RZjp/GUxHS8iPl8YvnXiVaDSmqPFXRx7HZDzAtjZOTVMfMI4M0j318q+ZFP+e9jz1XyBozufwire+gTgEPx12NTtRyz5RyTT67kqyEjxJ0ZxwB9gqwlLtfBZmW+qpDkSm21xuF+x/4GsyTuxYKI0DC6y9p1ZU2Ag8c79nIlw4lwbfl5yAkwm+PFxCRIMbkk2RA99vfEFLiFDneUQBurZmIC+UGOH6yq18DjHntHI1myNjAopZede8fQjbXndHlsNdIUMcyxdyF7xdqqh3WUd3CvDJhoireKTa7wl9AGeuwXGsMcjJNlAfYWMl+16lbVx28IuTHAnGlJifgzfotc/cTcpRVy+7UljR37HSHbZEYEHOSXgcqvcMeeObkBsmQaPXa+fBeBu1LeZ5j/SJ2K1YBi6FWMHPsD7j7Gqj+0Yf0yVHfA99WQuWOWdOwiAV+ICJ6IJeGsxic4ZvrFxjBhJm0OHveJZtx9alt5Lx/uZF/w80jgK7kwXcPfTse0J0wy3DGN8qm1ohbcSyU3oBr/KcN20JPaE5vUDlXwsu15PIqdMiLHAKU0Q+Z1lD5hRyBbSAX1dsKZmUzxdQ1o18qitYGG5GH6xH9cvG+tmvWvJ80E12+feIN4w952yOV20AfPxxKxxC2J3vO9tNe8JX5W7jF64neyL0O2v90dVtWq6N6S6yPt9WdgJJ74PXGHXdvdnrPfGt4NHLv5W7fkXHyN7x0/G9eWH799oXKKT0ogSiot3sV6/G6ZDU8GkxmeYxPROQ42Zl3pvUd6occcvNPxB2FqmaMG+jKwX2PeEIZjjprg9eOlVraDjR1/CKOYEHOhRVz/BA01XBlY4866rpS7MXr8hCApiMdzEJ9d8nQ4J2fMlaX3WG/7qtNYdjz+JEqR4hdY8wcW6Xt1PH8h3/jWFfn3831vxe14Pn76+CnwY1gzf5l4rRNxP3xZVtCfwXqRzgxII49/V83bxgBXtWdtXn5eCJ8VMiHjJeT4/yCydLVK7oZ8X60el2NPmeMMAbvDoEdgPsDc97AKtEo+/1LmeAug2NbG6Tju7A3ep3E/7sZF3E34K2mZ421oQ2ab0n+ciTm481z5mDLHP8rKBNYEuMbfk76+XJFiZY7/Q4oC/B70BVDJLK7ioBeUtcAyx8+wt/C7RyYj4vfl1Rv1zJApkKNIlsDswZmGT7X9vgR6NGX9jcbLkhbrsDofhzlP0RcGahcb7jdLrClzcNkX0EPEjh6a/U7MvPwQn4oZl4PMpiU5mqQcwAMz23kfK2flJ1cqvS2OEn6jb7xsePT5ZRPn2k3W5m962fBbABe45Dhy/IoT1j76PAGsFjfnzwH00Dv0lJ7alDI7RArmexFXzV8eeb7OqDfmfwUA0ujQb9Of0zuAIyWQ58SPLs2bF1eoCTnxeuWZRLR/zGLVW3FJjh9X16jVenWVB9+jwcSzqN+tYO2Z4L8Z5dVRwJhVvz4h62VbeGrEEkPmC05q5EOM15AhrmcbfWOEkKdWI87ewluCDL+f/xV4uovlFayKP33qWhzMzw6nEpnwSOL54Rb+4XAzbwaE2Mo/TUyQ7KlR0Id8QJF5dRCEAIkQ+YwZoIt6iB2MPPUbQcC+qFWwCv3nrUKmkC3YBafgwjkjceFTvy1zLNrjWrvL9anzQq4zV/+vnhXHN7YTcn/gEBdoX+hCcOk0O407jJxu65ZcwP2GS8gDpS6WY32lQTjeVOqyu5w70jmR5Vl/WzRLvrGfkCHLsdzJXj7Idn7gwOebgkNWr5t1bDtjW943niHiwcD2Hfem0MUnOOl2WQU7JPpCVc57mqh9ZaNhRvvTr0bIlYfVc7BlJAq+4+nBypOxtFzRqM35EBucvJ+QCETawJKrlkaFrrRnXMuPANY++QAgthCfOcoEj0mUkjK2Gw8bdTaHaJqB+HKyQMiHIW7MTkEbc0azsV4+W5KyAdz5z9GsdvIE1rVdsdfqDXrpvBGBVnYi2QWX+RvoK9rJk4S0w1i3C3243Sb5+TwDajNN2xzbTXogepz8U5gv4SjPCD58la3n8/B/Iq/nR/PPm7rRntXH/nhq2cz7extfzeX7TucO7XpraD/bumJ6i/2DQ+xMnXPtDm59820iQnPc+InxX8WTIRitgLd7lTvjav63/BehL8+KKNkMemkvoytC1jvNJtix09yaqv/U7RvG5uVTzxpZViYVbdRv6jzP5GPQcvcbWXjeVO6isAgiYzJfhwwMd94sPK9VflKWMOmH5xs+/snphvKeNeC4ovp7FOjST8DxyX+LQ90JOJrwl2XTWD+SEk+rSgYhlfP/B80gBhM=
ja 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
GLYPHEOF
}

if [ -z "${MS_LIB_ONLY:-}" ]; then
   ms_main "$@"
   exit $?
fi
