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
#   - five languages (Italian, English, Spanish, French, German): asked with
#     flags the first time, changed later from the main menu (item L)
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
#   insertcoin_mame_storage.sh               interactive menu
#   insertcoin_mame_storage.sh --download    download missing ROMs (no menu)
#   insertcoin_mame_storage.sh --verify [--full]  verify ROMs already present
#                                            (--full also re-reads unchanged ROMs)
#   insertcoin_mame_storage.sh --history     operation history and errors
#   insertcoin_mame_storage.sh --insertcoin  Insert-Coin setup menu (setup.ini) and update
#   insertcoin_mame_storage.sh --ic-update   Insert-Coin update without menu (run.sh + ROMs)
#   insertcoin_mame_storage.sh --ic-install  install / update only the Insert-Coin files (official list)
#   insertcoin_mame_storage.sh --neogeo | --gnw   Neo Geo ROMs / Game & Watch (SD or USB)
#   insertcoin_mame_storage.sh --crt         CRT settings (VGA output of menu and scripts)
#   insertcoin_mame_storage.sh --crt-off     emergency: remove the CRT settings from MiSTer.ini
#   insertcoin_mame_storage.sh --files       "Gestione risorse": file manager SD / USB (mouse)
#   insertcoin_mame_storage.sh --edit FILE   DOS style text editor (keeps line endings, .bak)
#   insertcoin_mame_storage.sh --language [it|en|es|fr|de]   choose the language
#                                            (MS_LANG=en in the environment: this run only)
#   insertcoin_mame_storage.sh --db-status   ROM database summary
#   insertcoin_mame_storage.sh --duplicates [--yes]  report (and remove) duplicates
#   insertcoin_mame_storage.sh --check-mra   check .mra -> ROM resolution
#   insertcoin_mame_storage.sh --print-mame-dir   folder MiSTer actually uses
#   insertcoin_mame_storage.sh --print-dest       configured destination folder
#   MS_LIB_ONLY=1 source insertcoin_mame_storage.sh   load functions only
# =============================================================================

MS_VERSION="1.7.0"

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
# =============================================================================
MS_LANGS="it en es fr de"
declare -A MS_TR=()
MS_LANG_ON=it
export MS_LANG_FILE=""       # the same texts for the python parts

ms_lang_valid() { case "$1" in it|en|es|fr|de) return 0 ;; *) return 1 ;; esac; }

ms_lang_name() {
   case "$1" in en) echo "English" ;; es) echo "Espanol" ;; fr) echo "Francais" ;; de) echo "Deutsch" ;; *) echo "Italiano" ;; esac
}

ms_lang_load() {  # loads the table of the language in use (MS_LANG, else the setting, else Italian)
   local l="${MS_LANG:-$MS_CFG_LANG}" rows=() i f
   ms_lang_valid "$l" || l=it
   [ "$l" != "$MS_LANG_ON" ] || return 0
   MS_TR=(); MS_LANG_ON="$l"; MS_LANG_FILE=""
   [ "$l" != it ] || return 0
   mapfile -t rows < <(ms_lang_table | awk -v l="$l: " '
      substr($0, 1, 4) == "it: " { k = substr($0, 5); next }
      substr($0, 1, 4) == l && k != "" { print k; print substr($0, 5) }')
   for (( i = 0; i + 1 < ${#rows[@]}; i += 2 )); do MS_TR["${rows[i]}"]="${rows[i+1]}"; done
   f="$MS_WORK/ui/lang_$l.tsv"
   mkdir -p "$MS_WORK/ui" 2>/dev/null
   for (( i = 0; i + 1 < ${#rows[@]}; i += 2 )); do printf '%s\t%s\n' "${rows[i]}" "${rows[i+1]}"; done 2>/dev/null > "$f.tmp.$$"
   if cmp -s "$f.tmp.$$" "$f"; then rm -f -- "$f.tmp.$$"; else mv -f -- "$f.tmp.$$" "$f" 2>/dev/null; fi
   [ ! -s "$f" ] || MS_LANG_FILE="$f"
   return 0
}

ms_tv() {  # text [value...] -> MS_T ; no sub-process, for the loops
   local t="$1" out="" head n
   [ -z "$t" ] || t="${MS_TR[$t]:-$t}"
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

ms_t() { local MS_T; ms_tv "$@"; printf '%s\n' "$MS_T"; }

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
   local colour="$1" MS_T; shift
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
   local pct="${1:-0}" MS_T
   shift
   ms_tv "$@"
   MS_PG_PCT="$pct"; MS_PG_TXT="$MS_T"
   [ "$pct" -lt 0 ] 2>/dev/null && pct=0
   [ "$pct" -gt 100 ] 2>/dev/null && pct=100
   if [ "${MS_GAUGE:-0}" = 1 ]; then
      printf 'XXX\n%d\n%s\nXXX\n' "$pct" "$MS_T" >&5 2>/dev/null
   elif [ -t 2 ]; then
      printf '\r[%3d%%] %-66.66s' "$pct" "${MS_T//\\n/ - }" >&2
   fi
   return 0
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
      echo ";   /media/fat/Scripts/insertcoin_mame_storage.sh)"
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
      while IFS=$'\t' read -r d op x; do ms_hist_op "$op"; printf '%s  %-12s %s\n' "$d" "$MS_T" "$x"; done
}

ms_hist_errors() {  # -> error events, newest first
   local d op x MS_T
   [ -s "$MS_HIST" ] || { ms_t "Storico vuoto."; return 0; }
   awk -F'\t' '$3 == "ERRORE" { print $1 "\t" $2 "\t" $4 ": " $5 }' "$MS_HIST" | tail -n 300 | ms_tac |
      while IFS=$'\t' read -r d op x; do ms_hist_op "$op"; printf '%s  %-12s %s\n' "$d" "$MS_T" "$x"; done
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
   read -r -t "$MS_CRT_TEST" -p "$(ms_t "Si vede bene? Scrivi s e INVIO entro {1} secondi per tenerla:" "$MS_CRT_TEST") " a || return 1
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
    need = sum(1 + len(n) + len(label) for n, label in keys)
    spare = max(0, cols - need)
    rects = []
    x = 0
    for i, (n, label) in enumerate(keys):
        w = 1 + len(n) + len(label) + spare // len(keys) + (1 if i < spare % len(keys) else 0)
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
        else:
            start += ESC + "[?1000h" + ESC + "[?1002h" + ESC + "[?1006h"
        self.write(start)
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
            s = s[:max(0, maxw)]
        row = self.buf[y]
        for i, ch in enumerate(s):
            xx = x + i
            if 0 <= xx < self.cols:
                if ch < " " or ch == "\x7f":
                    ch = " "
                row[xx] = (ch, a)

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
            t = " " + title[:w - 6] + " "
            self.put(x + (w - len(t)) // 2, y, t, A_TITLE)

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
        if self.owner is not None and not self.owner.mine():
            self.mouse_seen = False          # another window has the mouse now
        if self.mouse_seen and 0 <= self.my < self.rows and 0 <= self.mx < self.cols:
            ch, _ = rows[self.my][self.mx]
            rows[self.my][self.mx] = (ch, A_CUR)
        rows = [tuple(r) for r in rows]
        out = []
        for y, row in enumerate(rows):
            if self.prev is not None and self.prev[y] == row:
                continue
            out.append(ESC + "[%d;1H" % (y + 1))
            cur = None
            for ch, a in row:
                if a != cur:
                    out.append(self.sgr(a))
                    cur = a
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

    def resized(self):
        r, c = self.size()
        if (r, c) != (self.rows, self.cols):
            self.rows, self.cols = r, c
            self.prev = None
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


def wrap(text, width):
    out = []
    for para in fix_text(text).split("\n"):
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


class Buttons:
    def __init__(self, labels):
        self.labels = labels           # [(label, code)]
        self.sel = 0
        self.rects = []

    def draw(self, ui, x, y, w, focus=True):
        n = len(self.labels)
        bw = [len(l) + 4 for l, _ in self.labels]
        gap = max(2, (w - sum(bw)) // (n + 1))
        tot = sum(bw) + gap * (n - 1)
        xx = x + max(0, (w - tot) // 2)
        self.rects = []
        for i, (l, code) in enumerate(self.labels):
            on = focus and i == self.sel
            a = A_BTN_ON if on else A_BTN
            ui.put(xx, y, "<" + " " + l + " " + ">", a)
            ui.put(xx + 2, y, l[:1], A_BTN_KEY_ON if on else A_BTN_KEY)
            self.rects.append((xx, y, bw[i], code))
            xx += bw[i] + gap

    def hit(self, x, y):
        for i, (bx, by, bw, code) in enumerate(self.rects):
            if y == by and bx <= x < bx + bw:
                return i
        return -1

    def hotkey(self, ch):
        for i, (l, _) in enumerate(self.labels):
            if l[:1].lower() == ch.lower():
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
            self.btn = Buttons([(opts.get("yes-label", _t("Si") if ui.ascii or TEXTS else "S\u00ec"), 0), (opts.get("no-label", _t("No")), 1)])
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
        tagw = max([len(it[0]) for it in self.items] + [1])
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
                ui.put(x + 4, ya, tag.ljust(tagw), A_TAG_ON if cur and self.focus == 0 else A_TAG)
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
# characters of the console font. One letter = one cell.
FLAG_COLOURS = {"G": 2, "W": 9, "R": 1, "B": 4, "K": 0, "Y": 10}
BIG_FLAG_W, BIG_FLAG_H, SMALL_FLAG_W = 18, 6, 9
BIG_FLAGS = {
    "it": ["GGGGGGWWWWWWRRRRRR"] * 6,
    "en": ["WWBBBBWRRRRWBBBBWW",
           "BBWWBBWRRRRWBBWWBB",
           "RRRRRRRRRRRRRRRRRR",
           "RRRRRRRRRRRRRRRRRR",
           "BBWWBBWRRRRWBBWWBB",
           "WWBBBBWRRRRWBBBBWW"],
    "es": ["RRRRRRRRRRRRRRRRRR"] + ["YYYYYYYYYYYYYYYYYY"] * 4 + ["RRRRRRRRRRRRRRRRRR"],
    "fr": ["BBBBBBWWWWWWRRRRRR"] * 6,
    "de": ["KKKKKKKKKKKKKKKKKK"] * 2 + ["RRRRRRRRRRRRRRRRRR"] * 2 + ["YYYYYYYYYYYYYYYYYY"] * 2,
}
SMALL_FLAGS = {
    "it": ["GGGWWWRRR"] * 3,
    "en": ["WBBWRWBBW", "RRRRRRRRR", "WBBWRWBBW"],
    "es": ["RRRRRRRRR", "YYYYYYYYY", "RRRRRRRRR"],
    "fr": ["BBBWWWRRR"] * 3,
    "de": ["KKKKKKKKK", "RRRRRRRRR", "YYYYYYYYY"],
}


def draw_flag(ui, x, y, rows):
    for j, row in enumerate(rows):
        for i, c in enumerate(row):
            ui.put(x + i, y + j, " ", (0, FLAG_COLOURS[c], False))


class LangMenu(Base):
    """--langmenu: one big flag for each language, three in a row.
    Arrows / number / first letter + Enter, or a click on the flag."""

    CW, CH = BIG_FLAG_W + 4, BIG_FLAG_H + 2         # one flag with its frame

    def __init__(self, ui, opts, text, items):
        Base.__init__(self, ui, opts, text, 24, 76)
        self.items = items              # [(code, name)]
        self.sel = 0
        for i, it in enumerate(items):
            if it[0] == opts.get("default-item"):
                self.sel = i
        self.btn = Buttons([("OK", 0)])
        self.rects = []

    @classmethod
    def fits(cls, ui, items, text):
        rows = (len(items) + 2) // 3
        return (ui.cols >= 3 * cls.CW + 6 and ui.rows >= rows * cls.CH + len(wrap(text, 72)) + 5
                and all(it[0] in BIG_FLAGS for it in items))

    def need(self, w):
        return (len(self.items) + 2) // 3 * self.CH + len(wrap(self.text, w - 4)) + 4

    def draw(self):
        ui = self.ui
        x, y, w, h = self.geom()
        ui.window(x, y, w, h, self.title)
        lines = wrap(self.text, w - 4)
        for i, l in enumerate(lines):
            ui.put(x + (w - len(l)) // 2, y + 1 + i, l, A_WIN)
        self.rects = []
        y0 = y + 1 + len(lines)
        for i, (code, name) in enumerate(self.items):
            line, col = divmod(i, 3)
            n = min(3, len(self.items) - line * 3)
            gap = 2
            fx = x + (w - (n * self.CW + (n - 1) * gap)) // 2 + col * (self.CW + gap)
            fy = y0 + line * self.CH
            on = i == self.sel
            if on:                                  # solid frame: seen well also on a CRT
                ui.fill(fx, fy, self.CW, self.CH, A_BTN_ON)
            draw_flag(ui, fx + 2, fy + 1, BIG_FLAGS[code])
            lab = " %d %s " % (i + 1, name)
            ui.put(fx + (self.CW - len(lab)) // 2, fy + self.CH - 1, lab, A_BTN_ON if on else A_ITEM)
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
            elif k == "up" and self.sel >= 3:
                self.sel -= 3
            elif k == "down" and self.sel // 3 < (n - 1) // 3:
                self.sel = min(n - 1, self.sel + 3)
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
            ui.put(x + 2, y + 1 + i, l[self.left:self.left + w - 4], A_WIN)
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
            ui.put(fx, fyy, shown[off:off + fl].ljust(fl), a)
            if on:
                cx = fx + min(len(shown), f["pos"]) - off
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
from msui import Quit, MsgBox, ListBox, Form, TextBox, Buttons, wrap, _t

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
        f = [{"label": label, "ly": 1, "lx": 1, "val": value, "iy": 1, "ix": len(label) + 2,
              "flen": 62 - len(label), "ilen": maxlen, "type": 0}]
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
        ui.put(19, 0, _t("tasto destro = menu   doppio clic = apri   Tab = pannello"), A_TOP, cols - 20)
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
        if len(t) > w - 4:
            t = " ..." + t[-(w - 8):]
        ui.put(x + 2, y, t, A_PANEL_SEL if active else A_PANEL_HDR, w - 4)
        inner = w - 2
        sizew, datew = 7, 8
        namew = inner - sizew - datew - 3
        ui.put(x + 1, y + 1, _t(" Nome").ljust(namew + 1) + _t("Dimens.").rjust(sizew) + _t("  Data").ljust(datew + 2), A_PANEL_HDR, inner)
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
            if len(name) > namew:
                name = name[:namew - 1] + "~"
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
            items.append((str(i + 1), _t("%-10s %-14s %-6s libero %s") % (label, root, fs or "?", human(fr) if fr >= 0 else "?")))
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
from msui import Quit, MsgBox, Form, Buttons, _t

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
        f = [{"label": label, "ly": 1, "lx": 1, "val": value, "iy": 1, "ix": len(label) + 2,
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
            c = (c // TAB + 1) * TAB if ch == "\t" else c + 1
        return c

    def cidx(self, text, col):
        """character index at display column col"""
        c = 0
        for i, ch in enumerate(text):
            nc = (c // TAB + 1) * TAB if ch == "\t" else c + 1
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
        ui.put(0, 0, title[:cols - 2], A_ED_TOPHI)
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
                w = (col // TAB + 1) * TAB - col if ch == "\t" else 1
                for k in range(w):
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
            ui.put(max(0, cols - len(m) - 1), 0, m, A_ED_TOPHI, cols)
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
   return 0
}

ms_ui_run() {  # msui arguments... (dialog compatible)
   local asc="${MS_UI_ASCII:-}"
   if [ -z "$asc" ]; then
      case "${MS_CFG_UI_BORDERS:-auto}" in ascii) asc=1 ;; lines) asc=0 ;; esac
   fi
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
   text="Scegli la lingua - Choose your language\nElige el idioma - Choisis la langue - Sprache waehlen"
   for l in $MS_LANGS; do args+=("$l" "$(ms_lang_name "$l")"); done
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
   else echo; echo "== $1 =="; echo -e "$2"; read -r -p "$(ms_t "Premi INVIO per continuare...")" _; fi
}

ms_ui_yesno() {
   if ms_have_dialog; then dialog --title "$1" --yesno "$2" 20 74
   else
      local a; echo; echo "== $1 =="; echo -e "$2"
      read -r -p "$(ms_t "Confermi? [s/N]") " a
      case "$a" in [sSyYoOjJ]*) return 0 ;; *) return 1 ;; esac
   fi
}

ms_ui_text() {  # title file
   if ms_have_dialog; then
      expand -t 8 -- "$2" 2>/dev/null | fold -s -w 72 > "$MS_WORK/.view72" 2>/dev/null || cp -- "$2" "$MS_WORK/.view72"
      dialog --title "$1" --textbox "$MS_WORK/.view72" 22 76; rm -f -- "$MS_WORK/.view72"
   else echo; echo "== $1 =="; cat "$2"; read -r -p "$(ms_t "Premi INVIO per continuare...")" _; fi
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
   read -r -p "$(ms_t "Scelta (INVIO = annulla):") " a
   [ -n "$a" ] || return 1
   if [ "$short" = 1 ]; then
      for t in "${tags[@]}"; do [ "$t" = "$a" ] && { echo "$t"; return 0; }; done
      return 1
   fi
   case "$a" in *[!0-9]*) return 1 ;; esac
   [ "$a" -ge 1 ] && [ "$a" -le "${#tags[@]}" ] || return 1
   echo "${tags[$((a - 1))]}"
}

ms_pause() { echo; read -r -p "$(ms_t "Premi INVIO per tornare al menu...")" _; }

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
         read -r -p "$(ms_t "Numero da cambiare, S = salva, INVIO = annulla:") " a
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
   if ms_have_dialog; then read -r -t 15 -p "$(ms_t "Premi INVIO per continuare (prosegue da solo fra 15 s)...")" _; echo; fi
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
                        elif ms_lang_valid "$2"; then ms_lang_set "$2"; ms_t "Lingua: {1}" "$(ms_lang_name "$2")"
                        else ms_t "Lingua non valida: {1} (it, en, es, fr, de)" "$2"; return 2; fi ;;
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
# "\\n" = new line, {1} {2} or %s %d = values. Plain ASCII only: the letters of
# every language must be readable with any console font of the MiSTer.
ms_lang_table() {
   cat <<'LANGEOF'
it: {1} di {2}
en: {1} of {2}
es: {1} de {2}
fr: {1} sur {2}
de: {1} von {2}

it: {1}\nfile in corso: {2}
en: {1}\ncurrent file: {2}
es: {1}\narchivo actual: {2}
fr: {1}\nfichier en cours : {2}
de: {1}\naktuelle Datei: {2}

it: ATTENZIONE: {1} ({2}) non e' collegato/montato.
en: WARNING: {1} ({2}) is not connected/mounted.
es: ATENCION: {1} ({2}) no esta conectado/montado.
fr: ATTENTION : {1} ({2}) n'est pas connecte/monte.
de: ACHTUNG: {1} ({2}) ist nicht angeschlossen/eingebunden.

it: ATTENZIONE: MiSTer cerca le ROM solo su usb0..usb{1}: {2} viene ignorato.
en: WARNING: MiSTer looks for ROMs only on usb0..usb{1}: {2} is ignored.
es: ATENCION: MiSTer busca las ROM solo en usb0..usb{1}: {2} se ignora.
fr: ATTENTION : MiSTer cherche les ROM seulement sur usb0..usb{1} : {2} est ignore.
de: ACHTUNG: MiSTer sucht ROMs nur auf usb0..usb{1}: {2} wird ignoriert.

it: ATTENZIONE: MiSTer usa {1} (ha priorita') e NON {2}.
en: WARNING: MiSTer uses {1} (it has priority) and NOT {2}.
es: ATENCION: MiSTer usa {1} (tiene prioridad) y NO {2}.
fr: ATTENTION : MiSTer utilise {1} (prioritaire) et NON {2}.
de: ACHTUNG: MiSTer benutzt {1} (hat Vorrang) und NICHT {2}.

it:   Usa 'Migra cartella games/mame' per spostare tutto nella destinazione.
en:   Use 'Move the games/mame folder' to move everything to the destination.
es:   Usa 'Mover la carpeta games/mame' para llevar todo al destino.
fr:   Utilisez 'Deplacer le dossier games/mame' pour tout mettre dans la destination.
de:   Mit 'Ordner games/mame verschieben' alles an das Ziel bringen.

it: Nota: {1} non esiste ancora (verra' creata). Ora MiSTer usa {2}.
en: Note: {1} does not exist yet (it will be created). MiSTer now uses {2}.
es: Nota: {1} no existe todavia (se creara). Ahora MiSTer usa {2}.
fr: Note : {1} n'existe pas encore (il sera cree). MiSTer utilise maintenant {2}.
de: Hinweis: {1} gibt es noch nicht (wird angelegt). MiSTer benutzt jetzt {2}.

it: Nota: {1} e {2} sono lo stesso disco ({3}) montato due volte: viene contato una volta sola.
en: Note: {1} and {2} are the same disk ({3}) mounted twice: it is counted only once.
es: Nota: {1} y {2} son el mismo disco ({3}) montado dos veces: se cuenta una sola vez.
fr: Note : {1} et {2} sont le meme disque ({3}) monte deux fois : il est compte une seule fois.
de: Hinweis: {1} und {2} sind dieselbe Disk ({3}), zweimal eingebunden: sie wird nur einmal gezaehlt.

it: Nota: {1} file in {2} NON sono usati da MiSTer (voce 6 per spostarli o eliminarli).
en: Note: {1} files in {2} are NOT used by MiSTer (item 6 moves or deletes them).
es: Nota: {1} archivos en {2} NO los usa MiSTer (opcion 6 para moverlos o borrarlos).
fr: Note : {1} fichiers dans {2} ne sont PAS utilises par MiSTer (option 6 pour les deplacer ou les effacer).
de: Hinweis: {1} Dateien in {2} werden von MiSTer NICHT benutzt (Punkt 6: verschieben oder loeschen).

it: python non disponibile
en: python not available
es: python no disponible
fr: python non disponible
de: python nicht verfuegbar

it: archivio zip danneggiato
en: damaged zip archive
es: archivo zip estropeado
fr: archive zip endommagee
de: beschaedigtes zip-Archiv

it: zip integro con tutti i CRC richiesti dagli MRA (%d/%d)
en: good zip with every CRC the MRAs ask for (%d/%d)
es: zip correcto con todos los CRC que piden los MRA (%d/%d)
fr: zip correct avec tous les CRC demandes par les MRA (%d/%d)
de: zip in Ordnung, mit allen von den MRAs verlangten CRCs (%d/%d)

it: zip integro e piu grande della copia archive.org (merge)
en: good zip, bigger than the archive.org copy (merged)
es: zip correcto y mas grande que la copia de archive.org (merge)
fr: zip correct et plus grand que la copie archive.org (merge)
de: zip in Ordnung und groesser als die Kopie von archive.org (Merge)

it: zip integro ma mancano CRC richiesti dagli MRA (%d/%d)
en: good zip, but CRCs the MRAs ask for are missing (%d/%d)
es: zip correcto pero faltan CRC que piden los MRA (%d/%d)
fr: zip correct mais il manque des CRC demandes par les MRA (%d/%d)
de: zip in Ordnung, aber es fehlen von den MRAs verlangte CRCs (%d/%d)

it: zip integro ma diverso da archive.org e nessun CRC negli MRA per verificarlo
en: good zip, but different from archive.org and no CRC in the MRAs to check it
es: zip correcto pero distinto de archive.org y sin CRC en los MRA para comprobarlo
fr: zip correct mais different d'archive.org et aucun CRC dans les MRA pour le verifier
de: zip in Ordnung, aber anders als archive.org und kein CRC in den MRAs zum Pruefen

it: Database ROM: {1}
en: ROM database: {1}
es: Base de datos de ROM: {1}
fr: Base de donnees ROM : {1}
de: ROM-Datenbank: {1}

it: Cartella: {1}
en: Folder: {1}
es: Carpeta: {1}
fr: Dossier : {1}
de: Ordner: {1}

it: ROM nell'elenco Insert-Coin: {1}
en: ROMs in the Insert-Coin list: {1}
es: ROM en la lista de Insert-Coin: {1}
fr: ROM dans la liste Insert-Coin : {1}
de: ROMs in der Insert-Coin-Liste: {1}

it:   verificate e corrette: {1}
en:   checked and good: {1}
es:   comprobadas y correctas: {1}
fr:   verifiees et correctes : {1}
de:   geprueft und in Ordnung: {1}

it:   non valide (da riscaricare): {1}
en:   not valid (to download again): {1}
es:   no validas (hay que descargarlas de nuevo): {1}
fr:   non valides (a retelecharger) : {1}
de:   ungueltig (neu herunterzuladen): {1}

it:   presenti ma mai verificate: {1}
en:   present but never checked: {1}
es:   presentes pero nunca comprobadas: {1}
fr:   presentes mais jamais verifiees : {1}
de:   vorhanden, aber nie geprueft: {1}

it:   mancanti: {1}
en:   missing: {1}
es:   faltan: {1}
fr:   manquantes : {1}
de:   fehlend: {1}

it: Ultima verifica: {1}
en: Last check: {1}
es: Ultima comprobacion: {1}
fr: Derniere verification : {1}
de: Letzte Pruefung: {1}

it: mai
en: never
es: nunca
fr: jamais
de: nie

it: ROM non valide:
en: ROMs not valid:
es: ROM no validas:
fr: ROM non valides :
de: Ungueltige ROMs:

it: VERIFICA
en: CHECK
es: COMPROBAR
fr: VERIFIER
de: PRUEFUNG

it: RISCARICA
en: REDOWNLOAD
es: REDESCARGA
fr: RETELECH.
de: NEU GELADEN

it: DUPLICATI
en: DUPLICATES
es: DUPLICADOS
fr: DOUBLONS
de: DUPLIKATE

it: MIGRAZIONE
en: MOVE
es: MIGRACION
fr: MIGRATION
de: UMZUG

it: NON_USATE
en: NOT_USED
es: SIN_USO
fr: NON_UTILIS.
de: UNBENUTZT

it: Storico vuoto.
en: The history is empty.
es: El historial esta vacio.
fr: L'historique est vide.
de: Der Verlauf ist leer.

it: file vuoto o mancante
en: empty or missing file
es: archivo vacio o ausente
fr: fichier vide ou absent
de: Datei leer oder nicht vorhanden

it: dimensione errata ({1} invece di {2})
en: wrong size ({1} instead of {2})
es: dimension incorrecta ({1} en vez de {2})
fr: taille incorrecte ({1} au lieu de {2})
de: falsche Groesse ({1} statt {2})

it: MD5 errato
en: wrong MD5
es: MD5 incorrecto
fr: MD5 incorrect
de: falsche MD5

it: nome non valido
en: name not valid
es: nombre no valido
fr: nom non valide
de: ungueltiger Name

it: gia' presente
en: already present
es: ya presente
fr: deja present
de: schon vorhanden

it: impossibile creare {1}
en: cannot create {1}
es: no se puede crear {1}
fr: impossible de creer {1}
de: {1} kann nicht angelegt werden

it: download fallito
en: download failed
es: descarga fallida
fr: echec du telechargement
de: Download fehlgeschlagen

it: rilettura diversa dai dati scritti
en: data read back differ from data written
es: los datos releidos no coinciden con los escritos
fr: les donnees relues different des donnees ecrites
de: gelesene Daten weichen von den geschriebenen ab

it: spostamento in {1} fallito
en: moving to {1} failed
es: no se pudo mover a {1}
fr: echec du deplacement vers {1}
de: Verschieben nach {1} fehlgeschlagen

it: file finale non valido
en: final file not valid
es: archivo final no valido
fr: fichier final non valide
de: fertige Datei ungueltig

it: scaricata e verificata
en: downloaded and checked
es: descargada y comprobada
fr: telechargee et verifiee
de: heruntergeladen und geprueft

it: scaricata e verificata (tentativo {1})
en: downloaded and checked (attempt {1})
es: descargada y comprobada (intento {1})
fr: telechargee et verifiee (essai {1})
de: heruntergeladen und geprueft (Versuch {1})

it: {1} ({2}) non e' montato: collegalo o cambia destinazione.
en: {1} ({2}) is not mounted: connect it or change destination.
es: {1} ({2}) no esta montado: conectalo o cambia el destino.
fr: {1} ({2}) n'est pas monte : connectez-le ou changez de destination.
de: {1} ({2}) ist nicht eingebunden: anschliessen oder ein anderes Ziel waehlen.

it: test di scrittura/lettura fallito su {1} (dispositivo in sola lettura o difettoso?)
en: write/read test failed on {1} (device read-only or faulty?)
es: la prueba de escritura/lectura fallo en {1} (dispositivo de solo lectura o defectuoso?)
fr: echec du test d'ecriture/lecture sur {1} (peripherique en lecture seule ou defectueux ?)
de: Schreib-/Lesetest auf {1} fehlgeschlagen (Geraet schreibgeschuetzt oder defekt?)

it: Errore: {1}
en: Error: {1}
es: Error: {1}
fr: Erreur : {1}
de: Fehler: {1}

it: Errore: elenco ROM non disponibile.
en: Error: ROM list not available.
es: Error: lista de ROM no disponible.
fr: Erreur : liste des ROM non disponible.
de: Fehler: ROM-Liste nicht verfuegbar.

it: Metadati archive.org caricati: controllo dimensione + MD5 attivo.
en: archive.org data loaded: size + MD5 check is on.
es: Datos de archive.org cargados: control de dimension + MD5 activo.
fr: Donnees archive.org chargees : controle taille + MD5 actif.
de: archive.org-Daten geladen: Pruefung von Groesse + MD5 aktiv.

it: Metadati archive.org non disponibili: solo controllo zip e rilettura.
en: archive.org data not available: only zip test and read back.
es: Datos de archive.org no disponibles: solo prueba zip y relectura.
fr: Donnees archive.org non disponibles : seulement test zip et relecture.
de: archive.org-Daten nicht verfuegbar: nur zip-Test und Kontroll-Lesen.

it: Spazio insufficiente su {1}: servono {2}, liberi {3}.
en: Not enough space on {1}: {2} needed, {3} free.
es: Espacio insuficiente en {1}: hacen falta {2}, libres {3}.
fr: Espace insuffisant sur {1} : il faut {2}, libre {3}.
de: Zu wenig Platz auf {1}: {2} noetig, {3} frei.

it: Download ROM MAME in {1} ({2} ROM nell'elenco, da scaricare circa {3})
en: Downloading MAME ROMs to {1} ({2} ROMs in the list, about {3} to download)
es: Descarga de ROM MAME en {1} ({2} ROM en la lista, por descargar unos {3})
fr: Telechargement des ROM MAME dans {1} ({2} ROM dans la liste, environ {3} a telecharger)
de: Download der MAME-ROMs nach {1} ({2} ROMs in der Liste, etwa {3} zu laden)

it: Controllo ROM presenti ({1}/{2})
en: Checking the ROMs present ({1}/{2})
es: Control de las ROM presentes ({1}/{2})
fr: Controle des ROM presentes ({1}/{2})
de: Vorhandene ROMs werden geprueft ({1}/{2})

it: ROM {1} di {2}: {3}\nscaricate {4} - gia' presenti {5} - errori {6}
en: ROM {1} of {2}: {3}\ndownloaded {4} - already present {5} - errors {6}
es: ROM {1} de {2}: {3}\ndescargadas {4} - ya presentes {5} - errores {6}
fr: ROM {1} sur {2} : {3}\ntelechargees {4} - deja presentes {5} - erreurs {6}
de: ROM {1} von {2}: {3}\ngeladen {4} - schon vorhanden {5} - Fehler {6}

it: presente
en: present
es: presente
fr: presente
de: vorhanden

it: ERRORE: {1}
en: ERROR: {1}
es: ERROR: {1}
fr: ERREUR : {1}
de: FEHLER: {1}

it: Fatto
en: Done
es: Hecho
fr: Termine
de: Fertig

it: Fine: {1} scaricate e verificate, {2} gia' presenti, {3} errori.
en: Finished: {1} downloaded and checked, {2} already present, {3} errors.
es: Fin: {1} descargadas y comprobadas, {2} ya presentes, {3} errores.
fr: Fin : {1} telechargees et verifiees, {2} deja presentes, {3} erreurs.
de: Fertig: {1} heruntergeladen und geprueft, {2} schon vorhanden, {3} Fehler.

it: ROM non scaricate: {1}
en: ROMs not downloaded: {1}
es: ROM no descargadas: {1}
fr: ROM non telechargees : {1}
de: Nicht heruntergeladene ROMs: {1}

it: Elenco errori: {1}/failed.lst
en: Error list: {1}/failed.lst
es: Lista de errores: {1}/failed.lst
fr: Liste des erreurs : {1}/failed.lst
de: Fehlerliste: {1}/failed.lst

it: Nel database: {1} ROM presenti mai verificate, {2} segnate non valide (usa 'Verifica integrita' ROM').
en: In the database: {1} ROMs present but never checked, {2} marked not valid (use 'Check ROM integrity').
es: En la base de datos: {1} ROM presentes nunca comprobadas, {2} marcadas no validas (usa 'Comprobar integridad de las ROM').
fr: Dans la base : {1} ROM presentes jamais verifiees, {2} marquees non valides (utilisez 'Verifier l'integrite des ROM').
de: In der Datenbank: {1} ROMs vorhanden, aber nie geprueft, {2} als ungueltig markiert ('ROMs pruefen' benutzen).

it: {1}: {2} scaricate, {3} gia' presenti, {4} errori ({5} mai verificate, {6} non valide nel database)
en: {1}: {2} downloaded, {3} already present, {4} errors ({5} never checked, {6} not valid in the database)
es: {1}: {2} descargadas, {3} ya presentes, {4} errores ({5} nunca comprobadas, {6} no validas en la base de datos)
fr: {1} : {2} telechargees, {3} deja presentes, {4} erreurs ({5} jamais verifiees, {6} non valides dans la base)
de: {1}: {2} geladen, {3} schon vorhanden, {4} Fehler ({5} nie geprueft, {6} ungueltig in der Datenbank)

it: {1} non esiste.
en: {1} does not exist.
es: {1} no existe.
fr: {1} n'existe pas.
de: {1} gibt es nicht.

it: Metadati archive.org non disponibili: solo test zip.
en: archive.org data not available: only the zip test.
es: Datos de archive.org no disponibles: solo prueba zip.
fr: Donnees archive.org non disponibles : seulement test zip.
de: archive.org-Daten nicht verfuegbar: nur zip-Test.

it: Lettura database e dimensioni dei file...
en: Reading the database and the file sizes...
es: Leyendo la base de datos y los archivos...
fr: Lecture de la base et des tailles de fichiers...
de: Datenbank und Dateigroessen werden gelesen...

it: Verifica completa ROM in {1} (rilettura di tutti i file)...
en: Full check of the ROMs in {1} (every file is read again)...
es: Comprobacion completa de las ROM en {1} (se releen todos los archivos)...
fr: Verification complete des ROM dans {1} (tous les fichiers sont relus)...
de: Volle Pruefung der ROMs in {1} (alle Dateien werden neu gelesen)...

it: Verifica ROM in {1} (solo nuove o cambiate dall'ultimo controllo)...
en: Checking the ROMs in {1} (only new or changed since the last check)...
es: Comprobando las ROM en {1} (solo nuevas o cambiadas desde el ultimo control)...
fr: Verification des ROM dans {1} (seulement nouvelles ou modifiees depuis le dernier controle)...
de: Pruefung der ROMs in {1} (nur neue oder seit der letzten Pruefung geaenderte)...

it: Verifica ROM {1}: {2} (gia' controllata)\ncorrette {3} - non valide {4} - dal database {5}
en: Checking ROM {1}: {2} (already checked)\ngood {3} - not valid {4} - from the database {5}
es: Comprobando ROM {1}: {2} (ya comprobada)\ncorrectas {3} - no validas {4} - de la base de datos {5}
fr: Verification ROM {1} : {2} (deja verifiee)\ncorrectes {3} - non valides {4} - depuis la base {5}
de: Pruefung ROM {1}: {2} (schon geprueft)\nin Ordnung {3} - ungueltig {4} - aus der Datenbank {5}

it: Verifica ROM {1}: {2}\ncorrette {3} - non valide {4} - dal database {5}
en: Checking ROM {1}: {2}\ngood {3} - not valid {4} - from the database {5}
es: Comprobando ROM {1}: {2}\ncorrectas {3} - no validas {4} - de la base de datos {5}
fr: Verification ROM {1} : {2}\ncorrectes {3} - non valides {4} - depuis la base {5}
de: Pruefung ROM {1}: {2}\nin Ordnung {3} - ungueltig {4} - aus der Datenbank {5}

it: verificata
en: checked
es: comprobada
fr: verifiee
de: geprueft

it: ROM diverse da archive.org: controllo se sono merge complete (CRC degli MRA)...
en: ROMs different from archive.org: checking if they are complete merged sets (CRCs of the MRAs)...
es: ROM distintas de archive.org: compruebo si son merge completas (CRC de los MRA)...
fr: ROM differentes d'archive.org : controle si ce sont des merges complets (CRC des MRA)...
de: ROMs anders als archive.org: Pruefung, ob es vollstaendige Merges sind (CRCs der MRAs)...

it: versione diversa da archive.org, tenuta: {1}
en: version different from archive.org, kept: {1}
es: version distinta de archive.org, conservada: {1}
fr: version differente d'archive.org, gardee : {1}
de: andere Version als archive.org, behalten: {1}

it: versione diversa da archive.org ({1}): {2}
en: version different from archive.org ({1}): {2}
es: version distinta de archive.org ({1}): {2}
fr: version differente d'archive.org ({1}) : {2}
de: andere Version als archive.org ({1}): {2}

it: ROM diverse da archive.org ma complete (merge o altra versione): {1}, tenute e mai sostituite:
en: ROMs different from archive.org but complete (merged or other version): {1}, kept and never replaced:
es: ROM distintas de archive.org pero completas (merge u otra version): {1}, se conservan y nunca se sustituyen:
fr: ROM differentes d'archive.org mais completes (merge ou autre version) : {1}, gardees et jamais remplacees :
de: ROMs anders als archive.org, aber vollstaendig (Merge oder andere Version): {1}, behalten und nie ersetzt:

it: Verificate {1} ROM: {2} corrette, {3} da riscaricare ({4} senza riferimento archive.org).
en: Checked {1} ROMs: {2} good, {3} to download again ({4} without archive.org reference).
es: Comprobadas {1} ROM: {2} correctas, {3} por descargar de nuevo ({4} sin referencia de archive.org).
fr: {1} ROM verifiees : {2} correctes, {3} a retelecharger ({4} sans reference archive.org).
de: {1} ROMs geprueft: {2} in Ordnung, {3} neu zu laden ({4} ohne archive.org-Referenz).

it: Di queste {1} erano gia' state controllate e non sono cambiate (database): non rilette.
en: {1} of these were already checked and have not changed (database): not read again.
es: De estas, {1} ya estaban comprobadas y no han cambiado (base de datos): no se releen.
fr: {1} d'entre elles etaient deja verifiees et n'ont pas change (base) : non relues.
de: {1} davon waren schon geprueft und sind unveraendert (Datenbank): nicht neu gelesen.

it: Per rileggere tutto usa la verifica completa.
en: To read everything again use the full check.
es: Para releer todo usa la comprobacion completa.
fr: Pour tout relire, utilisez la verification complete.
de: Um alles neu zu lesen, die volle Pruefung benutzen.

it: {1} ({2}): {3} ROM, {4} corrette ({5} dal database), {6} non valide
en: {1} ({2}): {3} ROMs, {4} good ({5} from the database), {6} not valid
es: {1} ({2}): {3} ROM, {4} correctas ({5} de la base de datos), {6} no validas
fr: {1} ({2}) : {3} ROM, {4} correctes ({5} depuis la base), {6} non valides
de: {1} ({2}): {3} ROMs, {4} in Ordnung ({5} aus der Datenbank), {6} ungueltig

it: {1}: tenuta (ROM merge / altra versione), non sostituita
en: {1}: kept (merged ROM / other version), not replaced
es: {1}: conservada (ROM merge / otra version), no sustituida
fr: {1} : gardee (ROM merge / autre version), non remplacee
de: {1}: behalten (Merge-ROM / andere Version), nicht ersetzt

it: Nuovo download {1} di {2}: {3}
en: New download {1} of {2}: {3}
es: Nueva descarga {1} de {2}: {3}
fr: Nouveau telechargement {1} sur {2} : {3}
de: Neuer Download {1} von {2}: {3}

it: ERRORE: {1} (file originale ripristinato)
en: ERROR: {1} (original file put back)
es: ERROR: {1} (archivo original restaurado)
fr: ERREUR : {1} (fichier original remis)
de: FEHLER: {1} (Originaldatei wiederhergestellt)

it: Riscaricate: {1}, errori: {2}
en: Downloaded again: {1}, errors: {2}
es: Descargadas de nuevo: {1}, errores: {2}
fr: Retelechargees : {1}, erreurs : {2}
de: Neu geladen: {1}, Fehler: {2}

it: {1}: {2} riscaricate, {3} errori (originale tenuto)
en: {1}: {2} downloaded again, {3} errors (original kept)
es: {1}: {2} descargadas de nuevo, {3} errores (original conservado)
fr: {1} : {2} retelechargees, {3} erreurs (original garde)
de: {1}: {2} neu geladen, {3} Fehler (Original behalten)

it: Preparazione...
en: Preparing...
es: Preparando...
fr: Preparation...
de: Vorbereitung...

it: Controllo duplicati - destinazione: {1}
en: Duplicate check - destination: {1}
es: Control de duplicados - destino: {1}
fr: Controle des doublons - destination : {1}
de: Duplikat-Pruefung - Ziel: {1}

it: Cartella usata da MiSTer: {1}
en: Folder used by MiSTer: {1}
es: Carpeta que usa MiSTer: {1}
fr: Dossier utilise par MiSTer : {1}
de: Von MiSTer benutzter Ordner: {1}

it: nessuna
en: none
es: ninguna
fr: aucun
de: keiner

it: Ricerca file vuoti e residui di download...
en: Looking for empty files and download leftovers...
es: Buscando archivos vacios y restos de descargas...
fr: Recherche de fichiers vides et de restes de telechargement...
de: Suche nach leeren Dateien und Download-Resten...

it: file vuoto o residuo di download
en: empty file or download leftover
es: archivo vacio o resto de descarga
fr: fichier vide ou reste de telechargement
de: leere Datei oder Download-Rest

it: Ricerca nomi uguali con maiuscole/minuscole diverse...
en: Looking for equal names with different upper/lower case...
es: Buscando nombres iguales con mayusculas/minusculas distintas...
fr: Recherche de noms identiques avec majuscules/minuscules differentes...
de: Suche nach gleichen Namen mit anderer Gross-/Kleinschreibung...

it: stesso file di {1} (maiuscole/minuscole)
en: same file as {1} (upper/lower case)
es: mismo archivo que {1} (mayusculas/minusculas)
fr: meme fichier que {1} (majuscules/minuscules)
de: gleiche Datei wie {1} (Gross-/Kleinschreibung)

it: SOLO SEGNALATO: nomi uguali ma contenuto diverso: {1}
en: REPORT ONLY: same names but different content: {1}
es: SOLO AVISO: nombres iguales pero contenido distinto: {1}
fr: SIGNALE SEULEMENT : memes noms mais contenu different : {1}
de: NUR GEMELDET: gleiche Namen, aber anderer Inhalt: {1}

it: Lettura cartella {1}...
en: Reading folder {1}...
es: Leyendo la carpeta {1}...
fr: Lecture du dossier {1}...
de: Ordner {1} wird gelesen...

it: SOLO SEGNALATO: {1} diverso da {2}/{3} (dimensione diversa, tenuti entrambi)
en: REPORT ONLY: {1} differs from {2}/{3} (different size, both kept)
es: SOLO AVISO: {1} distinto de {2}/{3} (dimension distinta, se conservan los dos)
fr: SIGNALE SEULEMENT : {1} different de {2}/{3} (taille differente, les deux sont gardes)
de: NUR GEMELDET: {1} anders als {2}/{3} (andere Groesse, beide behalten)

it: Confronto copie su altre periferiche ({1}/{2})\n{3}
en: Comparing the copies on other devices ({1}/{2})\n{3}
es: Comparando copias en otros dispositivos ({1}/{2})\n{3}
fr: Comparaison des copies sur d'autres peripheriques ({1}/{2})\n{3}
de: Vergleich der Kopien auf anderen Geraeten ({1}/{2})\n{3}

it: copia identica di {1}
en: identical copy of {1}
es: copia identica de {1}
fr: copie identique de {1}
de: identische Kopie von {1}

it: SOLO SEGNALATO: {1} diverso da {2} (tenuti entrambi)
en: REPORT ONLY: {1} differs from {2} (both kept)
es: SOLO AVISO: {1} distinto de {2} (se conservan los dos)
fr: SIGNALE SEULEMENT : {1} different de {2} (les deux sont gardes)
de: NUR GEMELDET: {1} anders als {2} (beide behalten)

it: Copie su altri dispositivi NON controllate: MiSTer usa {1} e non {2}.
en: Copies on other devices NOT checked: MiSTer uses {1} and not {2}.
es: Copias en otros dispositivos NO comprobadas: MiSTer usa {1} y no {2}.
fr: Copies sur d'autres peripheriques NON controlees : MiSTer utilise {1} et pas {2}.
de: Kopien auf anderen Geraeten NICHT geprueft: MiSTer benutzt {1} und nicht {2}.

it: Esegui prima 'Migra cartella games/mame'.
en: First run 'Move the games/mame folder'.
es: Ejecuta antes 'Mover la carpeta games/mame'.
fr: Lancez d'abord 'Deplacer le dossier games/mame'.
de: Zuerst 'Ordner games/mame verschieben' ausfuehren.

it: Confronto ROM con la stessa dimensione ({1}/{2})\n{3}
en: Comparing ROMs of the same size ({1}/{2})\n{3}
es: Comparando ROM de la misma dimension ({1}/{2})\n{3}
fr: Comparaison des ROM de meme taille ({1}/{2})\n{3}
de: Vergleich gleich grosser ROMs ({1}/{2})\n{3}

it: SOLO SEGNALATO: contenuto identico (servono per .mra diversi):
en: REPORT ONLY: same content (needed by different .mra files):
es: SOLO AVISO: contenido identico (hacen falta para .mra distintos):
fr: SIGNALE SEULEMENT : contenu identique (necessaires a des .mra differents) :
de: NUR GEMELDET: gleicher Inhalt (fuer verschiedene .mra noetig):

it: File che possono essere eliminati in sicurezza: {1}
en: Files that can be deleted safely: {1}
es: Archivos que se pueden borrar sin riesgo: {1}
fr: Fichiers pouvant etre effaces sans risque : {1}
de: Dateien, die sicher geloescht werden koennen: {1}

it: Nessun duplicato da eliminare.
en: No duplicates to delete.
es: Ningun duplicado que borrar.
fr: Aucun doublon a effacer.
de: Keine Duplikate zu loeschen.

it: Eliminati {1} file duplicati.
en: {1} duplicate files deleted.
es: {1} archivos duplicados borrados.
fr: {1} fichiers en double effaces.
de: {1} doppelte Dateien geloescht.

it: eliminati {1} file duplicati
en: {1} duplicate files deleted
es: {1} archivos duplicados borrados
fr: {1} fichiers en double effaces
de: {1} doppelte Dateien geloescht

it: Ricerca dei file .mra...
en: Looking for the .mra files...
es: Buscando los archivos .mra...
fr: Recherche des fichiers .mra...
de: Suche nach den .mra-Dateien...

it: Ricerca dei file .mra: %d file esaminati
en: Looking for the .mra files: %d files seen
es: Buscando los archivos .mra: %d archivos vistos
fr: Recherche des fichiers .mra : %d fichiers examines
de: Suche nach den .mra-Dateien: %d Dateien angesehen

it: Lettura MRA %d di %d (nuovi o modificati: %d)\n%s
en: Reading MRA %d of %d (new or changed: %d)\n%s
es: Lectura MRA %d de %d (nuevos o cambiados: %d)\n%s
fr: Lecture MRA %d sur %d (nouveaux ou modifies : %d)\n%s
de: MRA %d von %d werden gelesen (neu oder geaendert: %d)\n%s

it: Controllo CRC dentro gli zip: MRA %d di %d
en: Checking the CRCs inside the zips: MRA %d of %d
es: Control de los CRC dentro de los zip: MRA %d de %d
fr: Controle des CRC dans les zip : MRA %d sur %d
de: CRC-Pruefung in den zips: MRA %d von %d

it: l'altra copia e' uno zip danneggiato
en: the other copy is a damaged zip
es: la otra copia es un zip estropeado
fr: l'autre copie est un zip endommage
de: die andere Kopie ist ein beschaedigtes zip

it: MD5 uguale a quello di Insert-Coin (archive.org)
en: same MD5 as the Insert-Coin one (archive.org)
es: MD5 igual al de Insert-Coin (archive.org)
fr: MD5 identique a celui d'Insert-Coin (archive.org)
de: gleiche MD5 wie bei Insert-Coin (archive.org)

it: CRC richiesti dagli MRA: {1} contro {2}
en: CRCs the MRAs ask for: {1} against {2}
es: CRC que piden los MRA: {1} contra {2}
fr: CRC demandes par les MRA : {1} contre {2}
de: von den MRAs verlangte CRCs: {1} gegen {2}

it: piu' grande ({1} contro {2})
en: bigger ({1} against {2})
es: mas grande ({1} contra {2})
fr: plus grande ({1} contre {2})
de: groesser ({1} gegen {2})

it: stessa dimensione e nessun riferimento: tenuta quella gia' presente
en: same size and no reference: the one already there is kept
es: misma dimension y sin referencia: se conserva la que ya estaba
fr: meme taille et aucune reference : celle deja presente est gardee
de: gleiche Groesse und keine Referenz: die vorhandene wird behalten

it: Sorgente {1} inesistente
en: Source {1} does not exist
es: El origen {1} no existe
fr: La source {1} n'existe pas
de: Quelle {1} gibt es nicht

it: Sorgente e destinazione coincidono.
en: Source and destination are the same.
es: El origen y el destino son iguales.
fr: La source et la destination sont identiques.
de: Quelle und Ziel sind gleich.

it: La destinazione e' dentro la sorgente.
en: The destination is inside the source.
es: El destino esta dentro del origen.
fr: La destination est dans la source.
de: Das Ziel liegt in der Quelle.

it: Impossibile creare {1}
en: Cannot create {1}
es: No se puede crear {1}
fr: Impossible de creer {1}
de: {1} kann nicht angelegt werden

it: Test di scrittura/lettura fallito su {1}
en: Write/read test failed on {1}
es: La prueba de escritura/lectura fallo en {1}
fr: Echec du test d'ecriture/lecture sur {1}
de: Schreib-/Lesetest auf {1} fehlgeschlagen

it: Analisi di {1} in corso (calcolo spazio necessario)...
en: Examining {1} (working out the space needed)...
es: Analizando {1} (calculo del espacio necesario)...
fr: Analyse de {1} (calcul de l'espace necessaire)...
de: {1} wird untersucht (benoetigter Platz)...

it: Migrazione {1} -> {2}: {3} file, {4} da copiare ({5})
en: Moving {1} -> {2}: {3} files, {4} to copy ({5})
es: Migracion {1} -> {2}: {3} archivos, {4} por copiar ({5})
fr: Migration {1} -> {2} : {3} fichiers, {4} a copier ({5})
de: Umzug {1} -> {2}: {3} Dateien, {4} zu kopieren ({5})

it: Ogni file viene copiato, riletto e confrontato: con molti GB puo' richiedere decine di minuti.
en: Every file is copied, read back and compared: with many GB it can take tens of minutes.
es: Cada archivo se copia, se relee y se compara: con muchos GB puede tardar decenas de minutos.
fr: Chaque fichier est copie, relu et compare : avec beaucoup de Go cela peut prendre des dizaines de minutes.
de: Jede Datei wird kopiert, neu gelesen und verglichen: bei vielen GB kann das lange dauern.

it: Copie diverse trovate: lettura dei CRC richiesti dagli MRA...
en: Different copies found: reading the CRCs the MRAs ask for...
es: Copias distintas encontradas: leyendo los CRC que piden los MRA...
fr: Copies differentes trouvees : lecture des CRC demandes par les MRA...
de: Verschiedene Kopien gefunden: von den MRAs verlangte CRCs werden gelesen...

it: File {1} di {2}: confronto {3}\nspostati {4} - gia' presenti {5} - copie diverse {6} - errori {7}
en: File {1} of {2}: comparing {3}\nmoved {4} - already present {5} - different copies {6} - errors {7}
es: Archivo {1} de {2}: comparo {3}\nmovidos {4} - ya presentes {5} - copias distintas {6} - errores {7}
fr: Fichier {1} sur {2} : comparaison {3}\ndeplaces {4} - deja presents {5} - copies differentes {6} - erreurs {7}
de: Datei {1} von {2}: Vergleich {3}\nverschoben {4} - schon vorhanden {5} - verschiedene Kopien {6} - Fehler {7}

it: file in sottocartella: tenuta quella gia' presente
en: file in a subfolder: the one already there is kept
es: archivo en subcarpeta: se conserva el que ya estaba
fr: fichier en sous-dossier : celui deja present est garde
de: Datei in Unterordner: die vorhandene wird behalten

it: scartata, in {1} tenuta quella migliore: {2}
en: discarded, the better one is kept in {1}: {2}
es: descartada, en {1} se conserva la mejor: {2}
fr: ecartee, la meilleure est gardee dans {1} : {2}
de: verworfen, in {1} bleibt die bessere: {2}

it: SCARTATA: {1} ({2})
en: DISCARDED: {1} ({2})
es: DESCARTADA: {1} ({2})
fr: ECARTEE : {1} ({2})
de: VERWORFEN: {1} ({2})

it: sostituisce la copia peggiore
en: it replaces the worse copy
es: sustituye la copia peor
fr: remplace la copie moins bonne
de: ersetzt die schlechtere Kopie

it: copia di {1} migliore: {2}
en: the copy in {1} is better: {2}
es: la copia de {1} es mejor: {2}
fr: la copie de {1} est meilleure : {2}
de: die Kopie in {1} ist besser: {2}

it: scartata (era in {1}), sostituita da quella migliore: {2}
en: discarded (it was in {1}), replaced by the better one: {2}
es: descartada (estaba en {1}), sustituida por la mejor: {2}
fr: ecartee (elle etait dans {1}), remplacee par la meilleure : {2}
de: verworfen (war in {1}), durch die bessere ersetzt: {2}

it: SOSTITUITA: {1}/{2} con la copia di {3} ({4})
en: REPLACED: {1}/{2} with the copy from {3} ({4})
es: SUSTITUIDA: {1}/{2} por la copia de {3} ({4})
fr: REMPLACEE : {1}/{2} par la copie de {3} ({4})
de: ERSETZT: {1}/{2} durch die Kopie aus {3} ({4})

it: ERRORE (file lasciati come prima)
en: ERROR (files left as they were)
es: ERROR (archivos sin cambios)
fr: ERREUR (fichiers laisses tels quels)
de: FEHLER (Dateien unveraendert)

it: ERRORE sostituzione: {1}/{2}
en: ERROR replacing: {1}/{2}
es: ERROR al sustituir: {1}/{2}
fr: ERREUR de remplacement : {1}/{2}
de: FEHLER beim Ersetzen: {1}/{2}

it: sostituzione con la copia di {1} fallita
en: replacing with the copy from {1} failed
es: no se pudo sustituir por la copia de {1}
fr: echec du remplacement par la copie de {1}
de: Ersetzen durch die Kopie aus {1} fehlgeschlagen

it: File {1} di {2}: {3}\nspostati {4} - gia' presenti {5} - copie diverse {6} - errori {7}
en: File {1} of {2}: {3}\nmoved {4} - already present {5} - different copies {6} - errors {7}
es: Archivo {1} de {2}: {3}\nmovidos {4} - ya presentes {5} - copias distintas {6} - errores {7}
fr: Fichier {1} sur {2} : {3}\ndeplaces {4} - deja presents {5} - copies differentes {6} - erreurs {7}
de: Datei {1} von {2}: {3}\nverschoben {4} - schon vorhanden {5} - verschiedene Kopien {6} - Fehler {7}

it: ERRORE
en: ERROR
es: ERROR
fr: ERREUR
de: FEHLER

it: ERRORE (sorgente conservata)
en: ERROR (source kept)
es: ERROR (origen conservado)
fr: ERREUR (source gardee)
de: FEHLER (Quelle behalten)

it: ERRORE copia: {1}
en: ERROR copying: {1}
es: ERROR al copiar: {1}
fr: ERREUR de copie : {1}
de: FEHLER beim Kopieren: {1}

it: copia in {1} fallita, sorgente conservata
en: copy to {1} failed, source kept
es: fallo la copia en {1}, origen conservado
fr: echec de la copie dans {1}, source gardee
de: Kopie nach {1} fehlgeschlagen, Quelle behalten

it: Pulizia cartelle vuote...
en: Removing empty folders...
es: Quitando carpetas vacias...
fr: Suppression des dossiers vides...
de: Leere Ordner werden entfernt...

it: Spostati e verificati: {1}
en: Moved and checked: {1}
es: Movidos y comprobados: {1}
fr: Deplaces et verifies : {1}
de: Verschoben und geprueft: {1}

it: Gia' presenti identiche (copia sorgente eliminata): {1}
en: Already present and identical (source copy deleted): {1}
es: Ya presentes e identicos (copia de origen borrada): {1}
fr: Deja presents et identiques (copie source effacee) : {1}
de: Schon vorhanden und identisch (Quellkopie geloescht): {1}

it: Copie diverse: {1} (sostituite con quella migliore: {2})
en: Different copies: {1} (replaced by the better one: {2})
es: Copias distintas: {1} (sustituidas por la mejor: {2})
fr: Copies differentes : {1} (remplacees par la meilleure : {2})
de: Verschiedene Kopien: {1} (durch die bessere ersetzt: {2})

it: Duplicati scartati rimasti in {1}: {2}
en: Discarded duplicates left in {1}: {2}
es: Duplicados descartados que quedan en {1}: {2}
fr: Doublons ecartes restes dans {1} : {2}
de: Verworfene Duplikate noch in {1}: {2}

it: Errori: {1}
en: Errors: {1}
es: Errores: {1}
fr: Erreurs : {1}
de: Fehler: {1}

it: La cartella {1} contiene ancora file.
en: The folder {1} still contains files.
es: La carpeta {1} todavia contiene archivos.
fr: Le dossier {1} contient encore des fichiers.
de: Der Ordner {1} enthaelt noch Dateien.

it: Cartella {1} rimossa (vuota).
en: Folder {1} removed (empty).
es: Carpeta {1} eliminada (vacia).
fr: Dossier {1} supprime (vide).
de: Ordner {1} entfernt (leer).

it: {1} -> {2}: {3} spostati, {4} gia' presenti, {5} copie diverse ({6} sostituite), {7} errori
en: {1} -> {2}: {3} moved, {4} already present, {5} different copies ({6} replaced), {7} errors
es: {1} -> {2}: {3} movidos, {4} ya presentes, {5} copias distintas ({6} sustituidas), {7} errores
fr: {1} -> {2} : {3} deplaces, {4} deja presents, {5} copies differentes ({6} remplacees), {7} erreurs
de: {1} -> {2}: {3} verschoben, {4} schon vorhanden, {5} verschiedene Kopien ({6} ersetzt), {7} Fehler

it: Rifiutato: {1} e' la cartella usata da MiSTer o la destinazione scelta.
en: Refused: {1} is the folder MiSTer uses or the chosen destination.
es: Rechazado: {1} es la carpeta que usa MiSTer o el destino elegido.
fr: Refuse : {1} est le dossier utilise par MiSTer ou la destination choisie.
de: Abgelehnt: {1} ist der von MiSTer benutzte Ordner oder das gewaehlte Ziel.

it: File {1} di {2}: {3}\neliminati {4} - tenuti {5}
en: File {1} of {2}: {3}\ndeleted {4} - kept {5}
es: Archivo {1} de {2}: {3}\nborrados {4} - conservados {5}
fr: Fichier {1} sur {2} : {3}\neffaces {4} - gardes {5}
de: Datei {1} von {2}: {3}\ngeloescht {4} - behalten {5}

it: TENUTO (e' lo stesso file di {1}): {2}
en: KEPT (it is the same file as in {1}): {2}
es: CONSERVADO (es el mismo archivo de {1}): {2}
fr: GARDE (c'est le meme fichier que dans {1}) : {2}
de: BEHALTEN (dieselbe Datei wie in {1}): {2}

it: TENUTO (non presente o diverso in {1}): {2}
en: KEPT (missing or different in {1}): {2}
es: CONSERVADO (no presente o distinto en {1}): {2}
fr: GARDE (absent ou different dans {1}) : {2}
de: BEHALTEN (fehlt oder anders in {1}): {2}

it: cartella attiva
en: active folder
es: carpeta activa
fr: dossier actif
de: aktiver Ordner

it: Eliminati: {1}   Tenuti: {2}
en: Deleted: {1}   Kept: {2}
es: Borrados: {1}   Conservados: {2}
fr: Effaces : {1}   Gardes : {2}
de: Geloescht: {1}   Behalten: {2}

it: Cartella {1} rimossa.
en: Folder {1} removed.
es: Carpeta {1} eliminada.
fr: Dossier {1} supprime.
de: Ordner {1} entfernt.

it: {1} ({2}): {3} eliminati, {4} tenuti
en: {1} ({2}): {3} deleted, {4} kept
es: {1} ({2}): {3} borrados, {4} conservados
fr: {1} ({2}) : {3} effaces, {4} gardes
de: {1} ({2}): {3} geloescht, {4} behalten

it: Nessuna cartella mame trovata: MiSTer non trovera' le ROM.
en: No mame folder found: MiSTer will not find the ROMs.
es: No hay ninguna carpeta mame: MiSTer no encontrara las ROM.
fr: Aucun dossier mame trouve : MiSTer ne trouvera pas les ROM.
de: Kein mame-Ordner gefunden: MiSTer findet die ROMs nicht.

it: Controllo delle ROM mancanti...
en: Looking for missing ROMs...
es: Buscando las ROM que faltan...
fr: Recherche des ROM manquantes...
de: Suche nach fehlenden ROMs...

it: Verifica MRA
en: MRA check
es: Control de los MRA
fr: Verification des MRA
de: MRA-Pruefung

it: Cartella ROM usata da MiSTer: {1}
en: ROM folder used by MiSTer: {1}
es: Carpeta de ROM que usa MiSTer: {1}
fr: Dossier de ROM utilise par MiSTer : {1}
de: Von MiSTer benutzter ROM-Ordner: {1}

it: Cartelle MRA analizzate: {1}
en: MRA folders examined: {1}
es: Carpetas MRA analizadas: {1}
fr: Dossiers MRA analyses : {1}
de: Untersuchte MRA-Ordner: {1}

it: File .mra analizzati: {1} (anche tramite collegamenti validi, senza doppioni)
en: .mra files examined: {1} (also through valid links, no doubles)
es: Archivos .mra analizados: {1} (tambien por enlaces validos, sin repetir)
fr: Fichiers .mra analyses : {1} (aussi par les liens valides, sans doublons)
de: Untersuchte .mra-Dateien: {1} (auch ueber gueltige Links, ohne Doppelte)

it:   letti ora (nuovi o modificati): {1}, dal database: {2}, tolti dal database (eliminati): {3}
en:   read now (new or changed): {1}, from the database: {2}, removed from the database (deleted): {3}
es:   leidos ahora (nuevos o cambiados): {1}, de la base de datos: {2}, quitados de la base (borrados): {3}
fr:   lus maintenant (nouveaux ou modifies) : {1}, depuis la base : {2}, retires de la base (effaces) : {3}
de:   jetzt gelesen (neu oder geaendert): {1}, aus der Datenbank: {2}, aus der Datenbank entfernt (geloescht): {3}

it: Collegamenti morti saltati: {1}
en: Dead links skipped: {1}
es: Enlaces rotos omitidos: {1}
fr: Liens morts ignores : {1}
de: Tote Links uebersprungen: {1}

it: Controllo ROM richieste dagli MRA ({1}/{2})\n{3}
en: Checking the ROMs the MRAs ask for ({1}/{2})\n{3}
es: Control de las ROM que piden los MRA ({1}/{2})\n{3}
fr: Controle des ROM demandees par les MRA ({1}/{2})\n{3}
de: Pruefung der von den MRAs verlangten ROMs ({1}/{2})\n{3}

it: MANCANTE: {1}   <- {2}
en: MISSING: {1}   <- {2}
es: FALTA: {1}   <- {2}
fr: MANQUANTE : {1}   <- {2}
de: FEHLT: {1}   <- {2}

it:    presente in {1} (cartella NON usata da MiSTer)
en:    present in {1} (folder NOT used by MiSTer)
es:    presente en {1} (carpeta NO usada por MiSTer)
fr:    presente dans {1} (dossier NON utilise par MiSTer)
de:    vorhanden in {1} (Ordner von MiSTer NICHT benutzt)

it: ROM richieste dagli MRA: {1}, mancanti: {2} (di cui {3} presenti in un'altra cartella mame).
en: ROMs the MRAs ask for: {1}, missing: {2} ({3} of them present in another mame folder).
es: ROM que piden los MRA: {1}, faltan: {2} (de ellas {3} presentes en otra carpeta mame).
fr: ROM demandees par les MRA : {1}, manquantes : {2} (dont {3} presentes dans un autre dossier mame).
de: Von den MRAs verlangte ROMs: {1}, fehlend: {2} (davon {3} in einem anderen mame-Ordner).

it: Usa 'Migra cartella games/mame' per portarle nella cartella usata da MiSTer.
en: Use 'Move the games/mame folder' to bring them to the folder MiSTer uses.
es: Usa 'Mover la carpeta games/mame' para llevarlas a la carpeta que usa MiSTer.
fr: Utilisez 'Deplacer le dossier games/mame' pour les mettre dans le dossier utilise par MiSTer.
de: Mit 'Ordner games/mame verschieben' in den von MiSTer benutzten Ordner bringen.

it: Nota: alcune mancanti possono essere normali (giochi non forniti da Insert-Coin).
en: Note: some missing ones can be normal (games not supplied by Insert-Coin).
es: Nota: puede ser normal que falten algunas (juegos que Insert-Coin no ofrece).
fr: Note : il peut etre normal qu'il en manque (jeux non fournis par Insert-Coin).
de: Hinweis: einige fehlende sind normal (Spiele, die Insert-Coin nicht liefert).

it: Controllo CRC (le parti richieste da ogni .mra sono dentro lo zip?): {1} controllati, {2} con CRC diversi.
en: CRC check (are the parts each .mra asks for inside the zip?): {1} checked, {2} with different CRCs.
es: Control CRC (estan dentro del zip las partes que pide cada .mra?): {1} comprobados, {2} con CRC distintos.
fr: Controle CRC (les parties demandees par chaque .mra sont-elles dans le zip ?) : {1} controles, {2} avec CRC differents.
de: CRC-Pruefung (sind die von jeder .mra verlangten Teile im zip?): {1} geprueft, {2} mit anderen CRCs.

it: Questi zip esistono ma sono una versione diversa da quella che l'MRA si aspetta:
en: These zips exist but are a different version from the one the MRA expects:
es: Estos zip existen pero son una version distinta de la que espera el MRA:
fr: Ces zip existent mais ne sont pas la version attendue par le MRA :
de: Diese zips gibt es, aber in einer anderen Version als vom MRA erwartet:

it: CRC trovati
en: CRCs found
es: CRC encontrados
fr: CRC trouves
de: gefundene CRCs

it: Collegamenti morti (saltati, puntano a file o cartelle che non esistono):
en: Dead links (skipped, they point to files or folders that do not exist):
es: Enlaces rotos (omitidos, apuntan a archivos o carpetas que no existen):
fr: Liens morts (ignores, ils pointent vers des fichiers ou dossiers inexistants) :
de: Tote Links (uebersprungen, sie zeigen auf Dateien oder Ordner, die es nicht gibt):

it:   ... e altri {1} (elenco completo: {2}/mra_deadlinks.txt)
en:   ... and {1} more (full list: {2}/mra_deadlinks.txt)
es:   ... y otros {1} (lista completa: {2}/mra_deadlinks.txt)
fr:   ... et {1} autres (liste complete : {2}/mra_deadlinks.txt)
de:   ... und {1} weitere (ganze Liste: {2}/mra_deadlinks.txt)

it: MRA: {1} ROM richieste, {2} mancanti ({3} in altre cartelle), CRC diversi: {4}
en: MRA: {1} ROMs needed, {2} missing ({3} in other folders), different CRCs: {4}
es: MRA: {1} ROM pedidas, {2} faltan ({3} en otras carpetas), CRC distintos: {4}
fr: MRA : {1} ROM demandees, {2} manquantes ({3} dans d'autres dossiers), CRC differents : {4}
de: MRA: {1} ROMs verlangt, {2} fehlen ({3} in anderen Ordnern), andere CRCs: {4}

it: MAME: {1} - download ROM MAME saltato.
en: MAME: {1} - download of the MAME ROMs skipped.
es: MAME: {1} - descarga de las ROM MAME omitida.
fr: MAME : {1} - telechargement des ROM MAME ignore.
de: MAME: {1} - Download der MAME-ROMs uebersprungen.

it: {1} (verificato)
en: {1} (checked)
es: {1} (comprobado)
fr: {1} (verifie)
de: {1} (geprueft)

it: {1} presente
en: {1} present
es: {1} presente
fr: {1} present
de: {1} vorhanden

it: Errore {1}: {2}
en: Error {1}: {2}
es: Error {1}: {2}
fr: Erreur {1} : {2}
de: Fehler {1}: {2}

it: Crea/aggiorna il menu Insert-Coin (MRA arcade)
en: Create/update the Insert-Coin menu (arcade MRAs)
es: Crear/actualizar el menu Insert-Coin (MRA arcade)
fr: Creer/mettre a jour le menu Insert-Coin (MRA arcade)
de: Insert-Coin-Menue anlegen/aktualisieren (Arcade-MRAs)

it: Risorse aggiuntive (core arcade rbf e MRA extra)
en: Extra resources (arcade rbf cores and extra MRAs)
es: Recursos adicionales (cores arcade rbf y MRA extra)
fr: Ressources supplementaires (cores arcade rbf et MRA)
de: Zusatzdaten (Arcade-Cores rbf und weitere MRAs)

it: Aggiorna core console e home computer (rbf)
en: Update console and home computer cores (rbf)
es: Actualizar cores de consolas y ordenadores (rbf)
fr: Mettre a jour les cores consoles et ordinateurs (rbf)
de: Konsolen- und Computer-Cores aktualisieren (rbf)

it: Scarica ROM MAME (nella cartella scelta: SD o USB)
en: Download MAME ROMs (to the chosen folder: SD or USB)
es: Descargar ROM MAME (en la carpeta elegida: SD o USB)
fr: Telecharger les ROM MAME (dossier choisi : SD ou USB)
de: MAME-ROMs laden (in den gewaehlten Ordner: SD oder USB)

it: Scarica ROM Neo Geo (SD o USB)
en: Download Neo Geo ROMs (SD or USB)
es: Descargar ROM Neo Geo (SD o USB)
fr: Telecharger les ROM Neo Geo (SD ou USB)
de: Neo-Geo-ROMs laden (SD oder USB)

it: Scarica Game & Watch (SD o USB)
en: Download Game & Watch (SD or USB)
es: Descargar Game & Watch (SD o USB)
fr: Telecharger les Game & Watch (SD ou USB)
de: Game & Watch laden (SD oder USB)

it: Aggiorna il Main MiSTer beta (poi riavvio)
en: Update the MiSTer Main beta (then restart)
es: Actualizar el Main MiSTer beta (luego reinicio)
fr: Mettre a jour le Main MiSTer beta (puis redemarrage)
de: Main MiSTer beta aktualisieren (danach Neustart)

it: Core Single/Dual SDRAM
en: Single/Dual SDRAM cores
es: Cores Single/Dual SDRAM
fr: Cores Single/Dual SDRAM
de: Single/Dual-SDRAM-Cores

it: Elimina i vecchi file .mgl delle console
en: Delete the old console .mgl files
es: Borrar los viejos archivos .mgl de consolas
fr: Effacer les anciens fichiers .mgl des consoles
de: Alte .mgl-Dateien der Konsolen loeschen

it: Elimina i core obsoleti
en: Delete obsolete cores
es: Borrar los cores obsoletos
fr: Effacer les cores obsoletes
de: Veraltete Cores loeschen

it: Elimina altri file inutili (vecchie versioni)
en: Delete other useless files (old versions)
es: Borrar otros archivos inutiles (versiones viejas)
fr: Effacer d'autres fichiers inutiles (vieilles versions)
de: Andere unnoetige Dateien loeschen (alte Versionen)

it: Cartella Essential
en: Essential folder
es: Carpeta Essential
fr: Dossier Essential
de: Ordner Essential

it: Menu Insert-Coin nella radice (non in _Arcade)
en: Insert-Coin menu in the root (not in _Arcade)
es: Menu Insert-Coin en la raiz (no en _Arcade)
fr: Menu Insert-Coin a la racine (pas dans _Arcade)
de: Insert-Coin-Menue im Hauptordner (nicht in _Arcade)

it: Cartelle per sistema
en: Folders by system
es: Carpetas por sistema
fr: Dossiers par systeme
de: Ordner nach System

it: Cartelle per genere
en: Folders by genre
es: Carpetas por genero
fr: Dossiers par genre
de: Ordner nach Genre

it: Sottocartelle per produttore
en: Subfolders by manufacturer
es: Subcarpetas por fabricante
fr: Sous-dossiers par fabricant
de: Unterordner nach Hersteller

it: Genere: Action
en: Genre: Action
es: Genero: Accion
fr: Genre : Action
de: Genre: Action

it: Genere: Beat em up
en: Genre: Beat em up
es: Genero: Beat em up
fr: Genre : Beat em up
de: Genre: Beat em up

it: Genere: Orizzontali
en: Genre: Horizontal
es: Genero: Horizontales
fr: Genre : Horizontaux
de: Genre: Horizontal

it: Cartella Novita
en: Newest folder
es: Carpeta Novedades
fr: Dossier Nouveautes
de: Ordner Neuheiten

it: Genere: Puzzle
en: Genre: Puzzle
es: Genero: Puzzle
fr: Genre : Puzzle
de: Genre: Puzzle

it: Genere: Sport
en: Genre: Sport
es: Genero: Deportes
fr: Genre : Sport
de: Genre: Sport

it: Genere: Sparatutto orizzontali
en: Genre: Horizontal shooters
es: Genero: Disparos horizontales
fr: Genre : Tir horizontal
de: Genre: Shooter horizontal

it: Genere: Sparatutto verticali
en: Genre: Vertical shooters
es: Genero: Disparos verticales
fr: Genre : Tir vertical
de: Genre: Shooter vertikal

it: Genere: Verticali
en: Genre: Vertical
es: Genero: Verticales
fr: Genre : Verticaux
de: Genre: Vertikal

it: Genere: Picchiaduro
en: Genre: Fighting
es: Genero: Lucha
fr: Genre : Combat
de: Genre: Kampfspiele

it: Genere: Run and gun orizzontali
en: Genre: Horizontal run and gun
es: Genero: Run and gun horizontales
fr: Genre : Run and gun horizontaux
de: Genre: Run and gun horizontal

it: Genere: Run and gun verticali
en: Genre: Vertical run and gun
es: Genero: Run and gun verticales
fr: Genre : Run and gun verticaux
de: Genre: Run and gun vertikal

it: opzione sconosciuta: {1}
en: unknown option: {1}
es: opcion desconocida: {1}
fr: option inconnue : {1}
de: unbekannte Option: {1}

it: valore non valido: {1}
en: value not valid: {1}
es: valor no valido: {1}
fr: valeur non valide : {1}
de: ungueltiger Wert: {1}

it: cartella Insert-Coin non trovata ({1})
en: Insert-Coin folder not found ({1})
es: carpeta de Insert-Coin no encontrada ({1})
fr: dossier Insert-Coin introuvable ({1})
de: Insert-Coin-Ordner nicht gefunden ({1})

it: scrittura di setup.ini non riuscita
en: could not write setup.ini
es: no se pudo escribir setup.ini
fr: echec de l'ecriture de setup.ini
de: setup.ini konnte nicht geschrieben werden

it: MiSTer usa gia' {1}, che ha la precedenza su {2}: i file scaricati in {2} non verrebbero visti. Scegli il dispositivo di {1}.
en: MiSTer already uses {1}, which has priority over {2}: files downloaded to {2} would not be seen. Choose the device of {1}.
es: MiSTer ya usa {1}, que tiene prioridad sobre {2}: los archivos descargados en {2} no se verian. Elige el dispositivo de {1}.
fr: MiSTer utilise deja {1}, prioritaire sur {2} : les fichiers telecharges dans {2} ne seraient pas vus. Choisissez le peripherique de {1}.
de: MiSTer benutzt schon {1}, das Vorrang vor {2} hat: Dateien in {2} wuerden nicht gesehen. Das Geraet von {1} waehlen.

it: Copia %d di %d: %s
en: Copying %d of %d: %s
es: Copia %d de %d: %s
fr: Copie %d sur %d : %s
de: Kopie %d von %d: %s

it: copia diversa dall originale
en: the copy differs from the original
es: la copia es distinta del original
fr: la copie differe de l'original
de: Kopie weicht vom Original ab

it: ERRORE copia %s: %s
en: ERROR copying %s: %s
es: ERROR al copiar %s: %s
fr: ERREUR de copie %s : %s
de: FEHLER beim Kopieren von %s: %s

it: romsets.xml: download non riuscito (file attuale tenuto)
en: romsets.xml: download failed (current file kept)
es: romsets.xml: descarga fallida (se conserva el archivo actual)
fr: romsets.xml : echec du telechargement (fichier actuel garde)
de: romsets.xml: Download fehlgeschlagen (aktuelle Datei behalten)

it: romsets.xml: gia' aggiornato
en: romsets.xml: already up to date
es: romsets.xml: ya actualizado
fr: romsets.xml : deja a jour
de: romsets.xml: schon aktuell

it: romsets.xml: aggiornato ({1}/romsets.xml)
en: romsets.xml: updated ({1}/romsets.xml)
es: romsets.xml: actualizado ({1}/romsets.xml)
fr: romsets.xml : mis a jour ({1}/romsets.xml)
de: romsets.xml: aktualisiert ({1}/romsets.xml)

it: aggiornato
en: updated
es: actualizado
fr: mis a jour
de: aktualisiert

it: ERRORE: {1} ({2}) non e' montato.
en: ERROR: {1} ({2}) is not mounted.
es: ERROR: {1} ({2}) no esta montado.
fr: ERREUR : {1} ({2}) n'est pas monte.
de: FEHLER: {1} ({2}) ist nicht eingebunden.

it: {1} non montato
en: {1} not mounted
es: {1} no montado
fr: {1} non monte
de: {1} nicht eingebunden

it: ERRORE: {1} contiene file: vanno prima copiati in {2} (non confermato).
en: ERROR: {1} contains files: they must first be copied to {2} (not confirmed).
es: ERROR: {1} contiene archivos: antes hay que copiarlos en {2} (no confirmado).
fr: ERREUR : {1} contient des fichiers : il faut d'abord les copier dans {2} (non confirme).
de: FEHLER: {1} enthaelt Dateien: sie muessen zuerst nach {2} kopiert werden (nicht bestaetigt).

it: ERRORE: impossibile creare {1}
en: ERROR: cannot create {1}
es: ERROR: no se puede crear {1}
fr: ERREUR : impossible de creer {1}
de: FEHLER: {1} kann nicht angelegt werden

it: ERRORE: test di scrittura/lettura fallito su {1}
en: ERROR: write/read test failed on {1}
es: ERROR: la prueba de escritura/lectura fallo en {1}
fr: ERREUR : echec du test d'ecriture/lecture sur {1}
de: FEHLER: Schreib-/Lesetest auf {1} fehlgeschlagen

it: Copia dei file di {1} in {2} (MiSTer usera' la nuova cartella)...
en: Copying the files of {1} to {2} (MiSTer will use the new folder)...
es: Copia de los archivos de {1} en {2} (MiSTer usara la carpeta nueva)...
fr: Copie des fichiers de {1} dans {2} (MiSTer utilisera le nouveau dossier)...
de: Dateien aus {1} werden nach {2} kopiert (MiSTer benutzt dann den neuen Ordner)...

it: Copiati {1}, gia' presenti {2}, errori {3}
en: Copied {1}, already present {2}, errors {3}
es: Copiados {1}, ya presentes {2}, errores {3}
fr: Copies {1}, deja presents {2}, erreurs {3}
de: Kopiert {1}, schon vorhanden {2}, Fehler {3}

it: ERRORE: copia non completa: download annullato, nulla cancellato.
en: ERROR: copy not complete: download cancelled, nothing deleted.
es: ERROR: copia incompleta: descarga cancelada, no se ha borrado nada.
fr: ERREUR : copie incomplete : telechargement annule, rien n'a ete efface.
de: FEHLER: Kopie unvollstaendig: Download abgebrochen, nichts geloescht.

it: copia da {1} non completa
en: copy from {1} not complete
es: copia de {1} incompleta
fr: copie de {1} incomplete
de: Kopie aus {1} unvollstaendig

it: da {1}: {2} copiati (originali non cancellati)
en: from {1}: {2} copied (originals not deleted)
es: de {1}: {2} copiados (originales no borrados)
fr: de {1} : {2} copies (originaux non effaces)
de: aus {1}: {2} kopiert (Originale nicht geloescht)

it: ERRORE: elenco {1} non disponibile ({2})
en: ERROR: {1} list not available ({2})
es: ERROR: lista {1} no disponible ({2})
fr: ERREUR : liste {1} non disponible ({2})
de: FEHLER: Liste {1} nicht verfuegbar ({2})

it: ERRORE: spazio insufficiente su {1}: servono {2}, liberi {3}.
en: ERROR: not enough space on {1}: {2} needed, {3} free.
es: ERROR: espacio insuficiente en {1}: hacen falta {2}, libres {3}.
fr: ERREUR : espace insuffisant sur {1} : il faut {2}, libre {3}.
de: FEHLER: zu wenig Platz auf {1}: {2} noetig, {3} frei.

it: {1} in {2} ({3} file nell'elenco Insert-Coin)
en: {1} in {2} ({3} files in the Insert-Coin list)
es: {1} en {2} ({3} archivos en la lista de Insert-Coin)
fr: {1} dans {2} ({3} fichiers dans la liste Insert-Coin)
de: {1} in {2} ({3} Dateien in der Insert-Coin-Liste)

it: {1} {2} di {3}: {4}\nscaricati {5} - presenti {6} - errori {7}
en: {1} {2} of {3}: {4}\ndownloaded {5} - present {6} - errors {7}
es: {1} {2} de {3}: {4}\ndescargados {5} - presentes {6} - errores {7}
fr: {1} {2} sur {3} : {4}\ntelecharges {5} - presents {6} - erreurs {7}
de: {1} {2} von {3}: {4}\ngeladen {5} - vorhanden {6} - Fehler {7}

it: {1}: copiato da {2}
en: {1}: copied from {2}
es: {1}: copiado de {2}
fr: {1} : copie depuis {2}
de: {1}: aus {2} kopiert

it: copiato da {1}
en: copied from {1}
es: copiado de {1}
fr: copie depuis {1}
de: aus {1} kopiert

it: {1}: ERRORE: {2}
en: {1}: ERROR: {2}
es: {1}: ERROR: {2}
fr: {1} : ERREUR : {2}
de: {1}: FEHLER: {2}

it: Fine {1}: {2} scaricati e verificati, {3} copiati dalla cartella mame, {4} gia' presenti, {5} errori.
en: {1} finished: {2} downloaded and checked, {3} copied from the mame folder, {4} already present, {5} errors.
es: Fin de {1}: {2} descargados y comprobados, {3} copiados de la carpeta mame, {4} ya presentes, {5} errores.
fr: Fin de {1} : {2} telecharges et verifies, {3} copies depuis le dossier mame, {4} deja presents, {5} erreurs.
de: {1} fertig: {2} geladen und geprueft, {3} aus dem mame-Ordner kopiert, {4} schon vorhanden, {5} Fehler.

it: Non scaricati: {1}
en: Not downloaded: {1}
es: No descargados: {1}
fr: Non telecharges : {1}
de: Nicht geladen: {1}

it: {1}: {2} scaricati, {3} copiati, {4} presenti, {5} errori
en: {1}: {2} downloaded, {3} copied, {4} present, {5} errors
es: {1}: {2} descargados, {3} copiados, {4} presentes, {5} errores
fr: {1} : {2} telecharges, {3} copies, {4} presents, {5} erreurs
de: {1}: {2} geladen, {3} kopiert, {4} vorhanden, {5} Fehler

it: Main MiSTer: download non riuscito (nulla cambiato)
en: Main MiSTer: download failed (nothing changed)
es: Main MiSTer: descarga fallida (sin cambios)
fr: Main MiSTer : echec du telechargement (rien n'a change)
de: Main MiSTer: Download fehlgeschlagen (nichts geaendert)

it: Main MiSTer: file scaricato non valido (nulla cambiato)
en: Main MiSTer: downloaded file not valid (nothing changed)
es: Main MiSTer: archivo descargado no valido (sin cambios)
fr: Main MiSTer : fichier telecharge non valide (rien n'a change)
de: Main MiSTer: geladene Datei ungueltig (nichts geaendert)

it: file non valido
en: file not valid
es: archivo no valido
fr: fichier non valide
de: ungueltige Datei

it: Main MiSTer: gia' aggiornato
en: Main MiSTer: already up to date
es: Main MiSTer: ya actualizado
fr: Main MiSTer : deja a jour
de: Main MiSTer: schon aktuell

it: Main MiSTer: installazione non riuscita
en: Main MiSTer: installation failed
es: Main MiSTer: instalacion fallida
fr: Main MiSTer : echec de l'installation
de: Main MiSTer: Installation fehlgeschlagen

it: Main MiSTer aggiornato (il precedente e' in {1}.bak). Serve un riavvio.
en: Main MiSTer updated (the previous one is in {1}.bak). A restart is needed.
es: Main MiSTer actualizado (el anterior esta en {1}.bak). Hace falta reiniciar.
fr: Main MiSTer mis a jour (le precedent est dans {1}.bak). Un redemarrage est necessaire.
de: Main MiSTer aktualisiert (der alte liegt in {1}.bak). Ein Neustart ist noetig.

it: aggiornato, precedente in MiSTer.bak
en: updated, previous one in MiSTer.bak
es: actualizado, el anterior en MiSTer.bak
fr: mis a jour, precedent dans MiSTer.bak
de: aktualisiert, alter in MiSTer.bak

it: elenco troppo grande
en: list too big
es: lista demasiado grande
fr: liste trop grande
de: Liste zu gross

it: elenco illeggibile: %s
en: unreadable list: %s
es: lista ilegible: %s
fr: liste illisible : %s
de: Liste unlesbar: %s

it: elenco non di Insert-Coin
en: not an Insert-Coin list
es: la lista no es de Insert-Coin
fr: la liste n'est pas d'Insert-Coin
de: keine Insert-Coin-Liste

it: indirizzo dei file non ammesso
en: address of the files not allowed
es: direccion de los archivos no permitida
fr: adresse des fichiers non autorisee
de: Adresse der Dateien nicht erlaubt

it: elenco file non valido
en: file list not valid
es: lista de archivos no valida
fr: liste de fichiers non valide
de: ungueltige Dateiliste

it: percorso non ammesso: %r
en: path not allowed: %r
es: ruta no permitida: %r
fr: chemin non autorise : %r
de: Pfad nicht erlaubt: %r

it: MD5 non valido: %s
en: MD5 not valid: %s
es: MD5 no valido: %s
fr: MD5 non valide : %s
de: ungueltige MD5: %s

it: dimensione non valida: %s
en: size not valid: %s
es: dimension no valida: %s
fr: taille non valide : %s
de: ungueltige Groesse: %s

it: indirizzo non ammesso: %s
en: address not allowed: %s
es: direccion no permitida: %s
fr: adresse non autorisee : %s
de: Adresse nicht erlaubt: %s

it: percorso fuori dalla scheda: %s
en: path outside the card: %s
es: ruta fuera de la tarjeta: %s
fr: chemin hors de la carte : %s
de: Pfad ausserhalb der Karte: %s

it: al posto del file c'e' una cartella: %s
en: there is a folder in place of the file: %s
es: hay una carpeta en lugar del archivo: %s
fr: il y a un dossier a la place du fichier : %s
de: statt der Datei gibt es einen Ordner: %s

it: names.ini non creato
en: names.ini not created
es: names.ini no creado
fr: names.ini non cree
de: names.ini nicht angelegt

it: Python non trovato: impossibile leggere l'elenco di Insert-Coin.
en: Python not found: cannot read the Insert-Coin list.
es: Python no encontrado: no se puede leer la lista de Insert-Coin.
fr: Python introuvable : impossible de lire la liste d'Insert-Coin.
de: Python nicht gefunden: Insert-Coin-Liste nicht lesbar.

it: Scarico l'elenco ufficiale dei file di Insert-Coin...
en: Downloading the official list of the Insert-Coin files...
es: Descargando la lista oficial de archivos de Insert-Coin...
fr: Telechargement de la liste officielle des fichiers Insert-Coin...
de: Offizielle Liste der Insert-Coin-Dateien wird geladen...

it: Elenco di Insert-Coin non scaricato (connessione internet?). Nulla e' stato cambiato.
en: Insert-Coin list not downloaded (internet connection?). Nothing was changed.
es: Lista de Insert-Coin no descargada (conexion a internet?). No se ha cambiado nada.
fr: Liste d'Insert-Coin non telechargee (connexion internet ?). Rien n'a ete change.
de: Insert-Coin-Liste nicht geladen (Internetverbindung?). Nichts wurde geaendert.

it: elenco non scaricato
en: list not downloaded
es: lista no descargada
fr: liste non telechargee
de: Liste nicht geladen

it: Elenco di Insert-Coin rifiutato: {1}. Nulla e' stato cambiato.
en: Insert-Coin list refused: {1}. Nothing was changed.
es: Lista de Insert-Coin rechazada: {1}. No se ha cambiado nada.
fr: Liste d'Insert-Coin refusee : {1}. Rien n'a ete change.
de: Insert-Coin-Liste abgelehnt: {1}. Nichts wurde geaendert.

it: elenco rifiutato
en: list refused
es: lista rechazada
fr: liste refusee
de: Liste abgelehnt

it: Insert-Coin: file {1} di {2}\n{3}
en: Insert-Coin: file {1} of {2}\n{3}
es: Insert-Coin: archivo {1} de {2}\n{3}
fr: Insert-Coin : fichier {1} sur {2}\n{3}
de: Insert-Coin: Datei {1} von {2}\n{3}

it: ERRORE cartella: {1}
en: ERROR folder: {1}
es: ERROR de carpeta: {1}
fr: ERREUR dossier : {1}
de: FEHLER Ordner: {1}

it: ERRORE download: {1}
en: ERROR download: {1}
es: ERROR de descarga: {1}
fr: ERREUR telechargement : {1}
de: FEHLER Download: {1}

it: ERRORE controllo MD5: {1} (file scartato)
en: ERROR MD5 check: {1} (file discarded)
es: ERROR de control MD5: {1} (archivo descartado)
fr: ERREUR controle MD5 : {1} (fichier ecarte)
de: FEHLER MD5-Pruefung: {1} (Datei verworfen)

it: MD5 diverso
en: different MD5
es: MD5 distinto
fr: MD5 different
de: andere MD5

it: NUOVO: {1}
en: NEW: {1}
es: NUEVO: {1}
fr: NOUVEAU : {1}
de: NEU: {1}

it: AGGIORNATO: {1}
en: UPDATED: {1}
es: ACTUALIZADO: {1}
fr: MIS A JOUR : {1}
de: AKTUALISIERT: {1}

it: ERRORE scrittura: {1}
en: ERROR writing: {1}
es: ERROR de escritura: {1}
fr: ERREUR d'ecriture : {1}
de: FEHLER beim Schreiben: {1}

it: Insert-Coin: impostazioni (setup.ini, names.ini)...
en: Insert-Coin: settings (setup.ini, names.ini)...
es: Insert-Coin: ajustes (setup.ini, names.ini)...
fr: Insert-Coin : reglages (setup.ini, names.ini)...
de: Insert-Coin: Einstellungen (setup.ini, names.ini)...

it: Attenzione: setup.ini / names.ini non preparati ({1}).
en: Warning: setup.ini / names.ini not prepared ({1}).
es: Atencion: setup.ini / names.ini no preparados ({1}).
fr: Attention : setup.ini / names.ini non prepares ({1}).
de: Achtung: setup.ini / names.ini nicht vorbereitet ({1}).

it: Insert-Coin: fatto
en: Insert-Coin: done
es: Insert-Coin: hecho
fr: Insert-Coin : termine
de: Insert-Coin: fertig

it: File di Insert-Coin: elenco ufficiale di {1} file.
en: Insert-Coin files: official list of {1} files.
es: Archivos de Insert-Coin: lista oficial de {1} archivos.
fr: Fichiers d'Insert-Coin : liste officielle de {1} fichiers.
de: Insert-Coin-Dateien: offizielle Liste mit {1} Dateien.

it: Risultato: {1} nuovi, {2} aggiornati, {3} gia' a posto, {4} errori.
en: Result: {1} new, {2} updated, {3} already fine, {4} errors.
es: Resultado: {1} nuevos, {2} actualizados, {3} ya correctos, {4} errores.
fr: Resultat : {1} nouveaux, {2} mis a jour, {3} deja en ordre, {4} erreurs.
de: Ergebnis: {1} neu, {2} aktualisiert, {3} schon in Ordnung, {4} Fehler.

it: Le versioni precedenti dei file aggiornati sono in {1}
en: The previous versions of the updated files are in {1}
es: Las versiones anteriores de los archivos actualizados estan en {1}
fr: Les versions precedentes des fichiers mis a jour sont dans {1}
de: Die alten Versionen der aktualisierten Dateien liegen in {1}

it: {1} nuovi, {2} aggiornati, {3} uguali, {4} errori
en: {1} new, {2} updated, {3} the same, {4} errors
es: {1} nuevos, {2} actualizados, {3} iguales, {4} errores
fr: {1} nouveaux, {2} mis a jour, {3} identiques, {4} erreurs
de: {1} neu, {2} aktualisiert, {3} gleich, {4} Fehler

it: Installa / aggiorna Insert-Coin
en: Install / update Insert-Coin
es: Instalar / actualizar Insert-Coin
fr: Installer / mettre a jour Insert-Coin
de: Insert-Coin installieren / aktualisieren

it: File di Insert-Coin: esito
en: Insert-Coin files: result
es: Archivos de Insert-Coin: resultado
fr: Fichiers d'Insert-Coin : resultat
de: Insert-Coin-Dateien: Ergebnis

it: run.sh di Insert-Coin non trovato in {1}
en: run.sh of Insert-Coin not found in {1}
es: run.sh de Insert-Coin no encontrado en {1}
fr: run.sh d'Insert-Coin introuvable dans {1}
de: run.sh von Insert-Coin nicht gefunden in {1}

it: setup.ini non pronto
en: setup.ini not ready
es: setup.ini no esta listo
fr: setup.ini n'est pas pret
de: setup.ini nicht bereit

it: uscita {1}
en: exit code {1}
es: salida {1}
fr: sortie {1}
de: Ende-Code {1}

it: === File di Insert-Coin (elenco ufficiale) ===
en: === Insert-Coin files (official list) ===
es: === Archivos de Insert-Coin (lista oficial) ===
fr: === Fichiers d'Insert-Coin (liste officielle) ===
de: === Insert-Coin-Dateien (offizielle Liste) ===

it: Insert-Coin non installato: aggiornamento annullato.
en: Insert-Coin not installed: update cancelled.
es: Insert-Coin no instalado: actualizacion cancelada.
fr: Insert-Coin non installe : mise a jour annulee.
de: Insert-Coin nicht installiert: Aktualisierung abgebrochen.

it: Proseguo con i file di Insert-Coin gia' installati.
en: Going on with the Insert-Coin files already installed.
es: Sigo con los archivos de Insert-Coin ya instalados.
fr: On continue avec les fichiers Insert-Coin deja installes.
de: Weiter mit den schon installierten Insert-Coin-Dateien.

it: === Aggiornamento Insert-Coin (run.sh) ===
en: === Insert-Coin update (run.sh) ===
es: === Actualizacion de Insert-Coin (run.sh) ===
fr: === Mise a jour d'Insert-Coin (run.sh) ===
de: === Insert-Coin-Aktualisierung (run.sh) ===

it: run.sh di Insert-Coin terminato con errori.
en: run.sh of Insert-Coin ended with errors.
es: run.sh de Insert-Coin ha terminado con errores.
fr: run.sh d'Insert-Coin s'est termine avec des erreurs.
de: run.sh von Insert-Coin endete mit Fehlern.

it: === ROM MAME ===
en: === MAME ROMs ===
es: === ROM MAME ===
fr: === ROM MAME ===
de: === MAME-ROMs ===

it: === ROM Neo Geo ===
en: === Neo Geo ROMs ===
es: === ROM Neo Geo ===
fr: === ROM Neo Geo ===
de: === Neo-Geo-ROMs ===

it: aggiornamento completo: {1}
en: full update: {1}
es: actualizacion completa: {1}
fr: mise a jour complete : {1}
de: volle Aktualisierung: {1}

it: senza errori
en: without errors
es: sin errores
fr: sans erreurs
de: ohne Fehler

it: con errori
en: with errors
es: con errores
fr: avec des erreurs
de: mit Fehlern

it: 15 kHz NTSC 60 Hz - 640x240p, testo 80x30 (consigliata)
en: 15 kHz NTSC 60 Hz - 640x240p, text 80x30 (recommended)
es: 15 kHz NTSC 60 Hz - 640x240p, texto 80x30 (recomendado)
fr: 15 kHz NTSC 60 Hz - 640x240p, texte 80x30 (conseille)
de: 15 kHz NTSC 60 Hz - 640x240p, Text 80x30 (empfohlen)

it: 15 kHz PAL 50 Hz - 640x288p (non piu offerta: rompe la grafica)
en: 15 kHz PAL 50 Hz - 640x288p (no longer offered: it breaks the picture)
es: 15 kHz PAL 50 Hz - 640x288p (ya no se ofrece: rompe la imagen)
fr: 15 kHz PAL 50 Hz - 640x288p (plus propose : casse l'image)
de: 15 kHz PAL 50 Hz - 640x288p (nicht mehr angeboten: stoert das Bild)

it: 31 kHz VGA 60 Hz - 640x480p, testo 80x30
en: 31 kHz VGA 60 Hz - 640x480p, text 80x30
es: 31 kHz VGA 60 Hz - 640x480p, texto 80x30
fr: 31 kHz VGA 60 Hz - 640x480p, texte 80x30
de: 31 kHz VGA 60 Hz - 640x480p, Text 80x30

it: 31 kHz VGA 50 Hz - 640x576p (non piu offerta: rompe la grafica)
en: 31 kHz VGA 50 Hz - 640x576p (no longer offered: it breaks the picture)
es: 31 kHz VGA 50 Hz - 640x576p (ya no se ofrece: rompe la imagen)
fr: 31 kHz VGA 50 Hz - 640x576p (plus propose : casse l'image)
de: 31 kHz VGA 50 Hz - 640x576p (nicht mehr angeboten: stoert das Bild)

it: impostazione sconosciuta
en: unknown setting
es: ajuste desconocido
fr: reglage inconnu
de: unbekannte Einstellung

it: scrittura di MiSTer.ini non riuscita
en: could not write MiSTer.ini
es: no se pudo escribir MiSTer.ini
fr: echec de l'ecriture de MiSTer.ini
de: MiSTer.ini konnte nicht geschrieben werden

it: impostazione {1}
en: setting {1}
es: ajuste {1}
fr: reglage {1}
de: Einstellung {1}

it: impostazione CRT non confermata: tornato tutto com'era
en: CRT setting not confirmed: everything is back as it was
es: ajuste CRT no confirmado: todo vuelve a estar como antes
fr: reglage CRT non confirme : tout est revenu comme avant
de: CRT-Einstellung nicht bestaetigt: alles ist wieder wie vorher

it: non confermata entro il tempo: tornato tutto com'era
en: not confirmed in time: everything is back as it was
es: no confirmado a tiempo: todo vuelve a estar como antes
fr: non confirme a temps : tout est revenu comme avant
de: nicht rechtzeitig bestaetigt: alles ist wieder wie vorher

it: Impostazioni CRT: prova
en: CRT settings: test
es: Ajustes CRT: prueba
fr: Reglages CRT : essai
de: CRT-Einstellungen: Test

it: Tieni
en: Keep
es: Mantener
fr: Garder
de: Behalten

it: Annulla
en: Cancel
es: Cancelar
fr: Annuler
de: Abbrechen

it: Nuova impostazione:\n{1}\n\nSi vede bene? Scegli "Tieni" entro {2} secondi per salvarla.\nSe non fai nulla tutto torna come prima.
en: New setting:\n{1}\n\nDoes it look right? Choose "Keep" within {2} seconds to save it.\nIf you do nothing everything goes back as before.
es: Nuevo ajuste:\n{1}\n\nSe ve bien? Elige "Mantener" antes de {2} segundos para guardarlo.\nSi no haces nada todo vuelve a estar como antes.
fr: Nouveau reglage :\n{1}\n\nL'image est bonne ? Choisissez "Garder" dans les {2} secondes pour l'enregistrer.\nSi vous ne faites rien, tout redevient comme avant.
de: Neue Einstellung:\n{1}\n\nIst das Bild gut? Innerhalb von {2} Sekunden "Behalten" waehlen, um sie zu speichern.\nOhne Eingabe wird alles wieder wie vorher.

it: Nuova impostazione: {1}
en: New setting: {1}
es: Nuevo ajuste: {1}
fr: Nouveau reglage : {1}
de: Neue Einstellung: {1}

it: Si vede bene? Scrivi s e INVIO entro {1} secondi per tenerla:
en: Does it look right? Type y and ENTER within {1} seconds to keep it:
es: Se ve bien? Escribe s e INTRO antes de {1} segundos para mantenerlo:
fr: L'image est bonne ? Tapez o et ENTREE dans les {1} secondes pour le garder :
de: Ist das Bild gut? Innerhalb von {1} Sekunden j und ENTER eingeben, um sie zu behalten:

it: Disattivata (console come su HDMI)
en: Off (console as on HDMI)
es: Desactivado (consola como en HDMI)
fr: Desactive (console comme sur HDMI)
de: Aus (Konsole wie auf HDMI)

it: Personalizzata (valori nel blocco CRT di MiSTer.ini)
en: Custom (values in the CRT block of MiSTer.ini)
es: Personalizado (valores en el bloque CRT de MiSTer.ini)
fr: Personnalise (valeurs dans le bloc CRT de MiSTer.ini)
de: Eigene Werte (im CRT-Block von MiSTer.ini)

it: Impostazioni CRT
en: CRT settings
es: Ajustes CRT
fr: Reglages CRT
de: CRT-Einstellungen

it: In MiSTer.ini e' attivo vga_scaler={1} / direct_video={2}:\nl'uscita VGA copia quella HDMI e la console CRT di MiSTer non si puo' usare.\nPer usare queste impostazioni metti vga_scaler=0 e direct_video=0.
en: MiSTer.ini has vga_scaler={1} / direct_video={2}:\nthe VGA output copies the HDMI one and the MiSTer CRT console cannot be used.\nTo use these settings put vga_scaler=0 and direct_video=0.
es: En MiSTer.ini esta activo vga_scaler={1} / direct_video={2}:\nla salida VGA copia la HDMI y no se puede usar la consola CRT de MiSTer.\nPara usar estos ajustes pon vga_scaler=0 y direct_video=0.
fr: Dans MiSTer.ini il y a vga_scaler={1} / direct_video={2} :\nla sortie VGA copie la sortie HDMI et la console CRT de MiSTer est inutilisable.\nPour utiliser ces reglages mettez vga_scaler=0 et direct_video=0.
de: In MiSTer.ini steht vga_scaler={1} / direct_video={2}:\nder VGA-Ausgang kopiert HDMI und die CRT-Konsole von MiSTer geht nicht.\nFuer diese Einstellungen vga_scaler=0 und direct_video=0 setzen.

it: ATTENZIONE: 31 kHz e' per monitor VGA.\nUn televisore o un monitor arcade solo 15 kHz non lo visualizza e i CRT piu' vecchi possono soffrirne.\n\nIl tuo schermo accetta 31 kHz?
en: WARNING: 31 kHz is for VGA monitors.\nA TV or an arcade monitor with 15 kHz only cannot show it, and older CRTs may be harmed.\n\nDoes your screen accept 31 kHz?
es: ATENCION: 31 kHz es para monitores VGA.\nUn televisor o un monitor arcade de solo 15 kHz no lo muestra y los CRT mas viejos pueden sufrir.\n\nTu pantalla acepta 31 kHz?
fr: ATTENTION : 31 kHz est pour les moniteurs VGA.\nUne television ou un moniteur arcade 15 kHz seulement ne l'affiche pas et les vieux CRT peuvent en souffrir.\n\nVotre ecran accepte-t-il 31 kHz ?
de: ACHTUNG: 31 kHz ist fuer VGA-Monitore.\nEin Fernseher oder Arcade-Monitor mit nur 15 kHz zeigt es nicht an, und aeltere CRTs koennen Schaden nehmen.\n\nVertraegt dein Bildschirm 31 kHz?

it: Questa scelta cambia la frequenza video del menu:\nil menu di MiSTer si riavvia con la nuova impostazione.\n\nSe lo schermo si vede bene riapri questo script entro {1} secondi e conferma con "Tieni".\nSe non lo fai, dopo {1} secondi tutto torna da solo come prima.\n\nProcedo?
en: This choice changes the video frequency of the menu:\nthe MiSTer menu restarts with the new setting.\n\nIf the picture is good, open this script again within {1} seconds and confirm with "Keep".\nIf you do not, after {1} seconds everything goes back by itself.\n\nGo on?
es: Esta opcion cambia la frecuencia de video del menu:\nel menu de MiSTer se reinicia con el nuevo ajuste.\n\nSi la pantalla se ve bien vuelve a abrir este script antes de {1} segundos y confirma con "Mantener".\nSi no lo haces, a los {1} segundos todo vuelve solo a como estaba.\n\nContinuo?
fr: Ce choix change la frequence video du menu :\nle menu de MiSTer redemarre avec le nouveau reglage.\n\nSi l'image est bonne, rouvrez ce script dans les {1} secondes et confirmez avec "Garder".\nSinon, apres {1} secondes tout redevient comme avant.\n\nContinuer ?
de: Diese Wahl aendert die Videofrequenz des Menues:\ndas MiSTer-Menue startet mit der neuen Einstellung neu.\n\nIst das Bild gut, dieses Script innerhalb von {1} Sekunden wieder oeffnen und mit "Behalten" bestaetigen.\nSonst wird nach {1} Sekunden alles von selbst wie vorher.\n\nFortfahren?

it: Riavvio del menu con: {1}
en: Restarting the menu with: {1}
es: Reinicio del menu con: {1}
fr: Redemarrage du menu avec : {1}
de: Menue startet neu mit: {1}

it: Riapri lo script entro {1} secondi per confermare.
en: Open the script again within {1} seconds to confirm.
es: Vuelve a abrir el script antes de {1} segundos para confirmar.
fr: Rouvrez le script dans les {1} secondes pour confirmer.
de: Das Script innerhalb von {1} Sekunden wieder oeffnen, um zu bestaetigen.

it: Togliere le impostazioni CRT da MiSTer.ini?\nLa console tornera' come su HDMI dal prossimo avvio del menu.
en: Remove the CRT settings from MiSTer.ini?\nThe console will be as on HDMI from the next start of the menu.
es: Quitar los ajustes CRT de MiSTer.ini?\nLa consola volvera a ser como en HDMI desde el proximo arranque del menu.
fr: Enlever les reglages CRT de MiSTer.ini ?\nLa console redeviendra comme sur HDMI au prochain demarrage du menu.
de: CRT-Einstellungen aus MiSTer.ini entfernen?\nDie Konsole ist ab dem naechsten Start des Menues wieder wie auf HDMI.

it: Impostazioni CRT tolte. Valgono dal prossimo avvio del menu.
en: CRT settings removed. It takes effect the next time the menu starts.
es: Ajustes CRT quitados. Vale desde el proximo arranque del menu.
fr: Reglages CRT enleves. Valable au prochain demarrage du menu.
de: CRT-Einstellungen entfernt. Gilt ab dem naechsten Start des Menues.

it: Prova dal vivo non disponibile (MiSTer non risponde ai comandi video).\nSalvare comunque "{1}"? Vale dal prossimo avvio del menu.
en: Live test not available (MiSTer does not answer to the video commands).\nSave "{1}" anyway? It takes effect the next time the menu starts.
es: Prueba en directo no disponible (MiSTer no responde a los comandos de video).\nGuardar igualmente "{1}"? Vale desde el proximo arranque del menu.
fr: Essai en direct non disponible (MiSTer ne repond pas aux commandes video).\nEnregistrer quand meme "{1}" ? Valable au prochain demarrage du menu.
de: Live-Test nicht moeglich (MiSTer antwortet nicht auf Videobefehle).\n"{1}" trotzdem speichern? Gilt ab dem naechsten Start des Menues.

it: Salvata: {1}\n(blocco [Menu] in fondo a MiSTer.ini: vale solo per il menu e gli script, non per i core).
en: Saved: {1}\n([Menu] block at the end of MiSTer.ini: only for the menu and the scripts, not for the cores).
es: Guardado: {1}\n(bloque [Menu] al final de MiSTer.ini: vale solo para el menu y los scripts, no para los cores).
fr: Enregistre : {1}\n(bloc [Menu] a la fin de MiSTer.ini : seulement pour le menu et les scripts, pas pour les cores).
de: Gespeichert: {1}\n(Block [Menu] am Ende von MiSTer.ini: nur fuer Menue und Scripts, nicht fuer die Cores).

it: prova {1} non confermata: nulla cambiato
en: test {1} not confirmed: nothing changed
es: prueba {1} no confirmada: sin cambios
fr: essai {1} non confirme : rien n'a change
de: Test {1} nicht bestaetigt: nichts geaendert

it: Nessuna modifica: tutto e' tornato come prima.
en: No change: everything is back as before.
es: Sin cambios: todo vuelve a estar como antes.
fr: Aucun changement : tout est redevenu comme avant.
de: Keine Aenderung: alles ist wieder wie vorher.

it: Impostazioni CRT (uscita VGA)
en: CRT settings (VGA output)
es: Ajustes CRT (salida VGA)
fr: Reglages CRT (sortie VGA)
de: CRT-Einstellungen (VGA-Ausgang)

it: Testo grande e progressivo sul CRT per menu e script (HDMI: stessa risoluzione video, testo piu' grande).\nAttuale: {1}\nOgni scelta si prova per {2} secondi: senza conferma tutto torna come prima.\nLe modalita' PAL 50 Hz (288 e 576 righe) non sono offerte: sul MiSTer rompono la grafica.
en: Big, progressive text on the CRT for menu and scripts (HDMI: same video resolution, bigger text).\nNow: {1}\nEvery choice is tested for {2} seconds: if you do not confirm, everything goes back.\nThe PAL 50 Hz modes (288 and 576 lines) are not offered: they break the picture on the MiSTer.
es: Texto grande y progresivo en el CRT para menu y scripts (HDMI: misma resolucion, texto mas grande).\nActual: {1}\nCada opcion se prueba {2} segundos: sin confirmar todo vuelve a estar como antes.\nLos modos PAL 50 Hz (288 y 576 lineas) no se ofrecen: rompen la imagen en la MiSTer.
fr: Texte grand et progressif sur le CRT pour le menu et les scripts (HDMI : meme resolution, texte plus grand).\nActuel : {1}\nChaque choix est essaye {2} secondes : sans confirmation tout redevient comme avant.\nLes modes PAL 50 Hz (288 et 576 lignes) ne sont pas proposes : ils cassent l'image sur la MiSTer.
de: Grosser, progressiver Text auf dem CRT fuer Menue und Scripts (HDMI: gleiche Aufloesung, groesserer Text).\nJetzt: {1}\nJede Wahl wird {2} Sekunden getestet: ohne Bestaetigung wird alles wie vorher.\nPAL 50 Hz (288 und 576 Zeilen) wird nicht angeboten: es stoert das Bild auf der MiSTer.

it: Disattiva (come prima, console come su HDMI)
en: Turn off (as before, console as on HDMI)
es: Desactivar (como antes, consola como en HDMI)
fr: Desactiver (comme avant, console comme sur HDMI)
de: Ausschalten (wie vorher, Konsole wie auf HDMI)

it: Indietro
en: Back
es: Volver
fr: Retour
de: Zurueck

it: Si
en: Yes
es: Si
fr: Oui
de: Ja

it: No
en: No
es: No
fr: Non
de: Nein

it: Esci
en: Exit
es: Salir
fr: Quitter
de: Ende

it: Errore nel salvataggio di {1}
en: Error saving {1}
es: Error al guardar {1}
fr: Erreur en enregistrant {1}
de: Fehler beim Speichern von {1}

it: Gestione risorse non disponibile: serve python3 (c'e' sempre sulla MiSTer).
en: File manager not available: python3 is needed (it is always there on the MiSTer).
es: Gestor de archivos no disponible: hace falta python3 (siempre esta en la MiSTer).
fr: Gestionnaire de fichiers non disponible : il faut python3 (toujours present sur la MiSTer).
de: Dateimanager nicht verfuegbar: python3 fehlt (auf der MiSTer immer vorhanden).

it: Gestione risorse: errore interno (dettagli nel registro tecnico).
en: File manager: internal error (details in the technical log).
es: Gestor de archivos: error interno (detalles en el registro tecnico).
fr: Gestionnaire de fichiers : erreur interne (details dans le journal technique).
de: Dateimanager: interner Fehler (Details im technischen Protokoll).

it: File non trovato: {1}
en: File not found: {1}
es: Archivo no encontrado: {1}
fr: Fichier introuvable : {1}
de: Datei nicht gefunden: {1}

it: Editor non disponibile: serve python3.
en: Editor not available: python3 is needed.
es: Editor no disponible: hace falta python3.
fr: Editeur non disponible : il faut python3.
de: Editor nicht verfuegbar: python3 fehlt.

it: Premi INVIO per continuare...
en: Press ENTER to continue...
es: Pulsa INTRO para continuar...
fr: Appuyez sur ENTREE pour continuer...
de: ENTER druecken, um fortzufahren...

it: Confermi? [s/N]
en: Confirm? [y/N]
es: Confirmas? [s/N]
fr: Confirmer ? [o/N]
de: Bestaetigen? [j/N]

it: Scelta (INVIO = annulla):
en: Choice (ENTER = cancel):
es: Opcion (INTRO = cancelar):
fr: Choix (ENTREE = annuler) :
de: Auswahl (ENTER = abbrechen):

it: Premi INVIO per tornare al menu...
en: Press ENTER to go back to the menu...
es: Pulsa INTRO para volver al menu...
fr: Appuyez sur ENTREE pour revenir au menu...
de: ENTER druecken, um zum Menue zurueckzukehren...

it: Avvio...
en: Starting...
es: Inicio...
fr: Demarrage...
de: Start...

it: SI
en: YES
es: SI
fr: OUI
de: JA

it: NO
en: NO
es: NO
fr: NON
de: NEIN

it:  [ignorato da MiSTer]
en:  [ignored by MiSTer]
es:  [ignorado por MiSTer]
fr:  [ignore par MiSTer]
de:  [von MiSTer ignoriert]

it: {1} [games/mame: {2} file]
en: {1} [games/mame: {2} files]
es: {1} [games/mame: {2} archivos]
fr: {1} [games/mame : {2} fichiers]
de: {1} [games/mame: {2} Dateien]

it: {1} {2}libero {3}{4}
en: {1} {2}free {3}{4}
es: {1} {2}libre {3}{4}
fr: {1} {2}libre {3}{4}
de: {1} {2}frei {3}{4}

it: {1} (predefinita)
en: {1} (default)
es: {1} (predeterminada)
fr: {1} (par defaut)
de: {1} (Standard)

it: Nessuna periferica USB montata in {1}/usbN.\nE' disponibile solo la micro SD.
en: No USB device mounted in {1}/usbN.\nOnly the micro SD is available.
es: Ningun dispositivo USB montado en {1}/usbN.\nSolo esta disponible la micro SD.
fr: Aucun peripherique USB monte dans {1}/usbN.\nSeule la micro SD est disponible.
de: Kein USB-Geraet in {1}/usbN eingebunden.\nNur die micro SD ist verfuegbar.

it: Destinazione ROM MAME
en: MAME ROM destination
es: Destino de las ROM MAME
fr: Destination des ROM MAME
de: Ziel der MAME-ROMs

it: Attuale: {1}\nLe ROM andranno in <periferica>/games/mame
en: Now: {1}\nThe ROMs go to <device>/games/mame
es: Actual: {1}\nLas ROM iran a <dispositivo>/games/mame
fr: Actuelle : {1}\nLes ROM iront dans <peripherique>/games/mame
de: Jetzt: {1}\nDie ROMs kommen nach <Geraet>/games/mame

it: MiSTer legge le ROM solo da usb0..usb{1}.\n{2} non puo' essere usato.
en: MiSTer reads the ROMs only from usb0..usb{1}.\n{2} cannot be used.
es: MiSTer lee las ROM solo de usb0..usb{1}.\n{2} no se puede usar.
fr: MiSTer lit les ROM seulement depuis usb0..usb{1}.\n{2} ne peut pas etre utilise.
de: MiSTer liest ROMs nur von usb0..usb{1}.\n{2} kann nicht benutzt werden.

it: Destinazione non utilizzabile:\n{1}
en: Destination cannot be used:\n{1}
es: Destino no utilizable:\n{1}
fr: Destination inutilisable :\n{1}
de: Ziel nicht benutzbar:\n{1}

it: Salvato: {1}\n\nMiSTer pero' usa {2} ({3} file), che ha priorita', e ignorera' {1}.\nVuoi spostare ora tutto il contenuto di {2} in {1}?
en: Saved: {1}\n\nBut MiSTer uses {2} ({3} files), which has priority, and will ignore {1}.\nDo you want to move everything from {2} to {1} now?
es: Guardado: {1}\n\nPero MiSTer usa {2} ({3} archivos), que tiene prioridad, e ignorara {1}.\nQuieres mover ahora todo el contenido de {2} a {1}?
fr: Enregistre : {1}\n\nMais MiSTer utilise {2} ({3} fichiers), prioritaire, et ignorera {1}.\nVoulez-vous deplacer maintenant tout le contenu de {2} vers {1} ?
de: Gespeichert: {1}\n\nMiSTer benutzt aber {2} ({3} Dateien), das Vorrang hat, und ignoriert {1}.\nJetzt den ganzen Inhalt von {2} nach {1} verschieben?

it: In {1} ci sono {2} file che MiSTer NON usa (usa {3}).\nVuoi spostarli in {4}?
en: {1} holds {2} files that MiSTer does NOT use (it uses {3}).\nDo you want to move them to {4}?
es: En {1} hay {2} archivos que MiSTer NO usa (usa {3}).\nQuieres moverlos a {4}?
fr: Dans {1} il y a {2} fichiers que MiSTer n'utilise PAS (il utilise {3}).\nVoulez-vous les deplacer vers {4} ?
de: In {1} liegen {2} Dateien, die MiSTer NICHT benutzt (es benutzt {3}).\nNach {4} verschieben?

it: Destinazione salvata: {1}\nMiSTer usera' questa cartella.
en: Destination saved: {1}\nMiSTer will use this folder.
es: Destino guardado: {1}\nMiSTer usara esta carpeta.
fr: Destination enregistree : {1}\nMiSTer utilisera ce dossier.
de: Ziel gespeichert: {1}\nMiSTer benutzt diesen Ordner.

it: Migrazione in corso
en: Moving the files
es: Migracion en curso
fr: Migration en cours
de: Dateien werden verschoben

it: Duplicati scartati rimasti in {1} ({2})
en: Discarded duplicates left in {1} ({2})
es: Duplicados descartados que quedan en {1} ({2})
fr: Doublons ecartes restes dans {1} ({2})
de: Verworfene Duplikate noch in {1} ({2})

it: Ci sono {1} duplicati scartati in {2} ({3}):\ncopie peggiori (zip rovinato, MD5 o CRC diversi da quelli attesi, oppure piu' piccole) di ROM gia' presenti in {4}.\n\nEliminarli?\n  Si = vengono eliminati\n  No = restano in {3}
en: There are {1} discarded duplicates in {2} ({3}):\nworse copies (damaged zip, MD5 or CRC not as expected, or smaller) of ROMs already present in {4}.\n\nDelete them?\n  Yes = they are deleted\n  No = they stay in {3}
es: Hay {1} duplicados descartados en {2} ({3}):\ncopias peores (zip roto, MD5 o CRC distintos de los esperados, o menores) de ROM ya presentes en {4}.\n\nBorrarlos?\n  Si = se borran\n  No = se quedan en {3}
fr: Il y a {1} doublons ecartes dans {2} ({3}) :\ncopies moins bonnes (zip abime, MD5 ou CRC inattendus, ou plus petites) de ROM deja presentes dans {4}.\n\nLes effacer ?\n  Oui = ils sont effaces\n  Non = ils restent dans {3}
de: In {2} ({3}) liegen {1} verworfene Duplikate:\nschlechtere Kopien (zip kaputt, MD5 oder CRC nicht wie erwartet, oder kleiner) von ROMs, die in {4} schon vorhanden sind.\n\nLoeschen?\n  Ja = sie werden geloescht\n  Nein = sie bleiben in {3}

it: Duplicati scartati eliminati: {1}
en: Discarded duplicates deleted: {1}
es: Duplicados descartados borrados: {1}
fr: Doublons ecartes effaces : {1}
de: Verworfene Duplikate geloescht: {1}

it: Duplicati scartati mantenuti in {1}.
en: Discarded duplicates kept in {1}.
es: Duplicados descartados conservados en {1}.
fr: Doublons ecartes gardes dans {1}.
de: Verworfene Duplikate bleiben in {1}.

it: {1} contiene ancora file (conflitti o errori) e MiSTer continuerebbe a usarla.\nRinominarla in {2} (nulla viene cancellato)?
en: {1} still contains files (conflicts or errors) and MiSTer would go on using it.\nRename it to {2} (nothing is deleted)?
es: {1} todavia contiene archivos (conflictos o errores) y MiSTer seguiria usandola.\nRenombrarla a {2} (no se borra nada)?
fr: {1} contient encore des fichiers (conflits ou erreurs) et MiSTer continuerait a l'utiliser.\nLe renommer en {2} (rien n'est efface) ?
de: {1} enthaelt noch Dateien (Konflikte oder Fehler) und MiSTer wuerde ihn weiter benutzen.\nIn {2} umbenennen (nichts wird geloescht)?

it: Rinominata in {1}
en: Renamed to {1}
es: Renombrada a {1}
fr: Renomme en {1}
de: Umbenannt in {1}

it: Cartella usata ora da MiSTer: {1}
en: Folder now used by MiSTer: {1}
es: Carpeta que usa ahora MiSTer: {1}
fr: Dossier utilise maintenant par MiSTer : {1}
de: Jetzt von MiSTer benutzter Ordner: {1}

it: Esito migrazione
en: Result of the move
es: Resultado de la migracion
fr: Resultat de la migration
de: Ergebnis des Verschiebens

it: Ricerca delle cartelle mame in corso...
en: Looking for the mame folders...
es: Buscando las carpetas mame...
fr: Recherche des dossiers mame...
de: Suche nach den mame-Ordnern...

it: {1} file, {2}
en: {1} files, {2}
es: {1} archivos, {2}
fr: {1} fichiers, {2}
de: {1} Dateien, {2}

it: Nessuna cartella mame trovata.
en: No mame folder found.
es: Ninguna carpeta mame encontrada.
fr: Aucun dossier mame trouve.
de: Kein mame-Ordner gefunden.

it: Migrazione: sorgente
en: Move: source
es: Migracion: origen
fr: Migration : source
de: Verschieben: Quelle

it: Cartella da spostare (Attiva per MiSTer: {1})
en: Folder to move (active for MiSTer: {1})
es: Carpeta que mover (activa para MiSTer: {1})
fr: Dossier a deplacer (actif pour MiSTer : {1})
de: Zu verschiebender Ordner (fuer MiSTer aktiv: {1})

it: Nessuna destinazione disponibile.
en: No destination available.
es: Ningun destino disponible.
fr: Aucune destination disponible.
de: Kein Ziel verfuegbar.

it: Migrazione: destinazione
en: Move: destination
es: Migracion: destino
fr: Migration : destination
de: Verschieben: Ziel

it: Sposta {1} in <periferica>/games/mame
en: Move {1} to <device>/games/mame
es: Mover {1} a <dispositivo>/games/mame
fr: Deplacer {1} vers <peripherique>/games/mame
de: {1} nach <Geraet>/games/mame verschieben

it: Spostare tutto il contenuto di\n  {1}\nin\n  {2} ?\n\nOgni file viene copiato, riletto e confrontato (MD5) prima di eliminare l'originale.
en: Move everything from\n  {1}\nto\n  {2} ?\n\nEvery file is copied, read back and compared (MD5) before the original is deleted.
es: Mover todo el contenido de\n  {1}\na\n  {2} ?\n\nCada archivo se copia, se relee y se compara (MD5) antes de borrar el original.
fr: Deplacer tout le contenu de\n  {1}\nvers\n  {2} ?\n\nChaque fichier est copie, relu et compare (MD5) avant d'effacer l'original.
de: Den ganzen Inhalt von\n  {1}\nnach\n  {2} verschieben?\n\nJede Datei wird kopiert, neu gelesen und verglichen (MD5), erst dann wird das Original geloescht.

it: Impostare {1} come destinazione predefinita delle ROM MAME?
en: Set {1} as the default destination of the MAME ROMs?
es: Poner {1} como destino predeterminado de las ROM MAME?
fr: Definir {1} comme destination par defaut des ROM MAME ?
de: {1} als Standardziel der MAME-ROMs setzen?

it: Errore nel salvataggio.
en: Error while saving.
es: Error al guardar.
fr: Erreur d'enregistrement.
de: Fehler beim Speichern.

it: Non ci sono ROM in cartelle che MiSTer non usa.\nCartella usata da MiSTer: {1}
en: There are no ROMs in folders MiSTer does not use.\nFolder used by MiSTer: {1}
es: No hay ROM en carpetas que MiSTer no usa.\nCarpeta que usa MiSTer: {1}
fr: Il n'y a pas de ROM dans des dossiers non utilises par MiSTer.\nDossier utilise par MiSTer : {1}
de: Es gibt keine ROMs in Ordnern, die MiSTer nicht benutzt.\nVon MiSTer benutzter Ordner: {1}

it: ROM non usate da MiSTer
en: ROMs not used by MiSTer
es: ROM no usadas por MiSTer
fr: ROM non utilisees par MiSTer
de: Von MiSTer nicht benutzte ROMs

it: MiSTer legge le ROM solo da: {1}\nQueste cartelle vengono ignorate:
en: MiSTer reads the ROMs only from: {1}\nThese folders are ignored:
es: MiSTer lee las ROM solo de: {1}\nEstas carpetas se ignoran:
fr: MiSTer lit les ROM seulement depuis : {1}\nCes dossiers sont ignores :
de: MiSTer liest ROMs nur aus: {1}\nDiese Ordner werden ignoriert:

it: ROM non usate: {1}
en: ROMs not used: {1}
es: ROM no usadas: {1}
fr: ROM non utilisees : {1}
de: Unbenutzte ROMs: {1}

it: {1} file in {2}.\nCartella usata da MiSTer: {3}
en: {1} files in {2}.\nFolder used by MiSTer: {3}
es: {1} archivos en {2}.\nCarpeta que usa MiSTer: {3}
fr: {1} fichiers dans {2}.\nDossier utilise par MiSTer : {3}
de: {1} Dateien in {2}.\nVon MiSTer benutzter Ordner: {3}

it: Spostale nella cartella usata da MiSTer (consigliato)
en: Move them to the folder MiSTer uses (recommended)
es: Moverlas a la carpeta que usa MiSTer (recomendado)
fr: Les deplacer dans le dossier utilise par MiSTer (conseille)
de: In den von MiSTer benutzten Ordner verschieben (empfohlen)

it: Elimina solo quelle gia' presenti (identiche) in {1}
en: Delete only those already present (identical) in {1}
es: Borrar solo las ya presentes (identicas) en {1}
fr: Effacer seulement celles deja presentes (identiques) dans {1}
de: Nur die loeschen, die in {1} schon vorhanden (identisch) sind

it: Elimina TUTTO il contenuto di {1}
en: Delete EVERYTHING in {1}
es: Borrar TODO el contenido de {1}
fr: Effacer TOUT le contenu de {1}
de: ALLES in {1} loeschen

it: Spostare {1} file da\n  {2}\na\n  {3} ?\nQuelle gia' presenti e identiche vengono solo eliminate da {2}.
en: Move {1} files from\n  {2}\nto\n  {3} ?\nThose already present and identical are only deleted from {2}.
es: Mover {1} archivos de\n  {2}\na\n  {3} ?\nLos ya presentes e identicos solo se borran de {2}.
fr: Deplacer {1} fichiers de\n  {2}\nvers\n  {3} ?\nCeux deja presents et identiques sont seulement effaces de {2}.
de: {1} Dateien von\n  {2}\nnach\n  {3} verschieben?\nSchon vorhandene, identische werden nur aus {2} geloescht.

it: Eliminare da {1} le ROM che esistono gia' identiche (MD5) in {2}?\nLe altre vengono tenute.
en: Delete from {1} the ROMs that already exist, identical (MD5), in {2}?\nThe others are kept.
es: Borrar de {1} las ROM que ya existen identicas (MD5) en {2}?\nLas demas se conservan.
fr: Effacer de {1} les ROM qui existent deja identiques (MD5) dans {2} ?\nLes autres sont gardees.
de: In {1} die ROMs loeschen, die identisch (MD5) schon in {2} liegen?\nDie anderen bleiben.

it: Eliminazione ROM non usate
en: Deleting unused ROMs
es: Borrado de ROM no usadas
fr: Suppression des ROM non utilisees
de: Unbenutzte ROMs werden geloescht

it: Esito
en: Result
es: Resultado
fr: Resultat
de: Ergebnis

it: ATTENZIONE
en: WARNING
es: ATENCION
fr: ATTENTION
de: ACHTUNG

it: Eliminare DEFINITIVAMENTE tutti i {1} file ({2}) di\n  {3} ?\n\nLe ROM che non sono anche in {4} andranno perse e dovrai riscaricarle.
en: Delete PERMANENTLY all the {1} files ({2}) of\n  {3} ?\n\nThe ROMs that are not also in {4} will be lost and you will have to download them again.
es: Borrar DEFINITIVAMENTE los {1} archivos ({2}) de\n  {3} ?\n\nLas ROM que no esten tambien en {4} se perderan y tendras que descargarlas de nuevo.
fr: Effacer DEFINITIVEMENT les {1} fichiers ({2}) de\n  {3} ?\n\nLes ROM qui ne sont pas aussi dans {4} seront perdues et il faudra les retelecharger.
de: Alle {1} Dateien ({2}) ENDGUELTIG loeschen in\n  {3} ?\n\nROMs, die nicht auch in {4} liegen, gehen verloren und muessen neu geladen werden.

it: linee
en: lines
es: lineas
fr: lignes
de: Linien

it: semplici + - |
en: simple + - |
es: simples + - |
fr: simples + - |
de: einfach + - |

it: automatico
en: automatic
es: automatico
fr: automatique
de: automatisch

it: Impostazioni
en: Settings
es: Ajustes
fr: Reglages
de: Einstellungen

it: Le modifiche vengono salvate subito in\n{1}
en: Changes are saved at once in\n{1}
es: Los cambios se guardan enseguida en\n{1}
fr: Les changements sont enregistres aussitot dans\n{1}
de: Aenderungen werden sofort gespeichert in\n{1}

it: Verifica dimensione + MD5 (archive.org): {1}
en: Check size + MD5 (archive.org): {1}
es: Comprobar dimension + MD5 (archive.org): {1}
fr: Verifier taille + MD5 (archive.org) : {1}
de: Groesse + MD5 pruefen (archive.org): {1}

it: Test integrita' archivio zip: {1}
en: Test the zip archives: {1}
es: Probar los archivos zip: {1}
fr: Tester les archives zip : {1}
de: zip-Archive testen: {1}

it: Rilettura dal dispositivo dopo la scrittura: {1}
en: Read back from the device after writing: {1}
es: Releer del dispositivo despues de escribir: {1}
fr: Relire depuis le peripherique apres l'ecriture : {1}
de: Nach dem Schreiben vom Geraet neu lesen: {1}

it: Tentativi per ogni ROM: {1}
en: Attempts for each ROM: {1}
es: Intentos por cada ROM: {1}
fr: Essais pour chaque ROM : {1}
de: Versuche pro ROM: {1}

it: Usa la destinazione anche in update_all_insertcoin: {1}
en: Use the destination in update_all_insertcoin too: {1}
es: Usar el destino tambien en update_all_insertcoin: {1}
fr: Utiliser la destination aussi dans update_all_insertcoin : {1}
de: Ziel auch in update_all_insertcoin benutzen: {1}

it: Elimina duplicati dopo il download: {1}
en: Delete duplicates after the download: {1}
es: Borrar duplicados despues de la descarga: {1}
fr: Effacer les doublons apres le telechargement : {1}
de: Duplikate nach dem Download loeschen: {1}

it: Finestre: {1}
en: Windows: {1}
es: Ventanas: {1}
fr: Fenetres : {1}
de: Fenster: {1}

it: classiche (solo tastiera)
en: classic (keyboard only)
es: clasicas (solo teclado)
fr: classiques (clavier seulement)
de: klassisch (nur Tastatur)

it: nuove con mouse
en: new with mouse
es: nuevas con raton
fr: nouvelles avec souris
de: neu mit Maus

it: Velocita' del mouse: {1} (1 lento - 5 veloce)
en: Mouse speed: {1} (1 slow - 5 fast)
es: Velocidad del raton: {1} (1 lento - 5 rapido)
fr: Vitesse de la souris : {1} (1 lente - 5 rapide)
de: Maus-Geschwindigkeit: {1} (1 langsam - 5 schnell)

it: Bordi delle finestre: {1}
en: Window borders: {1}
es: Bordes de las ventanas: {1}
fr: Bords des fenetres : {1}
de: Fensterrahmen: {1}

it: Storico, errori e registro
en: History, errors and log
es: Historial, errores y registro
fr: Historique, erreurs et journal
de: Verlauf, Fehler und Protokoll

it: Storico: {1}\nDatabase ROM: {2}
en: History: {1}\nROM database: {2}
es: Historial: {1}\nBase de datos de ROM: {2}
fr: Historique : {1}\nBase de donnees ROM : {2}
de: Verlauf: {1}\nROM-Datenbank: {2}

it: Storico operazioni (riepiloghi, dal piu' recente)
en: History of the operations (summaries, newest first)
es: Historial de operaciones (resumenes, lo mas reciente primero)
fr: Historique des operations (resumes, du plus recent)
de: Verlauf der Vorgaenge (Uebersicht, neueste zuerst)

it: Errori registrati (dal piu' recente)
en: Recorded errors (newest first)
es: Errores registrados (lo mas reciente primero)
fr: Erreurs enregistrees (de la plus recente)
de: Gespeicherte Fehler (neueste zuerst)

it: Stato database ROM (verificate, non valide, mai verificate)
en: ROM database status (checked, not valid, never checked)
es: Estado de la base de ROM (comprobadas, no validas, nunca vistas)
fr: Etat de la base ROM (verifiees, non valides, jamais verifiees)
de: Stand der ROM-Datenbank (geprueft, ungueltig, nie geprueft)

it: Registro tecnico (ultime 300 righe)
en: Technical log (last 300 lines)
es: Registro tecnico (ultimas 300 lineas)
fr: Journal technique (300 dernieres lignes)
de: Technisches Protokoll (letzte 300 Zeilen)

it: Storico operazioni
en: History of the operations
es: Historial de operaciones
fr: Historique des operations
de: Verlauf der Vorgaenge

it: Nessun errore registrato.
en: No errors recorded.
es: Ningun error registrado.
fr: Aucune erreur enregistree.
de: Keine Fehler gespeichert.

it: Errori registrati
en: Recorded errors
es: Errores registrados
fr: Erreurs enregistrees
de: Gespeicherte Fehler

it: Lettura database...
en: Reading the database...
es: Leyendo la base de datos...
fr: Lecture de la base...
de: Datenbank wird gelesen...

it: Stato database ROM
en: ROM database status
es: Estado de la base de datos de ROM
fr: Etat de la base de donnees ROM
de: Stand der ROM-Datenbank

it: Registro tecnico
en: Technical log
es: Registro tecnico
fr: Journal technique
de: Technisches Protokoll

it: Registro vuoto.
en: The log is empty.
es: El registro esta vacio.
fr: Le journal est vide.
de: Das Protokoll ist leer.

it: {1}\n(SPAZIO = attiva/disattiva, INVIO = salva)
en: {1}\n(SPACE = on/off, ENTER = save)
es: {1}\n(ESPACIO = activar/desactivar, INTRO = guardar)
fr: {1}\n(ESPACE = activer/desactiver, ENTREE = enregistrer)
de: {1}\n(LEERTASTE = an/aus, ENTER = speichern)

it: Numero da cambiare, S = salva, INVIO = annulla:
en: Number to change, S = save, ENTER = cancel:
es: Numero que cambiar, S = guardar, INTRO = cancelar:
fr: Numero a changer, S = enregistrer, ENTREE = annuler :
de: Nummer zum Aendern, S = speichern, ENTER = abbrechen:

it: Single e Dual
en: Single and Dual
es: Single y Dual
fr: Single et Dual
de: Single und Dual

it: Cosa verra' fatto:
en: What will be done:
es: Que se va a hacer:
fr: Ce qui sera fait :
de: Das wird gemacht:

it:  - Core: {1}
en:  - Cores: {1}
es:  - Cores: {1}
fr:  - Cores : {1}
de:  - Cores: {1}

it: ROM MAME in: {1}
en: MAME ROMs in: {1}
es: ROM MAME en: {1}
fr: ROM MAME dans : {1}
de: MAME-ROMs in: {1}

it: Neo Geo in: {1}
en: Neo Geo in: {1}
es: Neo Geo en: {1}
fr: Neo Geo dans : {1}
de: Neo Geo in: {1}

it: Game & Watch in: {1}
en: Game & Watch in: {1}
es: Game & Watch en: {1}
fr: Game & Watch dans : {1}
de: Game & Watch in: {1}

it: Come le ROM MAME ({1})
en: Same as the MAME ROMs ({1})
es: Como las ROM MAME ({1})
fr: Comme les ROM MAME ({1})
de: Wie die MAME-ROMs ({1})

it: Neo Geo e Game & Watch
en: Neo Geo and Game & Watch
es: Neo Geo y Game & Watch
fr: Neo Geo et Game & Watch
de: Neo Geo und Game & Watch

it: Dove salvare le ROM Neo Geo e i Game & Watch.\nAttuale: {1} ({2})\n\nMiSTer usa la prima cartella NEOGEO / Game And Watch che trova (prima USB, poi SD): se cambi dispositivo i file gia' presenti vengono copiati, mai cancellati.
en: Where to save the Neo Geo ROMs and the Game & Watch.\nNow: {1} ({2})\n\nMiSTer uses the first NEOGEO / Game And Watch folder it finds (USB first, then SD): if you change device the files already present are copied, never deleted.
es: Donde guardar las ROM Neo Geo y los Game & Watch.\nActual: {1} ({2})\n\nMiSTer usa la primera carpeta NEOGEO / Game And Watch que encuentra (antes USB, luego SD): si cambias de dispositivo los archivos ya presentes se copian, nunca se borran.
fr: Ou enregistrer les ROM Neo Geo et les Game & Watch.\nActuel : {1} ({2})\n\nMiSTer utilise le premier dossier NEOGEO / Game And Watch trouve (USB d'abord, puis SD) : si vous changez de peripherique, les fichiers deja presents sont copies, jamais effaces.
de: Wohin mit Neo-Geo-ROMs und Game & Watch.\nJetzt: {1} ({2})\n\nMiSTer benutzt den ersten Ordner NEOGEO / Game And Watch, den es findet (zuerst USB, dann SD): beim Wechsel des Geraets werden vorhandene Dateien kopiert, nie geloescht.

it: Errore nel salvataggio delle impostazioni.
en: Error saving the settings.
es: Error al guardar los ajustes.
fr: Erreur en enregistrant les reglages.
de: Fehler beim Speichern der Einstellungen.

it: Creando {1} MiSTer usera' questa cartella al posto di\n{2}\n\nPer non perdere nulla (BIOS, romsets.xml, giochi) i file di {2} vengono prima copiati e verificati in {1}. Gli originali NON vengono cancellati.\n\nProcedo?
en: If {1} is created MiSTer will use this folder instead of\n{2}\n\nTo lose nothing (BIOS, romsets.xml, games) the files of {2} are first copied to {1} and checked. The originals are NOT deleted.\n\nGo on?
es: Al crear {1} MiSTer usara esta carpeta en lugar de\n{2}\n\nPara no perder nada (BIOS, romsets.xml, juegos) los archivos de {2} se copian antes en {1} y se comprueban. Los originales NO se borran.\n\nContinuo?
fr: En creant {1}, MiSTer utilisera ce dossier a la place de\n{2}\n\nPour ne rien perdre (BIOS, romsets.xml, jeux) les fichiers de {2} sont d'abord copies dans {1} et verifies. Les originaux ne sont PAS effaces.\n\nContinuer ?
de: Wird {1} angelegt, benutzt MiSTer diesen Ordner statt\n{2}\n\nDamit nichts verloren geht (BIOS, romsets.xml, Spiele), werden die Dateien aus {2} zuerst nach {1} kopiert und geprueft. Die Originale werden NICHT geloescht.\n\nFortfahren?

it: Download {1}
en: Download {1}
es: Descarga {1}
fr: Telechargement {1}
de: Download {1}

it: Esito {1}
en: Result {1}
es: Resultado {1}
fr: Resultat {1}
de: Ergebnis {1}

it: Insert-Coin non trovato in {1} (manca run.sh).
en: Insert-Coin not found in {1} (run.sh is missing).
es: Insert-Coin no encontrado en {1} (falta run.sh).
fr: Insert-Coin introuvable dans {1} (il manque run.sh).
de: Insert-Coin nicht gefunden in {1} (run.sh fehlt).

it: Avvia aggiornamento Insert-Coin
en: Start the Insert-Coin update
es: Iniciar actualizacion de Insert-Coin
fr: Lancer la mise a jour d'Insert-Coin
de: Insert-Coin-Aktualisierung starten

it: {1}\n\nProcedo?
en: {1}\n\nGo on?
es: {1}\n\nContinuo?
fr: {1}\n\nContinuer ?
de: {1}\n\nFortfahren?

it: File di Insert-Coin (ultima versione ufficiale)
en: Insert-Coin files (latest official version)
es: Archivos de Insert-Coin (ultima version oficial)
fr: Fichiers d'Insert-Coin (derniere version officielle)
de: Insert-Coin-Dateien (neueste offizielle Version)

it: Aggiornamento dei file di Insert-Coin non riuscito.\nProseguo con la versione gia' installata?
en: The update of the Insert-Coin files failed.\nGo on with the version already installed?
es: No se pudieron actualizar los archivos de Insert-Coin.\nSigo con la version ya instalada?
fr: La mise a jour des fichiers d'Insert-Coin a echoue.\nContinuer avec la version deja installee ?
de: Die Insert-Coin-Dateien konnten nicht aktualisiert werden.\nMit der installierten Version fortfahren?

it: == Aggiornamento Insert-Coin (run.sh) ==
en: == Insert-Coin update (run.sh) ==
es: == Actualizacion de Insert-Coin (run.sh) ==
fr: == Mise a jour d'Insert-Coin (run.sh) ==
de: == Insert-Coin-Aktualisierung (run.sh) ==

it: Premi INVIO per continuare (prosegue da solo fra 15 s)...
en: Press ENTER to continue (goes on by itself in 15 s)...
es: Pulsa INTRO para continuar (sigue solo en 15 s)...
fr: Appuyez sur ENTREE pour continuer (suite automatique dans 15 s)...
de: ENTER druecken (geht in 15 s von selbst weiter)...

it: Download ROM MAME
en: MAME ROM download
es: Descarga de ROM MAME
fr: Telechargement des ROM MAME
de: Download der MAME-ROMs

it: Esito ROM MAME
en: MAME ROMs: result
es: ROM MAME: resultado
fr: ROM MAME : resultat
de: MAME-ROMs: Ergebnis

it: Il Main MiSTer e' stato aggiornato: serve un riavvio.\nRiavviare adesso?
en: The MiSTer Main was updated: a restart is needed.\nRestart now?
es: El Main MiSTer se ha actualizado: hace falta reiniciar.\nReiniciar ahora?
fr: Le Main MiSTer a ete mis a jour : un redemarrage est necessaire.\nRedemarrer maintenant ?
de: Main MiSTer wurde aktualisiert: ein Neustart ist noetig.\nJetzt neu starten?

it: Aggiornamento Insert-Coin finito {1}.\nRegistro di run.sh: {2}/insertcoin_run.log
en: Insert-Coin update finished {1}.\nrun.sh log: {2}/insertcoin_run.log
es: Actualizacion de Insert-Coin terminada {1}.\nRegistro de run.sh: {2}/insertcoin_run.log
fr: Mise a jour d'Insert-Coin terminee {1}.\nJournal de run.sh : {2}/insertcoin_run.log
de: Insert-Coin-Aktualisierung beendet, {1}.\nProtokoll von run.sh: {2}/insertcoin_run.log

it: con errori: vedi Storico, errori e registro
en: with errors: see History, errors and log
es: con errores: mira Historial, errores y registro
fr: avec des erreurs : voir Historique, erreurs et journal
de: mit Fehlern: siehe Verlauf, Fehler und Protokoll

it: Insert-Coin non e' installato in {1}.\nLo installo adesso? Scarico l'ultima versione ufficiale (lo stesso elenco di update_all).
en: Insert-Coin is not installed in {1}.\nInstall it now? The latest official version is downloaded (the same list update_all uses).
es: Insert-Coin no esta instalado en {1}.\nLo instalo ahora? Se descarga la ultima version oficial (la misma lista de update_all).
fr: Insert-Coin n'est pas installe dans {1}.\nL'installer maintenant ? La derniere version officielle est telechargee (la meme liste qu'update_all).
de: Insert-Coin ist nicht in {1} installiert.\nJetzt installieren? Die neueste offizielle Version wird geladen (dieselbe Liste wie bei update_all).

it: Insert-Coin: setup e aggiornamento
en: Insert-Coin: setup and update
es: Insert-Coin: ajustes y actualizacion
fr: Insert-Coin : reglages et mise a jour
de: Insert-Coin: Einstellungen und Aktualisierung

it: Le scelte vengono salvate in setup.ini di Insert-Coin.\nLe ROM (MAME, Neo Geo, Game & Watch) vanno nella cartella che MiSTer usa davvero (SD o USB).
en: Your choices are saved in the Insert-Coin setup.ini.\nThe ROMs (MAME, Neo Geo, Game & Watch) go to the folder MiSTer really uses (SD or USB).
es: Las opciones se guardan en el setup.ini de Insert-Coin.\nLas ROM (MAME, Neo Geo, Game & Watch) van a la carpeta que MiSTer usa de verdad (SD o USB).
fr: Les choix sont enregistres dans le setup.ini d'Insert-Coin.\nLes ROM (MAME, Neo Geo, Game & Watch) vont dans le dossier vraiment utilise par MiSTer (SD ou USB).
de: Die Auswahl wird in setup.ini von Insert-Coin gespeichert.\nDie ROMs (MAME, Neo Geo, Game & Watch) kommen in den Ordner, den MiSTer wirklich benutzt (SD oder USB).

it: Cosa aggiornare (MRA, core, ROM, Main beta)
en: What to update (MRA, cores, ROMs, Main beta)
es: Que actualizar (MRA, cores, ROM, Main beta)
fr: Quoi mettre a jour (MRA, cores, ROM, Main beta)
de: Was aktualisieren (MRA, Cores, ROMs, Main beta)

it: Core: {1}
en: Cores: {1}
es: Cores: {1}
fr: Cores : {1}
de: Cores: {1}

it: Core console da aggiornare
en: Console cores to update
es: Cores de consolas por actualizar
fr: Cores consoles a mettre a jour
de: Zu aktualisierende Konsolen-Cores

it: Pulizia
en: Clean up
es: Limpieza
fr: Nettoyage
de: Aufraeumen

it: Cartelle e categorie del menu
en: Folders and categories of the menu
es: Carpetas y categorias del menu
fr: Dossiers et categories du menu
de: Ordner und Kategorien des Menues

it: Neo Geo e Game & Watch su: {1}
en: Neo Geo and Game & Watch on: {1}
es: Neo Geo y Game & Watch en: {1}
fr: Neo Geo et Game & Watch sur : {1}
de: Neo Geo und Game & Watch auf: {1}

it: Ripristina i valori predefiniti di Insert-Coin
en: Put back the Insert-Coin default values
es: Restaurar los valores predeterminados de Insert-Coin
fr: Remettre les valeurs par defaut d'Insert-Coin
de: Standardwerte von Insert-Coin wiederherstellen

it: Scarica solo le ROM Neo Geo
en: Download only the Neo Geo ROMs
es: Descargar solo las ROM Neo Geo
fr: Telecharger seulement les ROM Neo Geo
de: Nur die Neo-Geo-ROMs laden

it: Scarica solo i Game & Watch
en: Download only the Game & Watch
es: Descargar solo los Game & Watch
fr: Telecharger seulement les Game & Watch
de: Nur Game & Watch laden

it: Installa / aggiorna i file di Insert-Coin (ufficiale)
en: Install / update the Insert-Coin files (official)
es: Instalar / actualizar los archivos de Insert-Coin (oficial)
fr: Installer / mettre a jour les fichiers Insert-Coin (officiel)
de: Insert-Coin-Dateien installieren / aktualisieren (offiziell)

it: AVVIA AGGIORNAMENTO INSERT-COIN
en: START THE INSERT-COIN UPDATE
es: INICIAR ACTUALIZACION DE INSERT-COIN
fr: LANCER LA MISE A JOUR D'INSERT-COIN
de: INSERT-COIN-AKTUALISIERUNG STARTEN

it: Cosa aggiornare
en: What to update
es: Que actualizar
fr: Quoi mettre a jour
de: Was aktualisieren

it: Opzioni di aggiornamento di Insert-Coin
en: Insert-Coin update options
es: Opciones de actualizacion de Insert-Coin
fr: Options de mise a jour d'Insert-Coin
de: Optionen der Insert-Coin-Aktualisierung

it: Quali core arcade installare
en: Which arcade cores to install
es: Que cores arcade instalar
fr: Quels cores arcade installer
de: Welche Arcade-Cores installieren

it: Entrambi (Single e Dual)
en: Both (Single and Dual)
es: Ambos (Single y Dual)
fr: Les deux (Single et Dual)
de: Beide (Single und Dual)

it: Core console
en: Console cores
es: Cores de consolas
fr: Cores consoles
de: Konsolen-Cores

it: File e core da eliminare durante l'aggiornamento
en: Files and cores to delete during the update
es: Archivos y cores que borrar durante la actualizacion
fr: Fichiers et cores a effacer pendant la mise a jour
de: Dateien und Cores, die beim Aktualisieren geloescht werden

it: Cartelle e categorie
en: Folders and categories
es: Carpetas y categorias
fr: Dossiers et categories
de: Ordner und Kategorien

it: Come organizzare il menu Insert-Coin
en: How to arrange the Insert-Coin menu
es: Como organizar el menu Insert-Coin
fr: Comment organiser le menu Insert-Coin
de: Aufbau des Insert-Coin-Menues

it: Riportare tutte le opzioni di Insert-Coin ai valori predefiniti?
en: Put every Insert-Coin option back to its default value?
es: Volver a poner todas las opciones de Insert-Coin en sus valores predeterminados?
fr: Remettre toutes les options d'Insert-Coin a leur valeur par defaut ?
de: Alle Insert-Coin-Optionen auf die Standardwerte zuruecksetzen?

it: Destinazione: {1} [{2}]
en: Destination: {1} [{2}]
es: Destino: {1} [{2}]
fr: Destination : {1} [{2}]
de: Ziel: {1} [{2}]

it: nessuna (verra' creata)
en: none (it will be created)
es: ninguna (se creara)
fr: aucun (il sera cree)
de: keiner (wird angelegt)

it: Usata da MiSTer: {1}
en: Used by MiSTer: {1}
es: Usada por MiSTer: {1}
fr: Utilise par MiSTer : {1}
de: Von MiSTer benutzt: {1}

it: Scegli destinazione (micro SD / USB)
en: Choose destination (micro SD / USB)
es: Elegir destino (micro SD / USB)
fr: Choisir la destination (micro SD / USB)
de: Ziel waehlen (micro SD / USB)

it: Scarica / aggiorna ROM MAME (solo MAME)
en: Download / update MAME ROMs (MAME only)
es: Descargar / actualizar ROM MAME (solo MAME)
fr: Telecharger / mettre a jour les ROM MAME (MAME seulement)
de: MAME-ROMs laden / aktualisieren (nur MAME)

it: Insert-Coin: setup e aggiornamento (core, MRA, Neo Geo...)
en: Insert-Coin: setup and update (cores, MRA, Neo Geo...)
es: Insert-Coin: ajustes y actualizacion (cores, MRA, Neo Geo...)
fr: Insert-Coin : reglages et mise a jour (cores, MRA, Neo Geo...)
de: Insert-Coin: Einstellungen und Update (Cores, MRA, Neo Geo...)

it: Impostazioni CRT (uscita VGA 15/31 kHz)
en: CRT settings (VGA output 15/31 kHz)
es: Ajustes CRT (salida VGA 15/31 kHz)
fr: Reglages CRT (sortie VGA 15/31 kHz)
de: CRT-Einstellungen (VGA-Ausgang 15/31 kHz)

it: Gestione risorse: file SD / USB, editor di testo, formatta USB
en: File manager: SD / USB files, text editor, format USB
es: Gestor de archivos: SD / USB, editor de texto, formatear USB
fr: Gestionnaire de fichiers : SD / USB, editeur, formater USB
de: Dateimanager: SD / USB, Texteditor, USB formatieren

it: Verifica integrita' ROM presenti
en: Check ROM integrity
es: Comprobar integridad de las ROM
fr: Verifier l'integrite des ROM
de: ROMs pruefen

it: Cerca ed elimina duplicati
en: Find and delete duplicates
es: Buscar y borrar duplicados
fr: Chercher et effacer les doublons
de: Duplikate suchen und loeschen

it: Migra cartella games/mame su un'altra periferica
en: Move the games/mame folder to another device
es: Mover la carpeta games/mame a otro dispositivo
fr: Deplacer le dossier games/mame vers un autre peripherique
de: Ordner games/mame verschieben (auf ein anderes Geraet)

it: ROM non usate da MiSTer (es. su SD): sposta o elimina
en: ROMs not used by MiSTer (e.g. on SD): move or delete
es: ROM no usadas por MiSTer (p.ej. en SD): mover o borrar
fr: ROM non utilisees par MiSTer (ex. sur SD) : deplacer/effacer
de: Unbenutzte ROMs (z.B. auf SD): verschieben oder loeschen

it: Verifica file MRA
en: Check the MRA files
es: Comprobar los archivos MRA
fr: Verifier les fichiers MRA
de: MRA-Dateien pruefen

it: Esito download
en: Download result
es: Resultado de la descarga
fr: Resultat du telechargement
de: Ergebnis des Downloads

it: Verifica integrita' ROM
en: Check ROM integrity
es: Comprobar integridad de las ROM
fr: Verifier l'integrite des ROM
de: ROMs pruefen

it: La verifica veloce rilegge solo le ROM nuove o cambiate dall'ultimo controllo (database).\nQuella completa rilegge tutto (lenta).
en: The quick check reads only the ROMs that are new or changed since the last check (database).\nThe full one reads everything (slow).
es: La comprobacion rapida relee solo las ROM nuevas o cambiadas desde el ultimo control (base de datos).\nLa completa relee todo (lenta).
fr: La verification rapide relit seulement les ROM nouvelles ou modifiees depuis le dernier controle (base).\nLa complete relit tout (lente).
de: Die schnelle Pruefung liest nur neue oder seit der letzten Pruefung geaenderte ROMs (Datenbank).\nDie volle liest alles neu (langsam).

it: Veloce: solo ROM nuove o cambiate (consigliata)
en: Quick: only new or changed ROMs (recommended)
es: Rapida: solo ROM nuevas o cambiadas (recomendada)
fr: Rapide : seulement ROM nouvelles ou modifiees (conseille)
de: Schnell: nur neue oder geaenderte ROMs (empfohlen)

it: Completa: rilegge e ricontrolla tutte le ROM
en: Full: reads and checks every ROM again
es: Completa: relee y comprueba todas las ROM
fr: Complete : relit et reverifie toutes les ROM
de: Voll: liest und prueft alle ROMs neu

it: ROM da riscaricare
en: ROMs to download again
es: ROM por descargar de nuevo
fr: ROM a retelecharger
de: Neu zu ladende ROMs

it: Riscaricare le {1} ROM non valide?\nIl file attuale viene sostituito solo se il nuovo e' corretto.
en: Download the {1} ROMs that are not valid again?\nThe current file is replaced only if the new one is good.
es: Descargar de nuevo las {1} ROM no validas?\nEl archivo actual se sustituye solo si el nuevo es correcto.
fr: Retelecharger les {1} ROM non valides ?\nLe fichier actuel est remplace seulement si le nouveau est correct.
de: Die {1} ungueltigen ROMs neu laden?\nDie jetzige Datei wird nur ersetzt, wenn die neue in Ordnung ist.

it: Nuovo download ROM non valide
en: Downloading the ROMs that are not valid
es: Nueva descarga de las ROM no validas
fr: Nouveau telechargement des ROM non valides
de: Ungueltige ROMs werden neu geladen

it: Esito nuovo download
en: New download: result
es: Nueva descarga: resultado
fr: Nouveau telechargement : resultat
de: Neuer Download: Ergebnis

it: Esito verifica
en: Check result
es: Resultado de la comprobacion
fr: Resultat de la verification
de: Ergebnis der Pruefung

it: Analisi duplicati in corso
en: Looking for duplicates
es: Buscando duplicados
fr: Recherche des doublons
de: Suche nach Duplikaten

it: Duplicati
en: Duplicates
es: Duplicados
fr: Doublons
de: Duplikate

it: Eliminare i {1} file elencati?\n(Vengono tenute le copie nella cartella usata da MiSTer.)
en: Delete the {1} files listed?\n(The copies in the folder MiSTer uses are kept.)
es: Borrar los {1} archivos de la lista?\n(Se conservan las copias de la carpeta que usa MiSTer.)
fr: Effacer les {1} fichiers de la liste ?\n(Les copies du dossier utilise par MiSTer sont gardees.)
de: Die {1} aufgelisteten Dateien loeschen?\n(Die Kopien im von MiSTer benutzten Ordner bleiben.)

it: Lingua: {1}
en: Language: {1}
es: Idioma: {1}
fr: Langue : {1}
de: Sprache: {1}

it: Lingua non valida: {1} (it, en, es, fr, de)
en: Language not valid: {1} (it, en, es, fr, de)
es: Idioma no valido: {1} (it, en, es, fr, de)
fr: Langue non valide : {1} (it, en, es, fr, de)
de: Ungueltige Sprache: {1} (it, en, es, fr, de)

it: Impostazioni CRT tolte da {1}
en: CRT settings removed from {1}
es: Ajustes CRT quitados de {1}
fr: Reglages CRT enleves de {1}
de: CRT-Einstellungen aus {1} entfernt

it: == Storico operazioni ==
en: == History of the operations ==
es: == Historial de operaciones ==
fr: == Historique des operations ==
de: == Verlauf der Vorgaenge ==

it: == Errori ==
en: == Errors ==
es: == Errores ==
fr: == Erreurs ==
de: == Fehler ==

it: Opzione sconosciuta: {1} (usa --help)
en: Unknown option: {1} (use --help)
es: Opcion desconocida: {1} (usa --help)
fr: Option inconnue : {1} (utilisez --help)
de: Unbekannte Option: {1} (--help benutzen)

it: Impossibile leggere %s: %s
en: Cannot read %s: %s
es: No se puede leer %s: %s
fr: Impossible de lire %s : %s
de: %s kann nicht gelesen werden: %s

it: spazio esaurito sulla destinazione
en: no space left on the destination
es: espacio agotado en el destino
fr: plus d'espace sur la destination
de: kein Platz mehr auf dem Ziel

it: permesso negato
en: permission denied
es: permiso denegado
fr: permission refusee
de: Zugriff verweigert

it: operazione non permessa
en: operation not allowed
es: operacion no permitida
fr: operation non autorisee
de: Vorgang nicht erlaubt

it: disco in sola lettura
en: read-only disk
es: disco de solo lectura
fr: disque en lecture seule
de: Disk schreibgeschuetzt

it: errore di lettura/scrittura (disco rovinato o staccato?)
en: read/write error (disk damaged or unplugged?)
es: error de lectura/escritura (disco estropeado o desconectado?)
fr: erreur de lecture/ecriture (disque abime ou debranche ?)
de: Lese-/Schreibfehler (Disk kaputt oder abgezogen?)

it: file o cartella non trovato
en: file or folder not found
es: archivo o carpeta no encontrado
fr: fichier ou dossier introuvable
de: Datei oder Ordner nicht gefunden

it: esiste gia'
en: already exists
es: ya existe
fr: existe deja
de: gibt es schon

it: nome troppo lungo
en: name too long
es: nombre demasiado largo
fr: nom trop long
de: Name zu lang

it: nome non valido per questo disco (caratteri come : * ? " < > | non sono ammessi su FAT/exFAT)
en: name not valid for this disk (characters like : * ? " < > | are not allowed on FAT/exFAT)
es: nombre no valido para este disco (caracteres como : * ? " < > | no se admiten en FAT/exFAT)
fr: nom non valide pour ce disque (les caracteres comme : * ? " < > | sont interdits sur FAT/exFAT)
de: Name fuer diese Disk ungueltig (Zeichen wie : * ? " < > | sind auf FAT/exFAT nicht erlaubt)

it: cartella non vuota
en: folder not empty
es: carpeta no vacia
fr: dossier non vide
de: Ordner nicht leer

it: dischi diversi
en: different disks
es: discos distintos
fr: disques differents
de: verschiedene Disks

it: in uso
en: in use
es: en uso
fr: en cours d'utilisation
de: in Benutzung

it: file troppo grande per questo disco (FAT32: massimo 4 GB per file)
en: file too big for this disk (FAT32: at most 4 GB per file)
es: archivo demasiado grande para este disco (FAT32: maximo 4 GB por archivo)
fr: fichier trop grand pour ce disque (FAT32 : 4 Go maximum par fichier)
de: Datei zu gross fuer diese Disk (FAT32: hoechstens 4 GB pro Datei)

it: SD interna
en: Internal SD
es: SD interna
fr: SD interne
de: Interne SD

it: Interrompi
en: Stop
es: Parar
fr: Interrompre
de: Stopp

it: Aiuto
en: Help
es: Ayuda
fr: Aide
de: Hilfe

it: Disco
en: Disk
es: Disco
fr: Disque
de: Disk

it: Vedi
en: View
es: Ver
fr: Voir
de: Ansicht

it: Modif.
en: Edit
es: Editar
fr: Modif.
de: Bearb.

it: Copia
en: Copy
es: Copia
fr: Copie
de: Kopie

it: Sposta
en: Move
es: Mover
fr: Deplacer
de: Verschieben

it: Crea
en: Create
es: Crear
fr: Creer
de: Neu

it: Elimina
en: Delete
es: Borrar
fr: Effacer
de: Loeschen

it: Menu
en: Menu
es: Menu
fr: Menu
de: Menue

it: Nessuna chiavetta USB: a destra c'e' la SD. F2 = scegli disco.
en: No USB stick: the SD is shown on the right too. F2 = choose disk.
es: Ninguna memoria USB: a la derecha esta la SD. F2 = elegir disco.
fr: Aucune cle USB : la SD est affichee a droite. F2 = choisir le disque.
de: Kein USB-Stick: rechts wird die SD gezeigt. F2 = Disk waehlen.

it: Gestione risorse
en: File manager
es: Gestor archivos
fr: Fichiers
de: Dateimanager

it: tasto destro = menu   doppio clic = apri   Tab = pannello
en: right button = menu   double click = open   Tab = panel
es: boton derecho = menu   doble clic = abrir   Tab = panel
fr: bouton droit = menu   double clic = ouvrir   Tab = panneau
de: rechte Taste = Menue   Doppelklick = oeffnen   Tab = Seite

it: Selezionati: %d (%s)
en: Selected: %d (%s)
es: Seleccionados: %d (%s)
fr: Selectionnes : %d (%s)
de: Ausgewaehlt: %d (%s)

it: <CARTELLA>
en: <FOLDER>
es: <CARPETA>
fr: <DOSSIER>
de: <ORDNER>

it:    Libero: %s
en:    Free: %s
es:    Libre: %s
fr:    Libre : %s
de:    Frei: %s

it:    Appunti: %d da %s
en:    Clipboard: %d to %s
es:    Portapapeles: %d para %s
fr:    Presse-papiers : %d a %s
de:    Ablage: %d zu %s

it: copiare
en: copy
es: copiar
fr: copier
de: kopieren

it: spostare
en: move
es: mover
fr: deplacer
de: verschieben

it:  Nome
en:  Name
es:  Nombre
fr:  Nom
de:  Name

it: Dimens.
en: Size
es: Bytes
fr: Taille
de: Groesse

it:   Data
en:   Date
es:   Fecha
fr:   Date
de:   Datum

it: Errore: %s
en: Error: %s
es: Error: %s
fr: Erreur : %s
de: Fehler: %s

it: Il disco del pannello e' stato scollegato: torno alla SD.
en: The disk of this panel was unplugged: back to the SD.
es: El disco del panel se ha desconectado: vuelvo a la SD.
fr: Le disque du panneau a ete debranche : retour a la SD.
de: Die Disk dieser Seite wurde abgezogen: zurueck zur SD.

it: Impossibile aprire la cartella.
en: Cannot open the folder.
es: No se puede abrir la carpeta.
fr: Impossible d'ouvrir le dossier.
de: Der Ordner kann nicht geoeffnet werden.

it: Collegamento
en: Link
es: Enlace
fr: Lien
de: Link

it: %s e' un collegamento simbolico: non viene aperto.
en: %s is a symbolic link: it is not opened.
es: %s es un enlace simbolico: no se abre.
fr: %s est un lien symbolique : il n'est pas ouvert.
de: %s ist ein symbolischer Link: er wird nicht geoeffnet.

it: File
en: File
es: Archivo
fr: Fichier
de: Datei

it: %s\n\nDimensione: %s\nNon e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo.
en: %s\n\nSize: %s\nIt is not a text file (ROM, core, image...):\nit is not opened in the editor, so as not to damage it.
es: %s\n\nDimension: %s\nNo es un archivo de texto (ROM, core, imagen...):\nno se abre en el editor para no estropearlo.
fr: %s\n\nTaille : %s\nCe n'est pas un fichier texte (ROM, core, image...) :\nil n'est pas ouvert dans l'editeur pour ne pas l'abimer.
de: %s\n\nGroesse: %s\nKeine Textdatei (ROM, Core, Bild...):\nsie wird nicht im Editor geoeffnet, damit sie nicht kaputtgeht.

it: Gestione risorse: aiuto
en: File manager: help
es: Gestor de archivos: ayuda
fr: Gestionnaire de fichiers : aide
de: Dateimanager: Hilfe

it: MOUSE: clic = scegli, doppio clic = apri, tasto destro = menu\n(Copia, Taglia, Incolla, Elimina, Rinomina...), clic sulla colonna\na sinistra del nome = seleziona, rotella = scorri (premerla non fa nulla),\nclic sul titolo del pannello = cambia disco.\n\nTASTIERA: frecce, Invio = apri, Backspace = cartella sopra,\nTab = altro pannello, Spazio/Ins = seleziona, + tutto, - niente,\n* inverti, lettera = vai al nome.\nF2 disco  F3 vedi  F4 modifica testo  F5 copia nell'altro pannello\nF6 sposta nell'altro pannello  F7 nuova cartella  F8 elimina\nF9 menu  F10/Esc esci.\n\nOgni copia, spostamento, cancellazione e formattazione chiede OK.\nLe copie vengono rilette e confrontate con l'originale; spostando\nsu un altro disco l'originale si cancella solo a copia verificata.
en: MOUSE: click = select, double click = open, right button = menu\n(Copy, Cut, Paste, Delete, Rename...), click on the column\nat the left of the name = mark, wheel = scroll (no click),\nclick on the panel title = change disk.\n\nKEYBOARD: arrows, Enter = open, Backspace = folder above,\nTab = other panel, Space/Ins = mark, + all, - none,\n* invert, letter = go to the name.\nF2 disk  F3 view  F4 edit text  F5 copy to the other panel\nF6 move to the other panel  F7 new folder  F8 delete\nF9 menu  F10/Esc exit.\n\nEvery copy, move, deletion and format asks for OK.\nCopies are read back and compared with the original; when moving\nto another disk the original is deleted only after a checked copy.
es: RATON: clic = elegir, doble clic = abrir, boton derecho = menu\n(Copiar, Cortar, Pegar, Borrar, Renombrar...), clic en la columna\na la izquierda del nombre = marcar, rueda = desplazar,\nclic en el titulo del panel = cambiar disco.\n\nTECLADO: flechas, Intro = abrir, Retroceso = carpeta superior,\nTab = otro panel, Espacio/Ins = marcar, + todo, - nada,\n* invertir, letra = ir al nombre.\nF2 disco  F3 ver  F4 editar texto  F5 copiar al otro panel\nF6 mover al otro panel  F7 carpeta nueva  F8 borrar\nF9 menu  F10/Esc salir.\n\nCada copia, movimiento, borrado y formateo pide OK.\nLas copias se releen y se comparan con el original; al mover\na otro disco el original se borra solo con la copia comprobada.
fr: SOURIS : clic = choisir, double clic = ouvrir, bouton droit = menu\n(Copier, Couper, Coller, Effacer, Renommer...), clic sur la colonne\na gauche du nom = marquer, molette = defiler (l'appuyer ne fait rien),\nclic sur le titre du panneau = changer de disque.\n\nCLAVIER : fleches, Entree = ouvrir, Retour arriere = dossier parent,\nTab = autre panneau, Espace/Ins = marquer, + tout, - rien,\n* inverser, lettre = aller au nom.\nF2 disque  F3 voir  F4 modifier texte  F5 copier dans l'autre panneau\nF6 deplacer dans l'autre panneau  F7 nouveau dossier  F8 effacer\nF9 menu  F10/Echap quitter.\n\nChaque copie, deplacement, suppression et formatage demande OK.\nLes copies sont relues et comparees a l'original ; en deplacant\nvers un autre disque, l'original n'est efface qu'apres verification.
de: MAUS: Klick = waehlen, Doppelklick = oeffnen, rechte Taste = Menue\n(Kopieren, Ausschneiden, Einfuegen, Loeschen, Umbenennen...), Klick\nauf die Spalte links vom Namen = markieren, Rad = blaettern,\nKlick auf den Titel der Seite = Disk wechseln.\n\nTASTATUR: Pfeile, Enter = oeffnen, Backspace = Ordner darueber,\nTab = andere Seite, Leertaste/Einfg = markieren, + alles, - nichts,\n* umkehren, Buchstabe = zum Namen.\nF2 Disk  F3 ansehen  F4 Text bearbeiten  F5 auf andere Seite kopieren\nF6 auf andere Seite verschieben  F7 neuer Ordner  F8 loeschen\nF9 Menue  F10/Esc Ende.\n\nJedes Kopieren, Verschieben, Loeschen und Formatieren fragt nach OK.\nKopien werden neu gelesen und mit dem Original verglichen; beim\nVerschieben auf eine andere Disk wird es erst danach geloescht.

it: %-10s %-14s %-6s libero %s
en: %-10s %-14s %-6s free %s
es: %-10s %-14s %-6s libre %s
fr: %-10s %-14s %-6s libre %s
de: %-10s %-14s %-6s frei %s

it: Formatta una chiavetta / disco USB...
en: Format a USB stick / disk...
es: Formatear una memoria / disco USB...
fr: Formater une cle / un disque USB...
de: USB-Stick / USB-Disk formatieren...

it: Scegli il disco
en: Choose the disk
es: Elegir el disco
fr: Choisir le disque
de: Disk waehlen

it: Disco da mostrare nel pannello %s:
en: Disk to show in the %s panel:
es: Disco que mostrar en el panel %s:
fr: Disque a afficher dans le panneau %s :
de: Disk fuer die %s Seite:

it: sinistro
en: left
es: izquierdo
fr: gauche
de: linke

it: destro
en: right
es: derecho
fr: droit
de: rechte

it: Copia (%d)
en: Copy (%d)
es: Copiar (%d)
fr: Copier (%d)
de: Kopieren (%d)

it: Taglia (%d)
en: Cut (%d)
es: Cortar (%d)
fr: Couper (%d)
de: Ausschneiden (%d)

it: Incolla qui (%d da %s)
en: Paste here (%d to %s)
es: Pegar aqui (%d para %s)
fr: Coller ici (%d a %s)
de: Hier einfuegen (%d zu %s)

it: Copia nell'altro pannello (F5)
en: Copy to the other panel (F5)
es: Copiar al otro panel (F5)
fr: Copier dans l'autre panneau (F5)
de: Auf die andere Seite kopieren (F5)

it: Sposta nell'altro pannello (F6)
en: Move to the other panel (F6)
es: Mover al otro panel (F6)
fr: Deplacer dans l'autre panneau (F6)
de: Auf die andere Seite verschieben (F6)

it: Elimina (%d)
en: Delete (%d)
es: Borrar (%d)
fr: Effacer (%d)
de: Loeschen (%d)

it: Rinomina
en: Rename
es: Renombrar
fr: Renommer
de: Umbenennen

it: Modifica come testo (F4)
en: Edit as text (F4)
es: Editar como texto (F4)
fr: Modifier comme texte (F4)
de: Als Text bearbeiten (F4)

it: Vedi (F3)
en: View (F3)
es: Ver (F3)
fr: Voir (F3)
de: Ansehen (F3)

it: Nuova cartella (F7)
en: New folder (F7)
es: Carpeta nueva (F7)
fr: Nouveau dossier (F7)
de: Neuer Ordner (F7)

it: Nuovo file di testo
en: New text file
es: Archivo de texto nuevo
fr: Nouveau fichier texte
de: Neue Textdatei

it: Seleziona tutto
en: Select all
es: Seleccionar todo
fr: Tout selectionner
de: Alles auswaehlen

it: Deseleziona tutto
en: Select none
es: Quitar seleccion
fr: Tout deselectionner
de: Auswahl aufheben

it: Svuota appunti
en: Empty the clipboard
es: Vaciar el portapapeles
fr: Vider le presse-papiers
de: Ablage leeren

it: Cambia disco (F2) / Formatta USB
en: Change disk (F2) / Format USB
es: Cambiar disco (F2) / Formatear USB
fr: Changer de disque (F2) / Formater USB
de: Disk wechseln (F2) / USB formatieren

it: Copiati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla.
en: In the clipboard to copy: %d. Go to the destination folder and choose Paste.
es: En el portapapeles: %d. Ve a la carpeta de destino y elige Pegar.
fr: Dans le presse-papiers : %d. Allez dans le dossier de destination et choisissez Coller.
de: In der Ablage: %d. Zum Zielordner gehen und Einfuegen waehlen.

it: Tagliati negli appunti: %d. Vai nella cartella di destinazione e scegli Incolla.
en: In the clipboard to move: %d. Go to the destination folder and choose Paste.
es: Cortados en el portapapeles: %d. Ve a la carpeta de destino y elige Pegar.
fr: Coupes dans le presse-papiers : %d. Allez dans le dossier de destination et choisissez Coller.
de: Ausgeschnitten: %d. Zum Zielordner gehen und Einfuegen waehlen.

it: Nuova cartella
en: New folder
es: Carpeta nueva
fr: Nouveau dossier
de: Neuer Ordner

it: Cartella dentro %s
en: Folder inside %s
es: Carpeta dentro de %s
fr: Dossier dans %s
de: Ordner in %s

it: Nome:
en: Name:
es: Nombre:
fr: Nom :
de: Name:

it: Nome non valido.
en: Name not valid.
es: Nombre no valido.
fr: Nom non valide.
de: Ungueltiger Name.

it: Impossibile creare %s:\n%s
en: Cannot create %s:\n%s
es: No se puede crear %s:\n%s
fr: Impossible de creer %s :\n%s
de: %s kann nicht angelegt werden:\n%s

it: File dentro %s (qualsiasi estensione, anche nessuna)
en: File inside %s (any extension, or none)
es: Archivo dentro de %s (cualquier extension, o ninguna)
fr: Fichier dans %s (n'importe quelle extension, ou aucune)
de: Datei in %s (beliebige Endung, auch keine)

it: nuovo.txt
en: new.txt
es: nuevo.txt
fr: nouveau.txt
de: neu.txt

it: Nuovo file
en: New file
es: Archivo nuevo
fr: Nouveau fichier
de: Neue Datei

it: %s esiste gia'.
en: %s already exists.
es: %s ya existe.
fr: %s existe deja.
de: %s gibt es schon.

it: Nuovo nome per %s
en: New name for %s
es: Nombre nuevo para %s
fr: Nouveau nom pour %s
de: Neuer Name fuer %s

it: %s esiste gia': scegli un altro nome.
en: %s already exists: choose another name.
es: %s ya existe: elige otro nombre.
fr: %s existe deja : choisissez un autre nom.
de: %s gibt es schon: einen anderen Namen waehlen.

it: rinominare
en: rename
es: renombrar
fr: renommer
de: umbenennen

it: Impossibile rinominare:\n%s
en: Cannot rename:\n%s
es: No se puede renombrar:\n%s
fr: Impossible de renommer :\n%s
de: Umbenennen nicht moeglich:\n%s

it: %s non e' un file di testo.
en: %s is not a text file.
es: %s no es un archivo de texto.
fr: %s n'est pas un fichier texte.
de: %s ist keine Textdatei.

it: Modifica
en: Edit
es: Editar
fr: Modifier
de: Bearbeiten

it: %s e' un collegamento: non viene modificato.
en: %s is a link: it is not changed.
es: %s es un enlace: no se modifica.
fr: %s est un lien : il n'est pas modifie.
de: %s ist ein Link: er wird nicht geaendert.

it: %s non e' un file di testo (ROM, core, immagine...):\nnon si apre nell'editor per non rovinarlo.
en: %s is not a text file (ROM, core, image...):\nit is not opened in the editor, so as not to damage it.
es: %s no es un archivo de texto (ROM, core, imagen...):\nno se abre en el editor para no estropearlo.
fr: %s n'est pas un fichier texte (ROM, core, image...) :\nil n'est pas ouvert dans l'editeur pour ne pas l'abimer.
de: %s ist keine Textdatei (ROM, Core, Bild...):\nsie wird nicht im Editor geoeffnet, damit sie nicht kaputtgeht.

it: %s e' troppo grande per l'editor (massimo 2 MB).
en: %s is too big for the editor (at most 2 MB).
es: %s es demasiado grande para el editor (maximo 2 MB).
fr: %s est trop grand pour l'editeur (2 Mo maximum).
de: %s ist zu gross fuer den Editor (hoechstens 2 MB).

it: ATTENZIONE: file di sistema
en: WARNING: system files
es: ATENCION: archivos de sistema
fr: ATTENTION : fichiers systeme
de: ACHTUNG: Systemdateien

it: Stai per %s file di sistema della MiSTer:\n%s\n\nSenza questi file la MiSTer puo' non avviarsi o perdere le impostazioni.\nSei proprio sicuro?
en: You are about to %s MiSTer system files:\n%s\n\nWithout these files the MiSTer may not start or may lose its settings.\nAre you really sure?
es: Vas a %s archivos de sistema de la MiSTer:\n%s\n\nSin estos archivos la MiSTer puede no arrancar o perder los ajustes.\nEstas seguro de verdad?
fr: Vous allez %s des fichiers systeme de la MiSTer :\n%s\n\nSans ces fichiers la MiSTer peut ne plus demarrer ou perdre ses reglages.\nEtes-vous vraiment sur ?
de: Du willst Systemdateien der MiSTer %s:\n%s\n\nOhne diese Dateien startet die MiSTer vielleicht nicht mehr oder verliert ihre Einstellungen.\nWirklich sicher?

it: Niente da %s: seleziona prima uno o piu' file.
en: Nothing to %s: select one or more files first.
es: Nada que %s: selecciona antes uno o mas archivos.
fr: Rien a %s : selectionnez d'abord un ou plusieurs fichiers.
de: Nichts zu %s: zuerst eine oder mehrere Dateien auswaehlen.

it: Non puoi mettere la cartella %s dentro se stessa.
en: You cannot put the folder %s inside itself.
es: No puedes poner la carpeta %s dentro de si misma.
fr: Impossible de mettre le dossier %s dans lui-meme.
de: Der Ordner %s kann nicht in sich selbst liegen.

it: Origine e destinazione sono la stessa cartella: niente da spostare.
en: Source and destination are the same folder: nothing to move.
es: El origen y el destino son la misma carpeta: nada que mover.
fr: La source et la destination sont le meme dossier : rien a deplacer.
de: Quelle und Ziel sind derselbe Ordner: nichts zu verschieben.

it: %s:\n  %d file, %d cartelle, %s\nda:  %s\na:   %s\n\nSpazio libero sulla destinazione: %s
en: %s:\n  %d files, %d folders, %s\nfrom: %s\nto:   %s\n\nFree space on the destination: %s
es: %s:\n  %d archivos, %d carpetas, %s\nde:  %s\na:   %s\n\nEspacio libre en el destino: %s
fr: %s :\n  %d fichiers, %d dossiers, %s\nde :  %s\nvers : %s\n\nEspace libre sur la destination : %s
de: %s:\n  %d Dateien, %d Ordner, %s\nvon:  %s\nnach: %s\n\nFreier Platz auf dem Ziel: %s

it: Spostamento
en: Move
es: Movimiento
fr: Deplacement
de: Verschieben

it: \nGli originali vengono cancellati solo dopo la copia verificata.
en: \nThe originals are deleted only after the checked copy.
es: \nLos originales se borran solo despues de comprobar la copia.
fr: \nLes originaux sont effaces seulement apres verification de la copie.
de: \nDie Originale werden erst nach geprueften Kopien geloescht.

it: \nStessa cartella: le copie avranno il nome "... - copia".
en: \nSame folder: the copies will be named "... - copy".
es: \nMisma carpeta: las copias se llamaran "... - copia".
fr: \nMeme dossier : les copies s'appelleront "... - copie".
de: \nGleicher Ordner: die Kopien heissen "... - Kopie".

it: \n%d collegamenti simbolici vengono saltati (FAT/exFAT non li supporta).
en: \n%d symbolic links are skipped (FAT/exFAT does not support them).
es: \n%d enlaces simbolicos se omiten (FAT/exFAT no los admite).
fr: \n%d liens symboliques sont ignores (FAT/exFAT ne les accepte pas).
de: \n%d symbolische Links werden uebersprungen (FAT/exFAT kennt sie nicht).

it: \nATTENZIONE: %d file piu' grandi di 4 GB non possono andare su FAT32: verranno saltati.
en: \nWARNING: %d files bigger than 4 GB cannot go on FAT32: they will be skipped.
es: \nATENCION: %d archivos de mas de 4 GB no caben en FAT32: se omitiran.
fr: \nATTENTION : %d fichiers de plus de 4 Go ne vont pas sur FAT32 : ils seront ignores.
de: \nACHTUNG: %d Dateien ueber 4 GB passen nicht auf FAT32: sie werden uebersprungen.

it: \n\nSPAZIO INSUFFICIENTE: servono %s, liberi %s.\nOperazione annullata.
en: \n\nNOT ENOUGH SPACE: %s needed, %s free.\nOperation cancelled.
es: \n\nESPACIO INSUFICIENTE: hacen falta %s, libres %s.\nOperacion cancelada.
fr: \n\nESPACE INSUFFISANT : il faut %s, libre %s.\nOperation annulee.
de: \n\nZU WENIG PLATZ: %s noetig, %s frei.\nVorgang abgebrochen.

it: %s: conferma
en: %s: confirm
es: %s: confirmar
fr: %s : confirmation
de: %s: Bestaetigung

it: \n\nProcedo?
en: \n\nGo on?
es: \n\nContinuo?
fr: \n\nContinuer ?
de: \n\nFortfahren?

it: %s - copia%s%s
en: %s - copy%s%s
es: %s - copia%s%s
fr: %s - copie%s%s
de: %s - Kopie%s%s

it: File gia' presente
en: File already present
es: Archivo ya presente
fr: Fichier deja present
de: Datei schon vorhanden

it: Esiste gia':\n%s\n(%s)\n\nCosa faccio?
en: This already exists:\n%s\n(%s)\n\nWhat should I do?
es: Ya existe:\n%s\n(%s)\n\nQue hago?
fr: Existe deja :\n%s\n(%s)\n\nQue faire ?
de: Gibt es schon:\n%s\n(%s)\n\nWas tun?

it: Sostituisci
en: Replace
es: Sustituir
fr: Remplacer
de: Ersetzen

it: Sost. tutti
en: Replace all
es: Sust. todos
fr: Rempl. tout
de: Alle ers.

it: Salta
en: Skip
es: Omitir
fr: Ignorer
de: Lassen

it: Salta tutti
en: Skip all
es: Omitir todos
fr: Tout ignorer
de: Alle lassen

it: %s\n%s (%s di %s)
en: %s\n%s (%s of %s)
es: %s\n%s (%s de %s)
fr: %s\n%s (%s sur %s)
de: %s\n%s (%s von %s)

it: la copia riletta non e' uguale all'originale
en: the copy read back differs from the original
es: la copia releida no es igual al original
fr: la copie relue differe de l'original
de: die neu gelesene Kopie weicht vom Original ab

it: %s in corso
en: %s in progress
es: %s en curso
fr: %s en cours
de: %s laeuft

it: Sposto %s
en: Moving %s
es: Muevo %s
fr: Deplacement de %s
de: %s wird verschoben

it: %s: esiste gia' una cartella con questo nome, saltato
en: %s: a folder with this name already exists, skipped
es: %s: ya existe una carpeta con este nombre, omitido
fr: %s : un dossier avec ce nom existe deja, ignore
de: %s: ein Ordner mit diesem Namen existiert schon, uebersprungen

it: %s: piu' grande di 4 GB, non entra su FAT32
en: %s: bigger than 4 GB, does not fit on FAT32
es: %s: mas de 4 GB, no cabe en FAT32
fr: %s : plus de 4 Go, ne va pas sur FAT32
de: %s: groesser als 4 GB, passt nicht auf FAT32

it: %s: cartella di destinazione mancante
en: %s: destination folder missing
es: %s: falta la carpeta de destino
fr: %s : dossier de destination manquant
de: %s: Zielordner fehlt

it: Cancello gli originali verificati...
en: Deleting the checked originals...
es: Borrando los originales comprobados...
fr: Suppression des originaux verifies...
de: Gepruefte Originale werden geloescht...

it: %s: copiato ma non cancellato: %s
en: %s: copied but not deleted: %s
es: %s: copiado pero no borrado: %s
fr: %s : copie mais non efface : %s
de: %s: kopiert, aber nicht geloescht: %s

it: %s %s.\n\nRiusciti: %d   Saltati: %d   Errori: %d
en: %s: %s.\n\nDone: %d   Skipped: %d   Errors: %d
es: %s: %s.\n\nHechos: %d   Omitidos: %d   Errores: %d
fr: %s : %s.\n\nReussis : %d   Ignores : %d   Erreurs : %d
de: %s: %s.\n\nErledigt: %d   Uebersprungen: %d   Fehler: %d

it: INTERROTTO
en: STOPPED
es: INTERRUMPIDO
fr: INTERROMPU
de: ABGEBROCHEN

it: finito
en: finished
es: terminado
fr: termine
de: fertig

it: \n... altri %d
en: \n... %d more
es: \n... otros %d
fr: \n... %d autres
de: \n... %d weitere

it: \n... e altri %d
en: \n... and %d more
es: \n... y otros %d
fr: \n... et %d autres
de: \n... und %d weitere

it: Elimino DEFINITIVAMENTE (non c'e' un cestino):\n%s\n\nIn tutto: %d file, %d cartelle, %s\nda: %s
en: PERMANENT deletion (there is no recycle bin):\n%s\n\nIn all: %d files, %d folders, %s\nfrom: %s
es: Borrado DEFINITIVO (no hay papelera):\n%s\n\nEn total: %d archivos, %d carpetas, %s\nde: %s
fr: Suppression DEFINITIVE (il n'y a pas de corbeille) :\n%s\n\nEn tout : %d fichiers, %d dossiers, %s\nde : %s
de: ENDGUELTIG loeschen (es gibt keinen Papierkorb):\n%s\n\nInsgesamt: %d Dateien, %d Ordner, %s\naus: %s

it: Elimina: conferma
en: Delete: confirm
es: Borrar: confirmar
fr: Effacer : confirmation
de: Loeschen: Bestaetigung

it: \n\nConfermi?
en: \n\nConfirm?
es: \n\nConfirmas?
fr: \n\nConfirmer ?
de: \n\nWirklich loeschen?

it: eliminare
en: delete
es: borrar
fr: effacer
de: loeschen

it: Eliminazione in corso
en: Deleting
es: Borrado en curso
fr: Suppression en cours
de: Loeschen laeuft

it: Elimino %s
en: Deleting %s
es: Borro %s
fr: Suppression de %s
de: %s wird geloescht

it: Eliminazione %s.\nEliminati %d file.
en: Deletion %s.\n%d files deleted.
es: Borrado %s.\n%d archivos borrados.
fr: Suppression %s.\n%d fichiers effaces.
de: Loeschen %s.\n%d Dateien geloescht.

it: INTERROTTA
en: STOPPED
es: INTERRUMPIDO
fr: INTERROMPUE
de: ABGEBROCHEN

it: finita
en: finished
es: terminado
fr: terminee
de: beendet

it: \n\nErrori:\n
en: \n\nErrors:\n
es: \n\nErrores:\n
fr: \n\nErreurs :\n
de: \n\nFehler:\n

it: Salva
en: Save
es: Guardar
fr: Enregistrer
de: Speichern

it: Cerca
en: Find
es: Buscar
fr: Chercher
de: Suchen

it: Succ.
en: Next
es: Sig.
fr: Suiv.
de: Weiter

it: VaiRiga
en: GoLine
es: IrLinea
fr: AllerLigne
de: ZuZeile

it: CancRiga
en: DelLine
es: BorrLinea
fr: EffLigne
de: ZeileWeg

it: Il file e' in Latin-1 e contiene caratteri che Latin-1 non puo' scrivere.\nToglili e riprova: il file non e' stato toccato.
en: The file is in Latin-1 and contains characters that Latin-1 cannot write.\nRemove them and try again: the file was not touched.
es: El archivo es Latin-1 y contiene caracteres que Latin-1 no puede escribir.\nQuitalos y vuelve a probar: el archivo no se ha tocado.
fr: Le fichier est en Latin-1 et contient des caracteres que Latin-1 ne peut pas ecrire.\nEnlevez-les et reessayez : le fichier n'a pas ete touche.
de: Die Datei ist Latin-1 und enthaelt Zeichen, die Latin-1 nicht schreiben kann.\nEntfernen und neu versuchen: die Datei wurde nicht angeruehrt.

it: il file riletto non e' uguale a quello scritto
en: the file read back differs from the one written
es: el archivo releido no es igual al escrito
fr: le fichier relu differe de celui ecrit
de: die neu gelesene Datei weicht von der geschriebenen ab

it: Salvataggio NON riuscito: %s\nIl file originale non e' stato toccato.
en: NOT saved: %s\nThe original file was not touched.
es: NO se ha guardado: %s\nEl archivo original no se ha tocado.
fr: NON enregistre : %s\nLe fichier original n'a pas ete touche.
de: NICHT gespeichert: %s\nDie Originaldatei wurde nicht angeruehrt.

it: Salvato (%d righe). Copia dell'originale: %s.bak
en: Saved (%d lines). Copy of the original: %s.bak
es: Guardado (%d lineas). Copia del original: %s.bak
fr: Enregistre (%d lignes). Copie de l'original : %s.bak
de: Gespeichert (%d Zeilen). Kopie des Originals: %s.bak

it: Editor:
en: Editor:
es: Editor:
fr: Editeur :
de: Editor:

it:  misti
en:  mixed
es:  mezclados
fr:  melanges
de:  gemischt

it:  Riga %d/%d  Col %d  %s  %s  %s%s
en:  Line %d/%d  Col %d  %s  %s  %s%s
es:  Linea %d/%d  Col %d  %s  %s  %s%s
fr:  Ligne %d/%d  Col %d  %s  %s  %s%s
de:  Zeile %d/%d  Sp. %d  %s  %s  %s%s

it: SOV
en: OVR
es: SOB
fr: REC
de: UEB

it: INS
en: INS
es: INS
fr: INS
de: EINF

it:   MODIFICATO
en:   CHANGED
es:   MODIFICADO
fr:   MODIFIE
de:   GEAENDERT

it: Testo:
en: Text:
es: Texto:
fr: Texte :
de: Text:

it: "%s" non trovato
en: "%s" not found
es: "%s" no encontrado
fr: "%s" introuvable
de: "%s" nicht gefunden

it: Vai alla riga
en: Go to line
es: Ir a la linea
fr: Aller a la ligne
de: Zur Zeile

it: Riga:
en: Line:
es: Linea:
fr: Ligne :
de: Zeile:

it: Editor: aiuto
en: Editor: help
es: Editor: ayuda
fr: Editeur : aide
de: Editor: Hilfe

it: Frecce, Home/Fine, PagSu/PagGiu': muovi   Invio: nuova riga\nBackspace / Canc: cancella   Tab: tabulazione   Ins: inserisci/sovrascrivi\nF2 o Ctrl-S: salva   F3 o Ctrl-F: cerca   F4: cerca ancora\nF5 o Ctrl-G: vai alla riga   F8 o Ctrl-Y: cancella la riga\nF10 o Esc: esci (se hai modificato chiede se salvare)\n\nMouse: clic = sposta il cursore, rotella = scorri, clic sui tasti in basso.\n\nIl file mantiene i suoi a capo (Windows CR LF o Linux LF) e la sua\ncodifica. Al primo salvataggio l'originale resta in <nome>.bak.\nIl salvataggio scrive un file temporaneo, lo rilegge e solo se e'\nidentico sostituisce il file: un .ini non resta mai mezzo scritto.
en: Arrows, Home/End, PgUp/PgDn: move   Enter: new line\nBackspace / Del: delete   Tab: tabulation   Ins: insert/overwrite\nF2 or Ctrl-S: save   F3 or Ctrl-F: find   F4: find next\nF5 or Ctrl-G: go to line   F8 or Ctrl-Y: delete the line\nF10 or Esc: exit (if you changed something it asks to save)\n\nMouse: click = move the cursor, wheel = scroll, click on the keys.\n\nThe file keeps its line endings (Windows CR LF or Linux LF) and its\nencoding. At the first save the original is kept as <name>.bak.\nSaving writes a temporary file, reads it back and only if it is\nidentical replaces the file: an .ini is never left half written.
es: Flechas, Inicio/Fin, RePag/AvPag: mover   Intro: linea nueva\nRetroceso / Supr: borrar   Tab: tabulacion   Ins: insertar/sobrescribir\nF2 o Ctrl-S: guardar   F3 o Ctrl-F: buscar   F4: buscar otra vez\nF5 o Ctrl-G: ir a la linea   F8 o Ctrl-Y: borrar la linea\nF10 o Esc: salir (si has cambiado algo pregunta si guardar)\n\nRaton: clic = mover el cursor, rueda = desplazar, clic en las teclas.\n\nEl archivo conserva sus finales de linea (Windows CR LF o Linux LF) y su\ncodificacion. La primera vez el original queda en <nombre>.bak.\nAl guardar se escribe un archivo temporal, se relee y solo si es\nidentico sustituye al archivo: un .ini nunca queda a medio escribir.
fr: Fleches, Debut/Fin, PgPrec/PgSuiv : bouger   Entree : nouvelle ligne\nRetour arriere / Suppr : effacer   Tab : tabulation   Ins : ins./rec.\nF2 ou Ctrl-S : enregistrer   F3 ou Ctrl-F : chercher   F4 : suivant\nF5 ou Ctrl-G : aller a la ligne   F8 ou Ctrl-Y : effacer la ligne\nF10 ou Echap : quitter (demande d'enregistrer si besoin)\n\nSouris : clic = curseur, molette = defiler, clic sur les touches.\n\nLe fichier garde ses fins de ligne (Windows CR LF ou Linux LF) et son\nencodage. Au premier enregistrement l'original reste dans <nom>.bak.\nL'enregistrement ecrit un fichier temporaire, le relit et remplace\nle fichier seulement s'il est identique : jamais de .ini a moitie ecrit.
de: Pfeile, Pos1/Ende, Bild auf/ab: bewegen   Enter: neue Zeile\nBackspace / Entf: loeschen   Tab: Tabulator   Einfg: Modus\nF2 oder Strg-S: speichern   F3 oder Strg-F: suchen   F4: weitersuchen\nF5 oder Strg-G: zur Zeile   F8 oder Strg-Y: Zeile loeschen\nF10 oder Esc: Ende (nach Aenderungen wird nach Speichern gefragt)\n\nMaus: Klick = Cursor setzen, Rad = blaettern, Klick auf die Tasten.\n\nDie Datei behaelt ihre Zeilenenden (Windows CR LF oder Linux LF) und die\nKodierung. Beim ersten Speichern bleibt das Original als <Name>.bak.\nGespeichert wird in eine Hilfsdatei, die neu gelesen wird; nur wenn sie\ngleich ist, ersetzt sie die Datei: nie eine halb geschriebene .ini.

it: Esci dall'editor
en: Leave the editor
es: Salir del editor
fr: Quitter l'editeur
de: Editor beenden

it: Il file e' stato modificato.\nVuoi salvare le modifiche?
en: The file was changed.\nDo you want to save the changes?
es: El archivo ha cambiado.\nQuieres guardar los cambios?
fr: Le fichier a ete modifie.\nVoulez-vous enregistrer les changements ?
de: Die Datei wurde geaendert.\nAenderungen speichern?

it: Non salvare
en: Do not save
es: No guardar
fr: Ne pas enr.
de: Nicht speich.

it: Non e' un file di testo: non lo apro per non rovinarlo (%s).
en: It is not a text file: not opened, so as not to damage it (%s).
es: No es un archivo de texto: no lo abro para no estropearlo (%s).
fr: Ce n'est pas un fichier texte : non ouvert pour ne pas l'abimer (%s).
de: Keine Textdatei: nicht geoeffnet, damit sie nicht kaputtgeht (%s).

it: File troppo grande per l'editor (massimo 2 MB).
en: File too big for the editor (at most 2 MB).
es: Archivo demasiado grande para el editor (maximo 2 MB).
fr: Fichier trop grand pour l'editeur (2 Mo maximum).
de: Datei zu gross fuer den Editor (hoechstens 2 MB).

it: disco USB
en: USB disk
es: disco USB
fr: disque USB
de: USB-Disk

it: contiene la SD di sistema
en: it holds the system SD
es: contiene la SD del sistema
fr: contient la SD du systeme
de: enthaelt die System-SD

it: nessun supporto inserito
en: no media inserted
es: sin medio insertado
fr: aucun support insere
de: kein Medium eingelegt

it: Passo %d di %d: %s\nNon scollegare il disco e non spegnere la MiSTer.
en: Step %d of %d: %s\nDo not unplug the disk and do not turn off the MiSTer.
es: Paso %d de %d: %s\nNo desconectes el disco ni apagues la MiSTer.
fr: Etape %d sur %d : %s\nNe debranchez pas le disque et n'eteignez pas la MiSTer.
de: Schritt %d von %d: %s\nDisk nicht abziehen und MiSTer nicht ausschalten.

it: Formattazione di %s (%s)
en: Formatting %s (%s)
es: Formateo de %s (%s)
fr: Formatage de %s (%s)
de: Formatieren von %s (%s)

it: smonto il disco
en: unmounting the disk
es: desmonto el disco
fr: demontage du disque
de: Disk wird ausgehaengt

it: Non riesco a smontare %s (in uso?): %s\nNessun dato e' stato toccato.
en: Cannot unmount %s (in use?): %s\nNo data was touched.
es: No consigo desmontar %s (en uso?): %s\nNo se ha tocado ningun dato.
fr: Impossible de demonter %s (en cours d'utilisation ?) : %s\nAucune donnee n'a ete touchee.
de: %s kann nicht ausgehaengt werden (in Benutzung?): %s\nKeine Daten wurden angeruehrt.

it: Il disco risulta ancora montato.\nNessun dato e' stato toccato.
en: The disk is still mounted.\nNo data was touched.
es: El disco sigue montado.\nNo se ha tocado ningun dato.
fr: Le disque est encore monte.\nAucune donnee n'a ete touchee.
de: Die Disk ist noch eingebunden.\nKeine Daten wurden angeruehrt.

it: cancello la vecchia tabella delle partizioni
en: deleting the old partition table
es: borro la tabla de particiones vieja
fr: suppression de l'ancienne table de partitions
de: alte Partitionstabelle wird geloescht

it: Scrittura sul disco non riuscita: %s
en: Writing to the disk failed: %s
es: No se pudo escribir en el disco: %s
fr: Echec de l'ecriture sur le disque : %s
de: Schreiben auf die Disk fehlgeschlagen: %s

it: creo la partizione (%s)
en: creating the partition (%s)
es: creo la particion (%s)
fr: creation de la partition (%s)
de: Partition wird angelegt (%s)

it: Creazione della partizione non riuscita:\n%s
en: Creating the partition failed:\n%s
es: No se pudo crear la particion:\n%s
fr: Echec de la creation de la partition :\n%s
de: Partition konnte nicht angelegt werden:\n%s

it: attendo la nuova partizione
en: waiting for the new partition
es: espero la particion nueva
fr: attente de la nouvelle partition
de: warte auf die neue Partition

it: La partizione %s non e' comparsa.\nScollega e ricollega il disco, poi riprova.
en: The partition %s did not appear.\nUnplug the disk, plug it in again, then retry.
es: La particion %s no ha aparecido.\nDesconecta y vuelve a conectar el disco, luego prueba otra vez.
fr: La partition %s n'est pas apparue.\nDebranchez et rebranchez le disque, puis reessayez.
de: Die Partition %s ist nicht erschienen.\nDisk abziehen, wieder anstecken und neu versuchen.

it: La nuova partizione e' stata montata dal sistema e non si smonta.\nScollega e ricollega il disco, poi riprova.
en: The new partition was mounted by the system and cannot be unmounted.\nUnplug the disk, plug it in again, then retry.
es: El sistema ha montado la particion nueva y no se puede desmontar.\nDesconecta y vuelve a conectar el disco, luego prueba otra vez.
fr: La nouvelle partition a ete montee par le systeme et ne se demonte pas.\nDebranchez et rebranchez le disque, puis reessayez.
de: Die neue Partition wurde vom System eingebunden und laesst sich nicht aushaengen.\nDisk abziehen, wieder anstecken und neu versuchen.

it: Scrittura sulla partizione non riuscita: %s
en: Writing to the partition failed: %s
es: No se pudo escribir en la particion: %s
fr: Echec de l'ecriture sur la partition : %s
de: Schreiben auf die Partition fehlgeschlagen: %s

it: creo il file system %s (puo' richiedere qualche minuto)
en: creating the %s file system (it can take some minutes)
es: creo el sistema de archivos %s (puede tardar unos minutos)
fr: creation du systeme de fichiers %s (peut prendre quelques minutes)
de: Dateisystem %s wird angelegt (kann einige Minuten dauern)

it: Formattazione non riuscita:\n%s
en: Format failed:\n%s
es: No se pudo formatear:\n%s
fr: Echec du formatage :\n%s
de: Formatieren fehlgeschlagen:\n%s

it: rimonto il disco
en: mounting the disk again
es: vuelvo a montar el disco
fr: remontage du disque
de: Disk wird wieder eingebunden

it: fatto
en: done
es: hecho
fr: termine
de: fertig

it: Formatta
en: Format
es: Formatear
fr: Formater
de: Formatieren

it: Nessun disco USB collegato.\n(La micro SD interna non si puo' formattare da qui.)
en: No USB disk connected.\n(The internal micro SD cannot be formatted here.)
es: Ningun disco USB conectado.\n(La micro SD interna no se puede formatear desde aqui.)
fr: Aucun disque USB connecte.\n(La micro SD interne ne peut pas etre formatee ici.)
de: Keine USB-Disk angeschlossen.\n(Die interne micro SD kann hier nicht formatiert werden.)

it: non montato
en: not mounted
es: no montado
fr: non monte
de: nicht eingebunden

it: NON FORMATTABILE: %s
en: CANNOT BE FORMATTED: %s
es: NO FORMATEABLE: %s
fr: NON FORMATABLE : %s
de: NICHT FORMATIERBAR: %s

it: Formatta un disco USB
en: Format a USB disk
es: Formatear un disco USB
fr: Formater un disque USB
de: USB-Disk formatieren

it: Scegli il disco da formattare. TUTTI i suoi dati verranno cancellati.
en: Choose the disk to format. ALL its data will be deleted.
es: Elige el disco que formatear. TODOS sus datos se borraran.
fr: Choisissez le disque a formater. TOUTES ses donnees seront effacees.
de: Disk zum Formatieren waehlen. ALLE ihre Daten werden geloescht.

it: %s non si puo' formattare: %s.
en: %s cannot be formatted: %s.
es: %s no se puede formatear: %s.
fr: %s ne peut pas etre formate : %s.
de: %s kann nicht formatiert werden: %s.

it: FAT32  - consigliato: va ovunque (file fino a 4 GB)
en: FAT32  - recommended: works everywhere (files up to 4 GB)
es: FAT32  - recomendado: sirve en todas partes (hasta 4 GB)
fr: FAT32  - conseille : va partout (fichiers jusqu'a 4 Go)
de: FAT32  - empfohlen: geht ueberall (Dateien bis 4 GB)

it: exFAT  - file anche piu' grandi di 4 GB, va su Windows e Mac
en: exFAT  - files over 4 GB too, works on Windows and Mac
es: exFAT  - tambien archivos de mas de 4 GB, Windows y Mac
fr: exFAT  - aussi fichiers de plus de 4 Go, Windows et Mac
de: exFAT  - auch Dateien ueber 4 GB, Windows und Mac

it: FAT16  - vecchio formato, solo dischi fino a 2 GB
en: FAT16  - old format, only disks up to 2 GB
es: FAT16  - formato viejo, solo discos de hasta 2 GB
fr: FAT16  - ancien format, seulement disques jusqu'a 2 Go
de: FAT16  - altes Format, nur Disks bis 2 GB

it: Linux ext4 - solo MiSTer / Linux (Windows non lo legge)
en: Linux ext4 - only MiSTer / Linux (Windows cannot read it)
es: Linux ext4 - solo MiSTer / Linux (Windows no lo lee)
fr: Linux ext4 - seulement MiSTer / Linux (illisible sous Windows)
de: Linux ext4 - nur MiSTer / Linux (Windows liest es nicht)

it: Formatta %s
en: Format %s
es: Formatear %s
fr: Formater %s
de: %s formatieren

it: Formato per %s (%s, %s):
en: Format for %s (%s, %s):
es: Formato para %s (%s, %s):
fr: Format pour %s (%s, %s) :
de: Format fuer %s (%s, %s):

it: Nome del disco
en: Disk name
es: Nombre del disco
fr: Nom du disque
de: Name der Disk

it: Nome (etichetta) del disco: lettere, numeri, _ e -, al massimo %d caratteri.
en: Name (label) of the disk: letters, numbers, _ and -, at most %d characters.
es: Nombre (etiqueta) del disco: letras, numeros, _ y -, maximo %d caracteres.
fr: Nom (etiquette) du disque : lettres, chiffres, _ et -, %d caracteres maximum.
de: Name der Disk: Buchstaben, Zahlen, _ und -, hoechstens %d Zeichen.

it: Nome non valido: usa solo lettere, numeri, _ e -, al massimo %d caratteri.
en: Name not valid: use only letters, numbers, _ and -, at most %d characters.
es: Nombre no valido: usa solo letras, numeros, _ y -, maximo %d caracteres.
fr: Nom non valide : seulement lettres, chiffres, _ et -, %d caracteres maximum.
de: Ungueltiger Name: nur Buchstaben, Zahlen, _ und -, hoechstens %d Zeichen.

it: \nATTENZIONE: su questo disco ci sono le ROM MAME (games/mame)!
en: \nWARNING: this disk holds the MAME ROMs (games/mame)!
es: \nATENCION: en este disco estan las ROM MAME (games/mame)!
fr: \nATTENTION : ce disque contient les ROM MAME (games/mame) !
de: \nACHTUNG: auf dieser Disk liegen die MAME-ROMs (games/mame)!

it: \nOra contiene %s di dati.
en: \nIt now holds %s of data.
es: \nAhora contiene %s de datos.
fr: \nIl contient maintenant %s de donnees.
de: \nSie enthaelt jetzt %s Daten.

it: Stai per FORMATTARE:\n\n  %s  %s  %s\n  montato in: %s\n\nformato: %s   nome: %s\n%s%s\n\nTUTTI I DATI DEL DISCO VERRANNO CANCELLATI per sempre.\nVuoi continuare?
en: You are about to FORMAT:\n\n  %s  %s  %s\n  mounted at: %s\n\nformat: %s   name: %s\n%s%s\n\nALL THE DATA ON THE DISK WILL BE DELETED for ever.\nDo you want to go on?
es: Vas a FORMATEAR:\n\n  %s  %s  %s\n  montado en: %s\n\nformato: %s   nombre: %s\n%s%s\n\nTODOS LOS DATOS DEL DISCO SE BORRARAN para siempre.\nQuieres continuar?
fr: Vous allez FORMATER :\n\n  %s  %s  %s\n  monte dans : %s\n\nformat : %s   nom : %s\n%s%s\n\nTOUTES LES DONNEES DU DISQUE SERONT EFFACEES pour toujours.\nVoulez-vous continuer ?
de: FORMATIERT wird jetzt:\n\n  %s  %s  %s\n  eingebunden in: %s\n\nFormat: %s   Name: %s\n%s%s\n\nALLE DATEN DER DISK WERDEN fuer immer GELOESCHT.\nFortfahren?

it: ATTENZIONE: formattazione
en: WARNING: format
es: ATENCION: formateo
fr: ATTENTION : formatage
de: ACHTUNG: Formatieren

it: Continua
en: Go on
es: Seguir
fr: Continuer
de: Weiter

it: Conferma finale
en: Final confirmation
es: Confirmacion final
fr: Confirmation finale
de: Letzte Bestaetigung

it: Per confermare scrivi il nome del disco: %s\n(qualsiasi altra cosa annulla)
en: To confirm type the name of the disk: %s\n(anything else cancels)
es: Para confirmar escribe el nombre del disco: %s\n(cualquier otra cosa cancela)
fr: Pour confirmer tapez le nom du disque : %s\n(toute autre chose annule)
de: Zum Bestaetigen den Namen der Disk eingeben: %s\n(alles andere bricht ab)

it: Disco:
en: Disk:
es: Disco:
fr: Disque :
de: Disk:

it: Formattazione annullata: non e' stato toccato niente.
en: Format cancelled: nothing was touched.
es: Formateo cancelado: no se ha tocado nada.
fr: Formatage annule : rien n'a ete touche.
de: Formatieren abgebrochen: nichts wurde angeruehrt.

it: Il disco e' cambiato nel frattempo: formattazione annullata.
en: The disk changed in the meantime: format cancelled.
es: El disco ha cambiado mientras tanto: formateo cancelado.
fr: Le disque a change entre-temps : formatage annule.
de: Die Disk hat sich inzwischen geaendert: Formatieren abgebrochen.

it: Formattazione NON riuscita
en: Format FAILED
es: Formateo NO realizado
fr: Formatage ECHOUE
de: Formatieren FEHLGESCHLAGEN

it: Formattazione riuscita
en: Format done
es: Formateo terminado
fr: Formatage reussi
de: Formatieren fertig

it: %s formattato in %s (nome %s) e montato in %s.
en: %s formatted as %s (name %s) and mounted at %s.
es: %s formateado en %s (nombre %s) y montado en %s.
fr: %s formate en %s (nom %s) et monte dans %s.
de: %s als %s formatiert (Name %s) und in %s eingebunden.

it: %s formattato in %s (nome %s).\nNon sono riuscito a rimontarlo: scollegalo e ricollegalo.
en: %s formatted as %s (name %s).\nI could not mount it again: unplug it and plug it in again.
es: %s formateado en %s (nombre %s).\nNo he podido volver a montarlo: desconectalo y vuelve a conectarlo.
fr: %s formate en %s (nom %s).\nImpossible de le remonter : debranchez-le et rebranchez-le.
de: %s als %s formatiert (Name %s).\nWiedereinbinden nicht moeglich: abziehen und wieder anstecken.
LANGEOF
}

if [ -z "${MS_LIB_ONLY:-}" ]; then
   ms_main "$@"
   exit $?
fi
